defmodule Firmowid.Finances.Changes.RefuseChangedStatus do
  @moduledoc """
  Stops the action when the record's status is no longer the one its caller read.

  Belongs after `get_and_lock_for_update()`, which replaces the caller's copy with the locked
  row, and before a change that calls another service: a `filter` on the write would come
  after that call. AshOban cancels a job that ends with this error.
  """
  use Ash.Resource.Change

  alias Ash.Error.Changes.StaleRecord

  @impl true
  def change(changeset, _opts, _context) do
    read_status = changeset.data.status

    Ash.Changeset.before_action(changeset, fn changeset ->
      if changeset.data.status == read_status do
        changeset
      else
        error = StaleRecord.exception(resource: changeset.resource, field: :status)
        Ash.Changeset.add_error(changeset, error)
      end
    end)
  end
end
