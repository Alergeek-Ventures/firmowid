defmodule Firmowid.Timetracker.Changes.LinkCounterparty do
  @moduledoc """
  Links the project to the chosen counterparty of its organization, or to the one it was merged into
  when the form was opened before the merge.
  """
  use Ash.Resource.Change

  alias Ash.Changeset
  alias Firmowid.Invoicing.Counterparty

  @impl true
  def change(changeset, _opts, context) do
    id = Changeset.get_attribute(changeset, :counterparty_id)
    current_id = current_id(id, context)

    changeset
    |> Changeset.force_change_attribute(:counterparty_id, current_id)
    |> Changeset.manage_relationship(:counterparty, current_id, type: :append_and_remove)
  end

  defp current_id(nil, _context), do: nil

  # A missing one is left for the relationship to refuse.
  defp current_id(id, context) do
    case Counterparty.get(
           id,
           context |> Ash.Context.to_opts() |> Keyword.put(:not_found_error?, false)
         ) do
      {:ok, %Counterparty{} = counterparty} -> Counterparty.current_id(counterparty)
      _missing -> id
    end
  end
end
