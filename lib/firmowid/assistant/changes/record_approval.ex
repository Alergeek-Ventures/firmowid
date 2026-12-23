defmodule Firmowid.Assistant.Changes.RecordApproval do
  @moduledoc """
  Binds the user's decision to the unanswered calls in the validated plan. A denied call the card
  refused keeps the reason the user read there, so the assistant knows it too.
  """
  use Ash.Resource.Change

  alias Firmowid.Assistant

  @impl true
  def change(changeset, _opts, context) do
    decision = Ash.Changeset.get_argument(changeset, :decision)
    refusals = Ash.Changeset.get_argument(changeset, :refusals)

    messages =
      Assistant.list_messages!(%{conversation_id: changeset.data.id},
        actor: context.actor,
        tenant: context.tenant,
        page: false
      )

    approvals =
      changeset.data
      |> Map.put(:messages, messages)
      |> Assistant.pending_calls()
      |> Map.new(&{&1["id"], decision(decision, refusals[&1["id"]])})

    Ash.Changeset.force_change_attribute(changeset, :approvals, approvals)
  end

  defp decision(:deny, refusal) when is_binary(refusal), do: %{"refusal" => refusal}
  defp decision(decision, _refusal), do: Atom.to_string(decision)
end
