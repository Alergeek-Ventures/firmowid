defmodule Firmowid.Invoicing.Changes.DefaultWizardThirdParties do
  @moduledoc """
  Starts a wizard draft's third parties over for its new buyer: the parties the buyer's counterparty
  gives new invoices by default (`Firmowid.Invoicing.CounterpartyThirdParty`), or none for a buyer
  typed in without a counterparty. The parties of a copied invoice belong to its buyer, not to
  another one.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing

  @doc "Puts the new buyer's default parties on the draft."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    case Ash.Changeset.get_attribute(changeset, :counterparty_id) do
      nil ->
        Ash.Changeset.change_attribute(changeset, :third_parties, [])

      buyer_id ->
        case Invoicing.default_third_party_inputs(buyer_id, Ash.Context.to_opts(context)) do
          {:ok, parties} -> Ash.Changeset.change_attribute(changeset, :third_parties, parties)
          {:error, error} -> Ash.Changeset.add_error(changeset, error)
        end
    end
  end
end
