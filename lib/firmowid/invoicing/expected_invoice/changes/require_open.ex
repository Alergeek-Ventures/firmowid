defmodule Firmowid.Invoicing.ExpectedInvoice.Changes.RequireOpen do
  @moduledoc """
  Refuses to change an expected invoice that was skipped or made into an invoice. Runs after
  `get_and_lock_for_update()`, so of two people acting at once only the first succeeds.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.ExpectedInvoice

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      case ExpectedInvoice.closed_message(changeset.data) do
        nil -> changeset
        message -> Ash.Changeset.add_error(changeset, message: message)
      end
    end)
  end
end
