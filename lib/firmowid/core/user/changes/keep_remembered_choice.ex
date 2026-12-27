defmodule Firmowid.Core.User.Changes.KeepRememberedChoice do
  @moduledoc """
  Leaves a signed-in session as remembered as it was when its account connects a provider in the
  settings, which runs the provider's sign-in action.

  It must run before `AshAuthentication.Strategy.RememberMe.MaybeGenerateTokenChange`.
  """
  use Ash.Resource.Change

  @doc false
  @impl true
  def change(changeset, _opts, %{actor: nil}), do: changeset

  def change(changeset, _opts, _context), do: Ash.Changeset.set_private_argument(changeset, :remember_me, false)
end
