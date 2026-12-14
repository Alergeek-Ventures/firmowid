defmodule Firmowid.Invoicing.Changes.ReconcileHistory do
  @moduledoc """
  Leaves an invoice imported more than two months after its issue to
  `Firmowid.Invoicing.HistoryReconciliation`: marks it as awaiting it, which keeps it from being
  overdue, and queues it for the organization.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Workers.HistoryReconciliationWorker
  alias Firmowid.LocalDate

  @history_months 2

  @doc "Marks a historical invoice and queues its reconciliation."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, _context) do
    issue_date = Ash.Changeset.get_attribute(changeset, :issue_date)
    history_end = Date.shift(LocalDate.today(), month: -@history_months)

    if (reconcile?(changeset) and issue_date) && Date.before?(issue_date, history_end) do
      changeset
      |> Ash.Changeset.force_change_attribute(:awaiting_history_reconciliation, true)
      |> Ash.Changeset.after_action(fn _changeset, invoice ->
        with {:ok, _job} <- HistoryReconciliationWorker.enqueue(invoice.organization_id),
             do: {:ok, invoice}
      end)
    else
      changeset
    end
  end

  # Sales invoices: only the documents history reconciliation reads, VAT and settlement invoices
  # and standalone corrections. A correction's shares are written once it is saved, so the invoices a collective
  # one divides its amounts among stand in for them here. A correction of an advance invoice, paid
  # on issue, is never reconciled, and a cost invoice always awaits it.
  defp reconcile?(%{resource: SalesInvoice} = changeset) do
    kind = Ash.Changeset.get_attribute(changeset, :ksef_invoice_kind)

    kind in [:vat, :settlement] or
      (kind in [:kor, :kor_settlement] and
         SalesInvoice.standalone_correction?(%{
           ksef_invoice_kind: kind,
           corrected_invoice_id: Ash.Changeset.get_attribute(changeset, :corrected_invoice_id),
           given_correction_shares: List.wrap(changeset.context[:collective_correction_invoices])
         }))
  end

  defp reconcile?(_changeset), do: true
end
