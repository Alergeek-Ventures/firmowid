defmodule Firmowid.Core.User.Changes.SignInWithProvider do
  @moduledoc """
  Takes the address of a Facebook, Microsoft or Apple sign-in and refuses one that is not proven.

  A provider account that is already connected signs in whatever its address says now. A new one
  leads to an account, existing or not, only by an address the provider vouches for (see
  `Firmowid.Core.IdentityProvider.proven_email?/2`). Any other ends in an `EmailNotProven` error,
  after which the sign-in callback sends a code to the address and connects the provider account
  once the code comes back (see `Firmowid.Core.User.Changes.ConnectProvenIdentity`).

  The provider's tokens are dropped: nothing uses them after the sign-in.

  A signed-in account connecting a provider in the settings is left to
  `Firmowid.Core.User.Changes.ConnectToSignedInAccount`.
  It must run before `AshAuthentication.Strategy.OAuth2.IdentityChange`.
  """
  use Ash.Resource.Change

  alias AshAuthentication.Errors.CannotConfirmUnconfirmedUser
  alias AshAuthentication.Strategy.OAuth2
  alias Firmowid.Core.IdentityProvider
  alias Firmowid.Core.User
  alias Firmowid.Core.UserIdentity

  defmodule EmailNotProven do
    @moduledoc "A sign-in with a new provider account whose address nobody has proven."
    use Splode.Error, fields: [:provider, :uid, :email], class: :forbidden

    @impl true
    def message(%{provider: provider}), do: "The address of the #{provider} account is not proven"
  end

  @doc false
  @impl true
  def change(changeset, opts, %{actor: actor}) do
    provider = Keyword.fetch!(opts, :provider)
    user_info = Ash.Changeset.get_argument(changeset, :user_info)
    proven? = IdentityProvider.proven_email?(provider, user_info)

    changeset
    |> Ash.Changeset.set_argument(:user_info, Map.put(user_info, "email_verified", proven?))
    |> Ash.Changeset.set_argument(:oauth_tokens, %{})
    |> Ash.Changeset.change_attribute(:email, user_info["email"])
    |> require_proven_email(provider, user_info, proven?, actor)
    |> Ash.Changeset.after_action(&require_confirmed/2)
  end

  defp require_proven_email(changeset, _provider, _user_info, _proven?, %User{}), do: changeset

  defp require_proven_email(changeset, provider, user_info, proven?, _actor) do
    uid = OAuth2.uid_from_user_info(user_info)
    email = user_info["email"]

    Ash.Changeset.before_action(changeset, fn changeset ->
      if (proven? and is_binary(email)) or is_nil(uid) or UserIdentity.connected(provider, uid) do
        changeset
      else
        Ash.Changeset.add_error(
          changeset,
          EmailNotProven.exception(provider: provider, uid: uid, email: email)
        )
      end
    end)
  end

  # As with Google: somebody else may have set the password of an unconfirmed account.
  defp require_confirmed(_changeset, %User{confirmed_at: nil}) do
    {:error, CannotConfirmUnconfirmedUser.exception(resource: User, confirmation_strategy: :confirm)}
  end

  defp require_confirmed(_changeset, user), do: {:ok, user}
end
