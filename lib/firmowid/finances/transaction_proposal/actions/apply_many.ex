defmodule Firmowid.Finances.TransactionProposal.Actions.ApplyMany do
  @moduledoc """
  Applies the chosen proposals one by one, each in a database transaction of its own: one that no
  longer holds must not stop the others, and a long transaction would keep the company's event log
  locked. An unexpected error stops the rest; what was applied before it keeps its batch, and calling
  again with the same ids goes on with what is left.
  """
  use Ash.Resource.Actions.Implementation

  alias Ash.Error.Invalid
  alias Firmowid.Finances
  alias Firmowid.Scope

  @impl true
  def run(%{arguments: %{ids: ids}}, _opts, context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}
    batch_id = Ash.UUIDv7.generate()

    with {:ok, proposals} <-
           Finances.list_transaction_proposals(%{ids: ids, state: :pending},
             query: [sort: ["transaction.booking_date": :asc, id: :asc]],
             scope: scope
           ),
         {:ok, applied} <-
           each(proposals, &Finances.apply_transaction_proposal(&1, batch_id, scope: scope)) do
      {:ok,
       %{
         batch_id: if(applied != [], do: batch_id),
         applied: length(applied),
         left_as_is: Enum.uniq(ids) -- applied
       }}
    end
  end

  @doc "Runs `change` on every proposal and returns the ids of those that still held."
  @spec each([struct()], (struct() -> {:ok, struct()} | {:error, term()})) ::
          {:ok, [Ash.UUID.t()]} | {:error, term()}
  def each(proposals, change) do
    Enum.reduce_while(proposals, {:ok, []}, fn %{id: id} = proposal, {:ok, done} ->
      case change.(proposal) do
        {:ok, _changed} -> {:cont, {:ok, [id | done]}}
        {:error, %Invalid{}} -> {:cont, {:ok, done}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end
end
