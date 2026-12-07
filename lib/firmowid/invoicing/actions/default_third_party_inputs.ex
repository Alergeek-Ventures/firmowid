defmodule Firmowid.Invoicing.Actions.DefaultThirdPartyInputs do
  @moduledoc """
  Builds the third parties a new invoice of a buyer starts with: the buyer's default parties
  (`CounterpartyThirdParty` with `is_default`), with their counterparties' current data, as
  invoice input. The invoice form and the API call it when a buyer is chosen.
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Invoicing.CounterpartyThirdParty
  alias Firmowid.Invoicing.Types.ThirdPartyInput

  @impl true
  def run(input, _opts, context) do
    opts = Ash.Context.to_opts(context)

    with {:ok, relations} <-
           CounterpartyThirdParty.list(
             %{buyer_id: input.arguments.buyer_id, is_default: true},
             Keyword.put(opts, :load, [:party])
           ) do
      {:ok,
       relations
       |> Enum.reject(&(&1.party.archived_at != nil))
       |> Enum.map(fn relation ->
         ThirdPartyInput.from_counterparty(
           relation.party,
           Map.take(relation, [:role, :role_description, :share])
         )
       end)}
    end
  end
end
