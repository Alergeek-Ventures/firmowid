defmodule Firmowid.Invoicing.Changes.MakeUnitOf do
  @moduledoc """
  Makes a new counterparty a unit of the buyer in the `unit_of_id` argument, such as a school of
  its municipality: the invoice wizard then suggests it as the buyer's branch
  (`Firmowid.Invoicing.CounterpartyThirdParty`). Runs in the action's transaction, so a unit is
  never saved without its owner.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing

  @impl true
  def change(changeset, _opts, context) do
    case Ash.Changeset.get_argument(changeset, :unit_of_id) do
      nil ->
        changeset

      owner_id ->
        Ash.Changeset.after_action(changeset, fn _changeset, counterparty ->
          with {:ok, _relation} <-
                 Invoicing.create_counterparty_third_party(
                   %{buyer_id: owner_id, party_id: counterparty.id, role: :recipient},
                   Ash.Context.to_opts(context)
                 ),
               do: {:ok, counterparty}
        end)
    end
  end
end
