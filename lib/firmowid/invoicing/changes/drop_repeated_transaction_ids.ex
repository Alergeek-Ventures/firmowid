defmodule Firmowid.Invoicing.Changes.DropRepeatedTransactionIds do
  @moduledoc """
  Keeps each of the given transaction IDs once. The relationship to the transactions is changed for
  every ID it gets, so one given twice would be linked twice, and removing it twice raises.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    case Ash.Changeset.fetch_argument(changeset, :transaction_ids) do
      {:ok, ids} when is_list(ids) ->
        Ash.Changeset.set_argument(changeset, :transaction_ids, Enum.uniq(ids))

      _missing ->
        changeset
    end
  end
end
