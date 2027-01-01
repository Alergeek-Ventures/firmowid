defmodule Firmowid.Finances.TransactionProposal.Actions.UndoBatch do
  @moduledoc "Undoes the proposals applied in one batch, each on its own, as `ApplyMany` applied them."
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Finances
  alias Firmowid.Finances.TransactionProposal.Actions.ApplyMany
  alias Firmowid.Scope

  @impl true
  def run(%{arguments: %{batch_id: batch_id}}, _opts, context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}

    with {:ok, proposals} <-
           Finances.list_transaction_proposals(%{batch_id: batch_id, state: :applied},
             scope: scope
           ),
         {:ok, undone} <-
           ApplyMany.each(proposals, &Finances.undo_transaction_proposal(&1, scope: scope)) do
      {:ok, %{undone: length(undone), left_as_is: Enum.map(proposals, & &1.id) -- undone}}
    end
  end
end
