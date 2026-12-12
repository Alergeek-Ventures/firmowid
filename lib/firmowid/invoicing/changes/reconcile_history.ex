defmodule Firmowid.Invoicing.Changes.ReconcileHistory do
  @moduledoc """
  Leaves an invoice imported more than two months after its issue to
  `Firmowid.Invoicing.HistoryReconciliation`: marks it as awaiting it, which keeps it from being
  overdue, and queues it for the organization.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.Workers.HistoryReconciliationWorker
  alias Firmowid.LocalDate

  @history_months 2

  @doc "Marks a historical invoice and queues its reconciliation."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, _context) do
    issue_date = Ash.Changeset.get_attribute(changeset, :issue_date)
    history_end = Date.shift(LocalDate.today(), month: -@history_months)

    if issue_date && Date.before?(issue_date, history_end) do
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
end
