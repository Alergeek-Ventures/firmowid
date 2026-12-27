defmodule Firmowid.Invoicing.RecurringInvoice.Changes.SyncOccurrences do
  @moduledoc "Brings the occurrences in step with a cycle that was started, changed, resumed or ended."
  use Ash.Resource.Change

  alias Firmowid.Invoicing.RecurringInvoice.Occurrences

  @impl true
  def change(changeset, [step: step], context) do
    opts = Ash.Context.to_opts(context)

    Ash.Changeset.after_action(changeset, fn changeset, cycle ->
      run(step, changeset, cycle, opts)
      {:ok, cycle}
    end)
  end

  defp run(:start, changeset, cycle, opts) do
    Occurrences.add_first(cycle, Ash.Changeset.get_argument(changeset, :sales_invoice_id), opts)
    Occurrences.sync(cycle, nil, opts)
  end

  defp run(:sync, changeset, cycle, opts),
    do: Occurrences.sync(cycle, Ash.Changeset.get_argument(changeset, :changes_from), opts)

  defp run(:resume, _changeset, cycle, opts) do
    Occurrences.skip_missed(cycle, opts)
    Occurrences.sync(cycle, nil, opts)
  end

  defp run(:finish, _changeset, cycle, opts), do: Occurrences.remove_open(cycle, opts)
end
