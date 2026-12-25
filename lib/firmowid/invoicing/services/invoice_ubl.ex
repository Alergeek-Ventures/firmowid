defmodule Firmowid.Invoicing.Services.InvoiceUbl do
  @moduledoc """
  Renders a sales invoice as a UBL 2.1 file that follows EN 16931, the European standard for
  electronic invoices, which accounting programs in other EU countries read.

  Covers the ordinary invoice for a company in another EU country without Polish VAT: services on
  which the buyer settles the VAT (reverse charge) and goods sold at 0% (intra-Community supply,
  WDT). Every other invoice is refused with a reason. `invoice_ubl_example.xml` and
  `invoice_ubl_goods_example.xml` show the results.

  The file goes to the client beside the PDF, not instead of it: a buyer abroad gets a KSeF
  invoice marked with its verification code, which the PDF carries. The file links to the same
  verification page.
  """

  import Firmowid.Ksef.Services.InvoiceRenderer,
    only: [
      address_country: 1,
      buyer_address_country: 1,
      buyer_name: 1,
      format_decimal: 1,
      format_quantity: 1,
      format_unit_price: 1
    ]

  alias Firmowid.Core.Validations.ValidateIban
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.EuVatNumber
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Validations.ValidateSellerAccountForTransfer
  alias Firmowid.Ksef

  require EEx

  # Codes of UN/ECE Recommendation 20, which EN 16931 takes units from: an hour and a piece. The
  # invoice form offers "godz." and "szt."; an invoice imported from KSeF may spell them otherwise.
  @units %{
    "godz" => "HUR",
    "h" => "HUR",
    "godz/h" => "HUR",
    "szt" => "C62",
    "pcs" => "C62",
    "szt/pcs" => "C62"
  }

  # Codes of UNCL 4461 for the payment methods that have one of their own; "1" is an instrument
  # the code list does not define, which the file then names.
  @payment_codes %{cash: "10", check: "20", card: "48"}
  @other_payment_code "1"

  # The VAT category of the whole invoice: K for goods, AE for services. One invoice does not mix
  # them, because an intra-Community supply covers all of its lines or none (BR-IC-01).
  @goods_rates ["0 WDT"]
  @service_rates ["oo", "np II"]

  @loads [
    :settlement_entries,
    :third_parties,
    :corrections,
    :collective_correction_shares,
    sales_invoice_items: [:net_value, :vat_value]
  ]

  @typedoc "Why an invoice has no file. A unit comes with its name on the invoice."
  @type reason ::
          :draft
          | :kind
          | :corrected
          | :buyer_country
          | :buyer_vat_number
          | :third_parties
          | :paid
          | :vat_rate
          | :reverse_charge
          | :discount
          | :incomplete
          | {:unit, String.t()}

  @doc """
  Whether the buyer is one this file is for: a company with an EU VAT number of another country.
  """
  @spec eu_company?(SalesInvoice.t()) :: boolean()
  def eu_company?(%SalesInvoice{} = invoice) do
    CountryCodes.tax_id_type(
      invoice.buyer_country,
      invoice.buyer_pesel,
      invoice.buyer_type,
      invoice.buyer_other_tax_id
    ) == :eu_vat
  end

  @doc """
  Checks whether `render/2` covers the invoice. `opts` are Ash options; `lazy?: true` reuses what
  the caller has loaded.
  """
  @spec check(SalesInvoice.t(), keyword()) :: :ok | {:error, reason()}
  def check(%SalesInvoice{} = invoice, opts), do: invoice |> Ash.load!(@loads, opts) |> check_loaded()

  @doc "Renders the invoice, or refuses one this format does not cover here. `opts` are Ash options."
  @spec render(SalesInvoice.t(), keyword()) :: {:ok, binary()} | {:error, reason()}
  def render(%SalesInvoice{} = invoice, opts) do
    invoice = Ash.load!(invoice, @loads, opts)

    with :ok <- check_loaded(invoice),
         do:
           {:ok,
            invoice
            |> assigns()
            |> do_render()
            |> Phoenix.HTML.safe_to_string()
            |> remove_control_characters()}
  end

  # XML 1.0 does not allow these characters, which text pasted from elsewhere may contain.
  defp remove_control_characters(xml), do: String.replace(xml, ~r/[\x00-\x08\x0B\x0C\x0E-\x1F]/, "")

  @doc "Whether the PDF has a code that leads the buyer to the invoice in KSeF."
  @spec ksef_code?(SalesInvoice.t()) :: boolean()
  def ksef_code?(%SalesInvoice{ksef_number: nil, ksef_offline_xml: xml}), do: is_binary(xml)
  def ksef_code?(%SalesInvoice{ksef_invoice_checksum: checksum}), do: is_binary(checksum)

  # The page the PDF's code leads to.
  defp verification_url(invoice) do
    cond do
      not ksef_code?(invoice) -> nil
      is_nil(invoice.ksef_number) -> Ksef.offline_invoice_url(invoice)
      true -> Ksef.invoice_url!(invoice)
    end
  end

  @doc "Whether the invoice sells goods (WDT), so that the file states the country of their delivery."
  @spec goods?(SalesInvoice.t()) :: boolean()
  def goods?(%SalesInvoice{sales_invoice_items: items}), do: Enum.any?(items, &(&1.vat_rate in @goods_rates))

  @doc "The country the file states as the one the goods were delivered to: the one of the buyer's address."
  @spec delivery_country(SalesInvoice.t()) :: String.t()
  def delivery_country(%SalesInvoice{} = invoice), do: invoice |> buyer_address_country() |> address_country()

  EEx.function_from_file(
    :defp,
    :do_render,
    "lib/firmowid/invoicing/services/invoice_ubl.xml.eex",
    [:assigns],
    engine: Phoenix.HTML.Engine,
    trim: true
  )

  defp check_loaded(invoice) do
    with :ok <- check_document(invoice),
         :ok <- check_buyer(invoice),
         :ok <- check_items(invoice),
         do: check_complete(invoice)
  end

  defp check_document(invoice) do
    cond do
      is_nil(invoice.invoice_number) ->
        {:error, :draft}

      invoice.ksef_invoice_kind != :vat ->
        {:error, :kind}

      # The file states the invoice as issued, which a correction has changed since.
      invoice.corrections != [] or invoice.collective_correction_shares != [] ->
        {:error, :corrected}

      not is_nil(invoice.paid_on) or invoice.settlement_entries != [] ->
        {:error, :paid}

      invoice.third_parties != [] ->
        {:error, :third_parties}

      true ->
        :ok
    end
  end

  # Greek VAT numbers start with EL, which the official rules (BR-CO-09 in 1.3.17) do not accept.
  defp check_buyer(invoice) do
    cond do
      not eu_company?(invoice) or CountryCodes.normalize(invoice.buyer_country) == "EL" ->
        {:error, :buyer_country}

      not match?({:ok, _number}, EuVatNumber.check(invoice.buyer_country, invoice.buyer_id)) ->
        {:error, :buyer_vat_number}

      true ->
        :ok
    end
  end

  defp check_items(%{sales_invoice_items: items} = invoice) do
    unknown_unit = Enum.find(items, &is_nil(unit_code(&1.unit)))

    cond do
      items == [] ->
        {:error, :incomplete}

      Enum.any?(items, &(not Decimal.equal?(&1.vat_value, 0))) ->
        {:error, :vat_rate}

      is_nil(vat_category(invoice)) ->
        {:error, no_category(items)}

      Enum.any?(items, &reduced?/1) ->
        {:error, :discount}

      unknown_unit ->
        {:error, {:unit, unknown_unit.unit}}

      true ->
        :ok
    end
  end

  # Services that would have a file if the invoice said that the buyer settles the VAT.
  defp no_category(items),
    do: if(Enum.all?(items, &(&1.vat_rate in @service_rates)), do: :reverse_charge, else: :vat_rate)

  defp reduced?(item), do: not Decimal.equal?(item.discount || 0, 0) or Decimal.negative?(item.unit_price)

  defp check_complete(invoice) do
    texts = [
      invoice.currency,
      invoice.seller_nip,
      invoice.seller_display_name,
      invoice.seller_address,
      invoice.buyer_address,
      buyer_name(invoice)
    ]

    # The day the goods were delivered is required (BR-IC-11); services go without it.
    dates = [
      invoice.issue_date,
      invoice.due_date | if(goods?(invoice), do: [invoice.sale_date], else: [])
    ]

    if Enum.all?(dates) and Enum.all?(texts, &(String.trim(&1 || "") != "")),
      do: :ok,
      else: {:error, :incomplete}
  end

  defp vat_category(%{sales_invoice_items: items} = invoice) do
    cond do
      Enum.all?(items, &(&1.vat_rate in @goods_rates)) ->
        %{code: "K", reason_code: "VATEX-EU-IC", reason: "Intra-community supply"}

      invoice.is_reverse_charge == true and Enum.all?(items, &(&1.vat_rate in @service_rates)) ->
        %{code: "AE", reason_code: "VATEX-EU-AE", reason: "Reverse charge"}

      true ->
        nil
    end
  end

  defp assigns(invoice) do
    total =
      Enum.reduce(invoice.sales_invoice_items, Decimal.new(0), &Decimal.add(&1.net_value, &2))

    %{
      invoice: invoice,
      note: note(invoice),
      ksef_url: verification_url(invoice),
      seller: %{
        name: invoice.seller_display_name,
        address: invoice.seller_address,
        country: "PL",
        vat_id: "PL" <> invoice.seller_nip
      },
      buyer: %{
        name: buyer_name(invoice),
        address: invoice.buyer_address,
        country: delivery_country(invoice),
        vat_id: CountryCodes.normalize(invoice.buyer_country) <> invoice.buyer_id
      },
      delivery_country: if(goods?(invoice), do: delivery_country(invoice)),
      vat: vat_category(invoice),
      payment: payment(invoice),
      total: format_decimal(total)
    }
  end

  # What the PDF says and the file has no field for. One note, because programs that read the
  # stricter Peppol profile expect at most one.
  defp note(invoice) do
    [
      invoice.ksef_number && "KSeF: " <> invoice.ksef_number,
      invoice.split_payment && "Split payment (mechanizm podzielonej płatności)",
      invoice.is_cash_account && "Cash accounting (metoda kasowa)",
      invoice.seller_account_bank_name && "Bank: " <> invoice.seller_account_bank_name,
      invoice.seller_account_description,
      invoice.invoice_note
    ]
    |> Enum.reject(&(&1 in [nil, false, ""]))
    |> Enum.join("\n")
  end

  # As on the PDF, the account shows with every payment method, also when the invoice names none.
  defp payment(invoice) do
    account = account(invoice.seller_account_number)

    case payment_method(invoice) do
      # A transfer must state its account (BR-61).
      {"30", _name} when is_nil(account) ->
        nil

      {nil, _name} when is_nil(account) ->
        nil

      {code, name} ->
        %{
          code: code || @other_payment_code,
          name: name,
          account: account,
          swift: invoice.seller_account_swift
        }
    end
  end

  defp payment_method(%{payment_description: description}) when is_binary(description),
    do: {@other_payment_code, description}

  defp payment_method(%{payment_method: nil}), do: {nil, nil}
  defp payment_method(%{payment_method: :transfer}), do: {"30", nil}

  defp payment_method(%{payment_method: method}),
    do: {Map.get(@payment_codes, method, @other_payment_code), Phoenix.Naming.humanize(method)}

  defp account(number) when number in [nil, ""], do: nil

  defp account(number), do: number |> ValidateSellerAccountForTransfer.compact() |> ValidateIban.with_polish_prefix()

  defp unit_code(unit), do: Map.get(@units, unit |> String.downcase() |> String.replace([" ", "."], ""))
end
