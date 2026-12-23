defmodule Firmowid.Assistant.Changes.AllowNotes do
  @moduledoc """
  Decides on every turn whether the assistant may remember the conversation.

  A new conversation starts with `noted_until` at its beginning. A turn without memory, such as
  one a superuser wrote as the user, clears it for good: notes would mix in what the user did
  not say.
  """
  use Ash.Resource.Change

  alias Firmowid.Assistant.Memory

  @impl true
  def change(changeset, _opts, context) do
    cond do
      not Memory.available?(context.actor) ->
        Ash.Changeset.force_change_attribute(changeset, :noted_until, nil)

      changeset.action_type == :create ->
        Ash.Changeset.force_change_attribute(changeset, :noted_until, DateTime.utc_now())

      true ->
        changeset
    end
  end
end
