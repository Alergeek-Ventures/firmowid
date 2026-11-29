defmodule Firmowid.Invoicing.Changes.PrepareSettlementEntries do
  @moduledoc """
  Prepares the `settlement_entries` argument for relationship management: numbers the charges and
  deductions in the order given and turns typed inputs and form params into plain attribute maps.

  A null list means "unchanged", so the argument is dropped and the saved entries stay.
  """
  use Ash.Resource.Change

  @fields [:id, :kind, :amount, :reason]

  @doc "Numbers the given entries by position, or drops a null list."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, _context) do
    case Ash.Changeset.fetch_argument(changeset, :settlement_entries) do
      {:ok, nil} ->
        Ash.Changeset.delete_argument(changeset, :settlement_entries)

      {:ok, entries} ->
        entries =
          entries
          |> Enum.with_index()
          |> Enum.map(fn {entry, index} -> entry |> attributes() |> Map.put(:index, index) end)

        Ash.Changeset.set_argument(changeset, :settlement_entries, entries)

      :error ->
        changeset
    end
  end

  defp attributes(entry) when is_struct(entry), do: entry |> Map.from_struct() |> attributes()

  defp attributes(entry) do
    for field <- @fields,
        value = Map.get(entry, field, Map.get(entry, to_string(field))),
        not is_nil(value),
        into: %{},
        do: {field, value}
  end
end
