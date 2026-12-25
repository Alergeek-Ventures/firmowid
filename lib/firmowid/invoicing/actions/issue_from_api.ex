defmodule Firmowid.Invoicing.Actions.IssueFromApi do
  @moduledoc """
  Issues an invoice for another system's order through the `:issue` action, or returns the
  invoice the order already has.

  API issuances of one organization run one at a time: each holds a lock on the organization
  for its transaction, so two requests for the same order cannot both find no invoice, and two
  orders cannot take the same next number. An invoice issued in the app at the same moment
  does not take the lock; if it takes the number first, the request fails on the duplicate
  number and its retry gets the next one. The invoice is numbered in the requested sequence
  and dated today, like every issued invoice.

  It runs as the caller, so the role of the API key's member or company account decides, as for
  `:issue` itself.
  """

  use Ash.Resource.Actions.Implementation

  alias Ecto.Adapters.SQL
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.NumberFormat
  alias Firmowid.Invoicing.SalesInvoice.Numbering
  alias Firmowid.Ksef.VatRate
  alias Firmowid.LocalDate
  alias Firmowid.Repo

  @buyer_fields [
    :buyer_type,
    :buyer_id,
    :buyer_full_name,
    :buyer_given_name,
    :buyer_surname,
    :buyer_address,
    :buyer_country,
    :buyer_address_country,
    :buyer_email,
    :buyer_phone
  ]

  @invoice_fields [
    :sale_date,
    :paid_on,
    :due_date,
    :payment_method,
    :currency,
    :seller_account_number,
    :invoice_note,
    :should_send_emails,
    :third_parties
  ]

  @result_load [
    :amount,
    :ksef_submission_status,
    sales_invoice_items: [:net_value, :vat_value, :gross_value]
  ]

  @impl true
  def run(input, _opts, context) do
    opts = Ash.Context.to_opts(context)
    external_id = input.arguments.external_id

    with :ok <- lock_issuance(context.tenant),
         {:ok, invoice} <- find_or_issue(external_id, input.arguments, opts) do
      # The caller learns the amount and the KSeF status of a new and of an earlier invoice alike.
      Ash.load(invoice, @result_load, opts)
    end
  end

  defp find_or_issue(external_id, arguments, opts) do
    case Invoicing.get_sales_invoice_by_external_id(
           external_id,
           Keyword.put(opts, :not_found_error?, false)
         ) do
      {:ok, %SalesInvoice{} = invoice} -> {:ok, invoice}
      {:ok, nil} -> issue(arguments, opts)
      {:error, error} -> {:error, error}
    end
  end

  defp lock_issuance(organization_id) do
    lock_key = "sales_invoice_issuance:#{organization_id}"

    with {:ok, _result} <-
           SQL.query(Repo, "SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [lock_key]),
         do: :ok
  end

  defp issue(arguments, opts) do
    today = LocalDate.today()

    # An explicit null in the request means the default, like a missing field: the arguments
    # allow nil because JSON:API would otherwise require them in every request.
    numbering_format = arguments.numbering_format || :monthly

    # The invoice type follows the country, so the code is normalized before it decides.
    buyer_country =
      (arguments.buyer_country || "PL")
      |> String.trim()
      |> String.upcase()
      |> CountryCodes.normalize()

    invoice_number =
      opts
      |> Numbering.read_all_invoice_numbers()
      |> Numbering.next_number(
        NumberFormat.standard(numbering_format, arguments[:numbering_series]),
        today
      )

    buyer_id_type = CountryCodes.tax_id_type(buyer_country, nil, arguments[:buyer_type])

    invoice_input =
      arguments
      |> Map.take(@buyer_fields ++ @invoice_fields)
      |> Map.merge(%{
        buyer_country: buyer_country,
        invoice_type: invoice_type(buyer_country, buyer_id_type),
        is_reverse_charge: reverse_charge?(buyer_country, buyer_id_type, arguments.items),
        invoice_number: invoice_number,
        sale_date: arguments[:sale_date] || today,
        sales_invoice_items:
          arguments.items
          |> Enum.with_index()
          |> Enum.map(fn {item, index} -> Map.put(item, :index, index) end)
      })

    Invoicing.issue_sales_invoice(
      %{input: invoice_input, outside_ksef: arguments.outside_ksef || false},
      opts
      |> Keyword.update(
        :context,
        %{analytics_source: :api, warn_on_transaction_hooks?: false},
        &Map.merge(&1, %{analytics_source: :api, warn_on_transaction_hooks?: false})
      )
      |> Keyword.put(:private_arguments, %{external_id: arguments.external_id})
    )
  end

  # A buyer charged Polish VAT, including a consumer abroad, needs the template that shows it.
  defp invoice_type(buyer_country, buyer_id_type),
    do: if(VatRate.domestic?(buyer_country, buyer_id_type), do: :poland, else: :foreign)

  # Follows from the buyer, as in the invoice creator. Reverse charge sets the rate of every line,
  # so an order that states another one, such as Polish VAT on a service taxed in Poland, has none.
  defp reverse_charge?(buyer_country, buyer_id_type, items) do
    rates = [nil, "oo", VatRate.reverse_charge_rate(buyer_country, buyer_id_type)]

    VatRate.reverse_charge_by_default?(buyer_id_type) and
      Enum.all?(items, &(&1[:vat_rate] in rates))
  end
end
