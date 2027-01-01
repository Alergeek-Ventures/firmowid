defmodule Firmowid.Finances.TransactionProposal.Changes.Reject do
  @moduledoc """
  Rejects a pending proposal and remembers it. A rejected invoice is also refused for the matching
  program, as "Not this invoice" in the inbox does, so nothing else links or proposes the pair.
  """
  use Ash.Resource.Change

  alias Ash.Changeset
  alias Ash.Error.Changes.StaleRecord
  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Scope

  @impl true
  def change(changeset, _opts, context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}

    Changeset.before_action(changeset, fn changeset ->
      with {:ok, %{state: :pending} = proposal} <-
             Finances.get_transaction_proposal(changeset.data.id,
               query: [lock: :for_update],
               scope: scope
             ),
           {:ok, _refused} <- refuse_pair(proposal, scope) do
        Changeset.force_change_attributes(changeset, %{
          state: :rejected,
          rejected_fingerprints: [proposal.fingerprint | proposal.rejected_fingerprints]
        })
      else
        {:ok, _settled_or_replaced} ->
          Changeset.add_error(changeset, StaleRecord.exception(resource: changeset.resource))

        {:error, error} ->
          Changeset.add_error(changeset, error)
      end
    end)
  end

  defp refuse_pair(%{kind: :connect_invoice} = proposal, scope) do
    Invoicing.refuse_payment_match(
      proposal.cost_invoice_id || proposal.sales_invoice_id,
      proposal.transaction_id,
      scope: scope
    )
  end

  defp refuse_pair(_proposal, _scope), do: {:ok, nil}
end
