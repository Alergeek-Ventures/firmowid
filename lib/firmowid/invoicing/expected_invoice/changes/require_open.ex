defmodule Firmowid.Invoicing.ExpectedInvoice.Changes.RequireOpen do
  @moduledoc """
  Refuses to change an expected invoice that was skipped or made into an invoice, with
  `running_cycle?: true` also one whose cycle is paused. Runs after `get_and_lock_for_update()`, so of
  two people acting at once only the first succeeds.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.ExpectedInvoice

  @impl true
  def change(changeset, opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      case message(changeset.data, opts[:running_cycle?], context) do
        nil -> changeset
        message -> Ash.Changeset.add_error(changeset, message: message)
      end
    end)
  end

  defp message(expected, true, context) do
    expected
    |> Ash.load!(:recurring_invoice, Ash.Context.to_opts(context))
    |> ExpectedInvoice.unissuable_message()
  end

  defp message(expected, _any_cycle, _context), do: ExpectedInvoice.closed_message(expected)
end
