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

  alias Firmowid.Finances
  alias Firmowid.Invoicing.Services.ProFormaToInvoice
  alias Firmowid.LocalDate

  @impl true
  def change(changeset, _opts, context) do
    opts = Ash.Context.to_opts(context)
    transaction_id = Ash.Changeset.get_argument(changeset, :transaction_id)

    with {:ok, pro_forma} <-
           changeset |> Ash.Changeset.get_argument(:pro_forma_id) |> ProFormaToInvoice.fetch(opts),
         {:ok, sale_date} <- sale_date(transaction_id, opts) do
      fill(changeset, pro_forma, transaction_id, sale_date)
    else
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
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
      |> ProFormaToInvoice.fields()
      |> Map.filter(fn {field, _value} -> field in wizard_fields end)
      |> Map.merge(%{
        step: :preview,
        pro_forma_id: pro_forma.id,
        transaction_id: transaction_id,
        sale_date: sale_date
      })

    changeset
    |> Ash.Changeset.force_change_attributes(attributes)
    |> Ash.Changeset.manage_relationship(:items, ProFormaToInvoice.items(pro_forma), type: :create)
  end
end
