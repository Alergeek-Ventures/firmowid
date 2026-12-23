defmodule Firmowid.Assistant.Changes.ReplaceNotes do
  @moduledoc """
  Saves the conversation's new notes in place of the ones they make outdated.

  A note to replace that is gone was deleted by the user while the model was writing, and the new
  notes may repeat it, so nothing is saved then.
  """
  use Ash.Resource.Change

  alias Firmowid.Assistant.Note

  require Ash.Query

  @impl true
  def change(changeset, _opts, context) do
    said_at = Ash.Changeset.get_argument(changeset, :noted_until)

    notes =
      for %{"kind" => kind, "text" => text} <- Ash.Changeset.get_argument(changeset, :notes) do
        %{
          kind: kind,
          text: text,
          user_id: changeset.data.user_id,
          first_at: said_at,
          last_at: said_at
        }
      end

    changeset
    |> Ash.Changeset.after_action(&delete_outdated(&1, &2, context))
    |> Ash.Changeset.manage_relationship(:notes, notes, type: :create)
  end

  defp delete_outdated(changeset, conversation, context) do
    ids = Ash.Changeset.get_argument(changeset, :outdated_ids)

    Note
    |> Ash.Query.filter(id in ^ids and user_id == ^conversation.user_id)
    |> Note.destroy(
      actor: context.actor,
      tenant: context.tenant,
      context: context.source_context,
      return_destroyed?: true,
      bulk_options: [strategy: [:atomic, :stream], return_errors?: true, stop_on_error?: true]
    )
    |> Note.all_or_stale(ids, conversation)
  end
end
