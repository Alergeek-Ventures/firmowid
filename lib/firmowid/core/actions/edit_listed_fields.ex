defmodule Firmowid.Core.Actions.EditListedFields do
  @moduledoc """
  Changes only the listed fields of a record, through its primary update action, and leaves the
  others.

  The changes are a list instead of accepted attributes: a strict tool schema makes the model send
  every attribute, with null for those it leaves alone, and an accepted null would erase them.
  """
  use Ash.Resource.ManualUpdate

  @impl true
  def update(%{data: record, arguments: %{changes: changes}}, _opts, context),
    do: Ash.update(record, params(changes), Ash.Context.to_opts(context))

  # A change without a value clears its field.
  defp params(changes), do: Map.new(changes, &{&1.field, &1[:value]})
end
