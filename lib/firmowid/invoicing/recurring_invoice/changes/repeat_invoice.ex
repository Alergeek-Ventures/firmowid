defmodule Firmowid.Invoicing.RecurringInvoice.Changes.RepeatInvoice do
  @moduledoc """
  Takes the pattern of a new cycle from an invoice issued before, as it stands after corrections.

  A month in an item name moves with each occurrence, and the seller's account is the default one of
  the currency, or the invoice's when there is none.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Changeset
  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.RecurringInvoice.MonthInName
  alias Firmowid.Invoicing.SalesInvoice.Numbering
  alias Firmowid.Invoicing.Services.SalesInvoiceCopy
  alias Firmowid.Invoicing.Types.ExpectedInvoiceInput
  alias Firmowid.Scope

  @impl true
  def change(changeset, _opts, context) do
    case Changeset.get_argument(changeset, :sales_invoice_id) do
      # Missing only when Ash checks who may run the action.
      nil -> changeset
      id -> changeset |> take_pattern(id, context) |> only_once(id, context)
    end
  end

  defp take_pattern(changeset, id, context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}

    with {:ok, %{ksef_invoice_kind: :vat, invoice_number: number, is_cancelled: false} = invoice}
         when is_binary(number) <-
           Invoicing.get_sales_invoice(id,
             scope: scope,
             load: [:is_cancelled, :settlement_entries]
           ),
         {:ok, copy} <-
           SalesInvoiceCopy.draft_input(id, Map.take(invoice, [:sale_date, :due_date]), scope),
         {:ok, default} <-
           Finances.get_default_bank_account_for_currency(invoice.currency, scope) do
      issue_date = invoice.issue_date

      pattern =
        copy
        |> Map.take(ExpectedInvoiceInput.fields())
        |> Map.merge(%{
          issue_date: issue_date,
          # A correction carries none, and the buyer still pays the original's.
          settlement_entries: Enum.map(invoice.settlement_entries, &Map.take(&1, [:kind, :amount, :reason])),
          seller_account_number: if(is_nil(default), do: invoice.seller_account_number),
          payment_days: max(Date.diff(invoice.due_date || issue_date, issue_date), 0)
        })
        |> Map.update!(:sales_invoice_items, fn items ->
          for item <- items, do: %{item | name: MonthInName.mark(item.name, issue_date)}
        end)

      Changeset.set_private_argument(changeset, :expected_invoice, pattern)
    else
      {:ok, _other} ->
        Changeset.add_error(changeset,
          message: gettext_noop("Only an issued invoice can repeat.")
        )

      {:error, error} ->
        Changeset.add_error(changeset, error)
    end
  end

  # Two clicks at once would otherwise begin two cycles.
  defp only_once(changeset, id, context) do
    Changeset.before_action(changeset, fn changeset ->
      :ok = Numbering.lock_issuance(context.tenant)

      opts = Ash.Context.to_opts(context, page: false, query: [filter: [sales_invoice_id: id]])

      case Invoicing.list_expected_invoices!(%{}, opts) do
        [] ->
          changeset

        _planned ->
          Changeset.add_error(changeset, message: gettext_noop("This invoice already repeats."))
      end
    end)
  end
end
