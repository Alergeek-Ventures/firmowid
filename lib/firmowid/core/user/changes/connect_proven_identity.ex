defmodule Firmowid.Core.User.Changes.ConnectProvenIdentity do
  @moduledoc """
  Connects the provider account whose sign-in waited for its address to be proven, once a code sent
  to that address signs in.

  The provider account comes in the private context of the action (`:pending_identity`), which only
  the server sets, from the session of the browser that signed in with the provider (see
  `FirmowidWeb.Auth.Plugs.PendingIdentity`). It is connected only when the code was for the very
  address the provider gave, and never taken from another account.

  It must run after `AshAuthentication.Strategy.Otp.SignInChange`, whose hook checks the code.
  """
  use Ash.Resource.Change

  alias AshAuthentication.UserIdentity.Actions
  alias Firmowid.Core.UserIdentity

  @doc false
  @impl true
  def change(%{context: %{private: %{pending_identity: %{email: address} = pending}}} = changeset, _opts, _context) do
    email = changeset |> Ash.Changeset.get_argument(:email) |> to_string()

    if String.downcase(email) == String.downcase(address),
      do: Ash.Changeset.after_action(changeset, fn _changeset, user -> connect(user, pending) end),
      else: changeset
  end

  def change(changeset, _opts, _context), do: changeset

  defp connect(user, %{provider: provider, uid: uid}) do
    if UserIdentity.connected(provider, uid) do
      {:ok, user}
    else
      UserIdentity.disconnect(user, provider)

      attributes = %{
        user_id: user.id,
        user_info: %{"sub" => uid},
        oauth_tokens: %{},
        strategy: to_string(provider)
      }

      with {:ok, _identity} <- Actions.upsert(UserIdentity, attributes), do: {:ok, user}
    end
  end
end
