defmodule Firmowid.Core.OnboardingDraft.Changes.Broadcast do
  @moduledoc """
  Tells whoever follows an onboarding draft that it changed, once the change is committed.

  The message carries the states only (`ksef_state`, `ksef_failure`, `bank_state`), never the
  certificate, so a page open on the draft shows a connection's progress without reading it again.
  """
  use Ash.Resource.Change

  alias Firmowid.Core.OnboardingDraft

  @doc "Subscribes the calling process to the changes of the draft, as `{:onboarding_draft_changed, state}`."
  @spec subscribe(Ash.UUID.t()) :: :ok | {:error, term()}
  def subscribe(draft_id), do: Phoenix.PubSub.subscribe(Firmowid.PubSub, topic(draft_id))

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_transaction(changeset, fn
      _changeset, {:ok, %OnboardingDraft{} = draft} = result ->
        Phoenix.PubSub.broadcast(
          Firmowid.PubSub,
          topic(draft.id),
          {:onboarding_draft_changed,
           %{
             id: draft.id,
             ksef_state: draft.ksef_state,
             ksef_failure: draft.ksef_failure,
             bank_state: draft.bank_state
           }}
        )

        result

      _changeset, error ->
        error
    end)
  end

  defp topic(draft_id), do: "onboarding_draft:#{draft_id}"
end
