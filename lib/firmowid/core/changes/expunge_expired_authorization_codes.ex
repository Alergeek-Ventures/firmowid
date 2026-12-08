defmodule Firmowid.Core.Changes.ExpungeExpiredAuthorizationCodes do
  @moduledoc """
  Keeps the authorization-code expunger to the rows the OAuth server no longer
  accepts, with the grace period its resource configures, and to those the statement
  locks at once (see `Firmowid.Core.Expunge`), so it never waits for a row a
  connection ending holds.
  """

  use Ash.Resource.Change

  import Ash.Expr

  alias Ash.Resource.Change.Context
  alias AshAuthentication.Oauth2Server.AuthorizationCodeResource.Info
  alias Firmowid.Core.Expunge

  require Expunge

  @doc false
  @impl true
  @spec change(Ash.Changeset.t(), keyword(), Context.t()) :: Ash.Changeset.t()
  def change(changeset, _opts, _context) do
    consumed_grace = Info.oauth2_server_consumed_grace!(changeset.resource)

    changeset
    |> Ash.Changeset.filter(
      expr(
        expires_at < now() or
          (not is_nil(consumed_at) and consumed_at < ago(^consumed_grace, :second))
      )
    )
    |> Ash.Changeset.filter(Expunge.only_unlocked("oauth_authorization_codes"))
  end

  @doc false
  @impl true
  @spec atomic(Ash.Changeset.t(), keyword(), Context.t()) ::
          {:ok, Ash.Changeset.t()}
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}
end
