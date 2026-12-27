defmodule Firmowid.Core.User.Changes.ConnectToSignedInAccount do
  @moduledoc """
  Keeps a provider sign-in of an already signed-in account, which connects the provider in the
  settings, on that account.

  The strategy finds the account by the provider account alone, so without this it would
  create or sign in to another one. A provider account connected to another account ends in an
  `OtherAccount` error.

  A stolen session must not gain a lasting way in. A Google account therefore needs the account's
  own address; another address ends in the same `OtherAccount` error, which does not say which of
  the two it was, so the settings do not tell whether an address has an account. The other
  providers often carry another address (a private one, a phone's Apple account), so they take any,
  but only right after signing in (`Firmowid.Checks.RecentSignIn`) and from the settings' own button,
  whose mark comes in the action's private context (`:connecting_provider`, see
  `FirmowidWeb.Auth.Plugs.ProviderConnection`). Anything else ends in `SignInAgain`.

  The strategy also allows one identity of a provider per account, so the one connected before is
  removed here, in the action's transaction: it stays when the new one is not connected.
  It must run before `AshAuthentication.Strategy.OAuth2.IdentityChange`, and before
  `RejectBlockedProviderAccount`, whose error signs out and names the other account's block.
  """
  use Ash.Resource.Change

  alias AshAuthentication.Strategy.OAuth2
  alias Firmowid.Checks.RecentSignIn
  alias Firmowid.Core.User
  alias Firmowid.Core.UserIdentity

  defmodule OtherAccount do
    @moduledoc "A provider account that does not belong to the signed-in account."
    use Splode.Error, fields: [], class: :forbidden

    @impl true
    def message(_error), do: "The provider account does not belong to the signed-in account"
  end

  defmodule SignInAgain do
    @moduledoc "A provider account connected in a session that did not just sign in."
    use Splode.Error, fields: [], class: :forbidden

    @impl true
    def message(_error), do: "Connecting a provider account needs a recent sign-in"
  end

  @doc false
  @impl true
  def change(changeset, opts, %{actor: %User{} = user}) do
    provider = Keyword.fetch!(opts, :provider)
    uid = changeset |> Ash.Changeset.get_argument(:user_info) |> OAuth2.uid_from_user_info()

    changeset
    |> use_account_address(provider, user)
    |> Ash.Changeset.before_action(&connect(&1, provider, uid, user))
  end

  def change(changeset, _opts, _context), do: changeset

  # The strategy matches the account by the address, so the holder's own stands in for the provider's.
  defp use_account_address(changeset, :google, _user), do: changeset

  defp use_account_address(changeset, _provider, user) do
    user_info =
      changeset
      |> Ash.Changeset.get_argument(:user_info)
      |> Map.merge(%{"email" => to_string(user.email), "email_verified" => true})

    changeset
    |> Ash.Changeset.set_argument(:user_info, user_info)
    |> Ash.Changeset.force_change_attribute(:email, user.email)
  end

  defp connect(changeset, provider, uid, user) do
    cond do
      provider != :google and
          not (begun_in_settings?(changeset, provider) and RecentSignIn.match?(user, %{}, [])) ->
        Ash.Changeset.add_error(changeset, SignInAgain.exception([]))

      not own_address?(changeset, user) or connected_to_other?(provider, uid, user) ->
        Ash.Changeset.add_error(changeset, OtherAccount.exception([]))

      true ->
        UserIdentity.disconnect(user, provider, except: uid)
        changeset
    end
  end

  defp begun_in_settings?(changeset, provider),
    do: match?(%{private: %{connecting_provider: ^provider}}, changeset.context)

  defp own_address?(changeset, user),
    do: Ash.CiString.compare(Ash.Changeset.get_attribute(changeset, :email), user.email) == :eq

  defp connected_to_other?(_provider, nil, _user), do: false

  defp connected_to_other?(provider, uid, user) do
    case UserIdentity.connected(provider, uid) do
      nil -> false
      identity -> identity.user_id != user.id
    end
  end
end
