defmodule Firmowid.Invoicing.Actions.EditListedFields do
  @moduledoc """
  Changes only the listed fields of a record, through its primary update action, and leaves the
  others.

  The changes are a list instead of accepted attributes: a strict tool schema makes the model send
  every attribute, with null for those it leaves alone, and an accepted null would erase them.
  """
  use Ash.Resource.Actions.Implementation

  @impl true
  def run(%{resource: resource, arguments: %{id: id, changes: changes}}, _opts, context) do
    opts = Ash.Context.to_opts(context)

    with {:ok, record} <- Ash.get(resource, id, opts),
         {:ok, _record} <- Ash.update(record, params(changes), opts),
         do: :ok
  end

  @doc "The update's input the changes stand for; a change without a value clears its field."
  @spec params([%{required(:field) => atom(), optional(:value) => String.t() | nil}]) :: %{
          atom() => String.t() | nil
        }
  def params(changes), do: Map.new(changes, &{&1.field, &1[:value]})
end
