defmodule Firmowid.Core.Changes.ExpungeExpiredRefreshTokens do
  @moduledoc """
  Keeps the refresh-token expunger to the rows the OAuth server no longer accepts,
  with the grace periods its resource configures, and to those the statement locks
  at once (see `Firmowid.Core.Expunge`), so it never waits for a row a connection
  ending holds.
  """

  use Ash.Resource.Change

  import Ash.Expr

  alias Ash.Resource.Change.Context
  alias AshAuthentication.Oauth2Server.RefreshTokenResource.Info
  alias Firmowid.Core.Expunge

  require Expunge

  @doc false
  @impl true
  @spec change(Ash.Changeset.t(), keyword(), Context.t()) :: Ash.Changeset.t()
  def change(changeset, _opts, _context) do
    revoked_grace = Info.oauth2_server_revoked_grace!(changeset.resource)
    rotated_grace = Info.oauth2_server_rotated_grace!(changeset.resource)

    changeset
    |> Ash.Changeset.filter(
      expr(
        expires_at < now() or
          (not is_nil(revoked_at) and revoked_at < ago(^revoked_grace, :second)) or
          (not is_nil(rotated_at) and rotated_at < ago(^rotated_grace, :second))
      )
    )
    |> Ash.Changeset.filter(Expunge.only_unlocked("oauth_refresh_tokens"))
  end

  @doc false
  @impl true
  @spec atomic(Ash.Changeset.t(), keyword(), Context.t()) ::
          {:ok, Ash.Changeset.t()}
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}
end
