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
    Occurrences.add_missing(cycle, opts)
  end

  defp run(:update, _changeset, cycle, opts), do: Occurrences.sync(cycle, opts)
  defp run(:refresh, _changeset, cycle, opts), do: Occurrences.add_missing(cycle, opts)

  defp run(:resume, %{data: %{paused_on: paused_on}}, cycle, opts) do
    if paused_on, do: Occurrences.skip_missed(cycle, paused_on, opts)
    Occurrences.add_missing(cycle, opts)
  end

  defp run(:finish, _changeset, cycle, opts), do: Occurrences.remove_open(cycle, opts)
end
