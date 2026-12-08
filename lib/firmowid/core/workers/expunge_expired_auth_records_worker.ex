defmodule Firmowid.Core.Workers.ExpungeExpiredAuthRecordsWorker do
  @moduledoc """
  Removes expired authentication records: OAuth authorization codes, refresh
  tokens, unused Client ID Metadata Document clients and expired session and
  access tokens.

  It runs from `Oban.Plugins.Cron` because the expungers shipped with
  `ash_authentication` and `ash_authentication_oauth2_server` are plain
  `:timer.send_interval` timers that first fire one interval after the
  application starts. Deploys more frequent than that interval would restart
  them before they ever ran. Both timers stay in the supervision tree, so a
  sweep may also run from them; deleting already deleted rows is harmless.
  """

  use Oban.Worker, queue: :default, max_attempts: 3

  alias AshAuthentication.Oauth2Server.AuthorizationCodeResource
  alias AshAuthentication.Oauth2Server.ClientResource
  alias AshAuthentication.Oauth2Server.RefreshTokenResource
  alias AshAuthentication.TokenResource
  alias Firmowid.Core.OauthAuthorizationCode
  alias Firmowid.Core.OauthClient
  alias Firmowid.Core.OauthRefreshToken
  alias Firmowid.Core.Token

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{}) do
    # Each table is swept even when another one fails; the first error makes Oban retry.
    Enum.find(
      [
        AuthorizationCodeResource.expunge_expired(OauthAuthorizationCode),
        RefreshTokenResource.expunge_expired(OauthRefreshToken),
        ClientResource.expunge_expired(OauthClient),
        TokenResource.expunge_expired(Token)
      ],
      :ok,
      &match?({:error, _}, &1)
    )
  end
end
