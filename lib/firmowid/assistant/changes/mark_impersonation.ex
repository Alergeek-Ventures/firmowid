defmodule Firmowid.Assistant.Changes.MarkImpersonation do
  @moduledoc """
  Marks the conversation with whether a superuser started this turn as the user.

  The assistant's worker loads its actor without token claims, so impersonation is invisible
  there (see `Firmowid.Core.impersonator_id/1`). The mark travels in the trigger's metadata,
  which an older worker simply ignores.
  """
  use Ash.Resource.Change

  alias Firmowid.Core
  alias Firmowid.Core.User

  @impl true
  def change(changeset, _opts, context) do
    impersonated? = impersonated?(context.actor)

    Ash.Changeset.after_action(changeset, fn _changeset, conversation ->
      {:ok, Ash.Resource.put_metadata(conversation, :impersonated?, impersonated?)}
    end)
  end

  defp impersonated?(%User{} = actor), do: not is_nil(Core.impersonator_id(actor))
  defp impersonated?(_actor), do: false
end
