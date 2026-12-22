defmodule Firmowid.Invoicing.Changes.FillWizardFromProForma do
  @moduledoc """
  Fills a browser wizard with a pro forma's data, ready to be issued as its VAT invoice.

  Nothing is saved among the invoices until the wizard issues the invoice and links it to the pro
  forma (see `Firmowid.Invoicing.Actions.IssueWizardState`). With the `transaction_id` of the
  transfer that paid the pro forma, the sale date is the day the transfer was booked, and the issued
  invoice is matched to it; without one the sale is only assumed to be today. The payment term keeps
  its length, counted from today.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.Types.ProFormaItem
  alias Firmowid.Invoicing.Types.ThirdPartyInput
  alias Firmowid.LocalDate

  @impl true
  def change(changeset, _opts, context) do
    opts = Ash.Context.to_opts(context)
    transaction_id = Ash.Changeset.get_argument(changeset, :transaction_id)

    with {:ok, %{sales_invoice_id: nil} = pro_forma} <-
           changeset |> Ash.Changeset.get_argument(:pro_forma_id) |> Invoicing.get_pro_forma(opts),
         {:ok, sale_date} <- sale_date(transaction_id, opts) do
      fill(changeset, pro_forma, transaction_id, sale_date)
    else
      {:ok, _invoiced} ->
        Ash.Changeset.add_error(changeset, message: ProFormaInvoice.already_invoiced_message())

      {:error, error} ->
        Ash.Changeset.add_error(changeset, error)
    end
  end

  defp sale_date(nil, _opts), do: {:ok, LocalDate.today()}

  defp sale_date(transaction_id, opts) do
    with {:ok, transaction} <- Finances.get_transaction(transaction_id, opts),
         do: {:ok, transaction.booking_date}
  end

  defp fill(changeset, pro_forma, transaction_id, sale_date) do
    wizard_fields = Ash.Resource.Info.attribute_names(changeset.resource)

    attributes =
      pro_forma
      |> Map.take(ProFormaInvoice.document_fields())
      |> Map.filter(fn {field, _value} -> field in wizard_fields end)
      |> Map.merge(%{
        step: :preview,
        ksef_invoice_kind: :vat,
        pro_forma_id: pro_forma.id,
        transaction_id: transaction_id,
        sale_date: sale_date,
        due_date: Date.add(LocalDate.today(), Date.diff(pro_forma.due_date, pro_forma.issue_date)),
        settlement_entries: Enum.map(pro_forma.settlement_entries, &Map.take(&1, [:kind, :amount, :reason])),
        third_parties: Enum.map(pro_forma.third_parties, &Map.take(&1, ThirdPartyInput.fields()))
      })

    changeset
    |> Ash.Changeset.force_change_attributes(attributes)
    |> Ash.Changeset.manage_relationship(
      :items,
      Enum.map(pro_forma.items, &Map.take(&1, ProFormaItem.fields())),
      type: :create
    )
  end
end
