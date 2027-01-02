defmodule Firmowid.Core.User.Changes.RevokeAuthenticationOnPasswordChange do
  @moduledoc """
  Revokes browser sessions, OAuth connections, personal API keys, and the unused password
  reset links and sign-in codes when an update sets a new password.

  The password strategy hashes the new password in a `before_action` hook, so a
  `where: changing(:hashed_password)` condition is evaluated too early and never
  matches. This change checks the hash in hooks that run after it: a global change
  runs after the action's changes, so its `before_action` follows the hashing one.
  """

  use Ash.Resource.Change

  alias Ash.Resource.Change.Context
  alias Firmowid.Core.OauthConsent.Disconnection
  alias Firmowid.Core.User
  alias Firmowid.Core.User.Changes.RevokeAuthentication

  @doc false
  @impl true
  @spec change(Ash.Changeset.t(), keyword(), Context.t()) :: Ash.Changeset.t()
  def change(changeset, _opts, context) do
    changeset
    # Before the account row is written: ending the connections locks them before
    # that row (see `Firmowid.Core.OauthConsent.Disconnection`).
    |> Ash.Changeset.before_action(fn changeset ->
      if Ash.Changeset.changing_attribute?(changeset, :hashed_password) do
        case Disconnection.disconnect({:person, changeset.data.id}) do
          :ok -> changeset
          {:error, error} -> Ash.Changeset.add_error(changeset, error)
        end
      else
        changeset
      end
    end)
    # Prepended so it runs before a password reset issues the new session token. The
    # reset token itself is left for the reset action, which revokes it afterwards.
    |> Ash.Changeset.after_action(
      fn changeset, user ->
        if Ash.Changeset.changing_attribute?(changeset, :hashed_password) do
          with :ok <- RevokeAuthentication.revoke(user, context, reset_token_jti(changeset)),
               :ok <- revoke_sign_in_codes(user, context),
               do: {:ok, user}
        else
          {:ok, user}
        end
      end,
      prepend?: true
    )
  end

  # Only `:claim_unconfirmed` removes the password. It runs before the strategy checks the
  # code that proved the mailbox, so revoking the codes would refuse that one.
  defp revoke_sign_in_codes(%{hashed_password: nil}, _context), do: :ok

  # The stored address, not the record's: a page opened before the address changed still
  # holds the previous one.
  defp revoke_sign_in_codes(user, context) do
    with {:ok, %User{email: email}} <- User.get(user.id, actor: %User{id: user.id, member: nil}),
         do: RevokeAuthentication.revoke_sign_in_codes([email], context)
  end

  defp reset_token_jti(changeset) do
    with token when is_binary(token) <- Ash.Changeset.get_argument(changeset, :reset_token),
         {:ok, %{"jti" => jti}} <- AshAuthentication.Jwt.peek(token) do
      jti
    else
      _ -> nil
    end
  end

  # Global changes reach atomic updates such as recording a sign-in, which must stay
  # atomic. One that sets a password, which the strategy can hash atomically, runs
  # non-atomically instead: ending the connections needs the hooks above.
  @doc false
  @impl true
  @spec atomic(Ash.Changeset.t(), keyword(), Context.t()) ::
          {:ok, Ash.Changeset.t()} | {:not_atomic, String.t()}
  def atomic(changeset, _opts, _context) do
    if Ash.Changeset.changing_attribute?(changeset, :hashed_password) do
      {:not_atomic, "A new password ends the OAuth connections in hooks."}
    else
      {:ok, changeset}
    end
  end
end
