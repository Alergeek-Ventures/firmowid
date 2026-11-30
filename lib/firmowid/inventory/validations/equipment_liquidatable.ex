defmodule Firmowid.Inventory.Validations.EquipmentLiquidatable do
  @moduledoc """
  Validates that the equipment is not liquidated yet, nobody holds it, as its
  return must be recorded first even when it was lost, and it is not
  liquidated before the day it was added to the inventory or its last return.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Inventory.Equipment

  require Ash.Query

  @impl true
  def validate(changeset, _opts, context) do
    opts = Ash.Context.to_opts(context, tenant: changeset.tenant)
    equipment = Ash.Query.filter(Equipment, id == ^changeset.data.id)
    date = Ash.Changeset.get_attribute(changeset, :liquidated_on)

    cond do
      Ash.exists?(Ash.Query.filter(equipment, not is_nil(liquidated_on)), opts) ->
        {:error, field: :liquidated_on, message: gettext_noop("the equipment is already liquidated")}

      Ash.exists?(Ash.Query.filter(equipment, exists(assignments, is_nil(returned_on))), opts) ->
        {:error, field: :liquidated_on, message: gettext_noop("record the return of the equipment first")}

      added_after?(changeset.data, date) ->
        {:error,
         field: :liquidated_on,
         message: gettext_noop("cannot be earlier than the day the equipment was added to the inventory")}

      returned_after?(equipment, date, opts) ->
        {:error, field: :liquidated_on, message: gettext_noop("cannot be earlier than the last return of this equipment")}

      true ->
        :ok
    end
  end

  # A missing date is reported by the action's required attributes.
  defp added_after?(_equipment, nil), do: false

  defp added_after?(equipment, liquidated_on),
    do: Date.before?(liquidated_on, Firmowid.LocalDate.of(equipment.inserted_at))

  defp returned_after?(_equipment, nil, _opts), do: false

  defp returned_after?(equipment, liquidated_on, opts) do
    equipment
    |> Ash.Query.filter(exists(assignments, returned_on > ^liquidated_on))
    |> Ash.exists?(opts)
  end
end
