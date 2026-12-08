defmodule Firmowid.Repo.Migrations.RemoveDeadOauthConsentsWithoutCompany do
  @moduledoc """
  A one-off data correction (FIR-459): deletes the AI app consents
  (`oauth_consents`) recorded before the company was chosen on the consent screen
  (`organization_id` NULL) whose app can no longer act for their person. A data-only
  migration: Ash codegen generates schema changes only.

  A consent is kept while its person and app (`user_id`, `client_id`, in any company)
  have a grant the OAuth server would still accept:

    * a refresh token that is not revoked, not rotated onto a successor and not
      expired (the exchange's filter in `AshAuthentication.Oauth2Server.Token`);
    * an authorization code that is not consumed and not expired;
    * a registered access token (`tokens`, purpose `oauth_access`) of the person
      that has not expired and names the consent's app: its `client_id` claim is the
      identifier the exchange presented, the app's metadata document URL
      (`cimd_url`) or its row id. A token whose app is unknown keeps all the
      person's consents: one issued before the registration carried the claim, or
      one whose claim names no app row.

  Nothing else needs to go with the consent: the OAuth server does not read it when
  it exchanges a grant, and the next authorization asks for consent again. The dead
  grants stay until the OAuth server's expunger removes them.

  Running it again deletes nothing more. The deleted consents cannot be restored, so
  `down` does nothing.
  """

  use Ecto.Migration

  require Logger

  def up do
    execute(fn ->
      %{num_rows: deleted} =
        repo().query!("""
        DELETE FROM oauth_consents AS consent
        WHERE consent.organization_id IS NULL
          AND NOT EXISTS (
            SELECT 1 FROM oauth_refresh_tokens AS refresh_token
            WHERE refresh_token.user_id = consent.user_id
              AND refresh_token.client_id = consent.client_id
              AND refresh_token.revoked_at IS NULL
              AND refresh_token.rotated_to_id IS NULL
              AND refresh_token.expires_at > (now() AT TIME ZONE 'utc')
          )
          AND NOT EXISTS (
            SELECT 1 FROM oauth_authorization_codes AS code
            WHERE code.user_id = consent.user_id
              AND code.client_id = consent.client_id
              AND code.consumed_at IS NULL
              AND code.expires_at > (now() AT TIME ZONE 'utc')
          )
          AND NOT EXISTS (
            SELECT 1 FROM tokens AS access_token
            WHERE access_token.purpose = 'oauth_access'
              AND access_token.subject = 'user?id=' || consent.user_id
              AND access_token.expires_at > (now() AT TIME ZONE 'utc')
              AND (
                access_token.extra_data->>'client_id' IS NULL
                OR EXISTS (
                  SELECT 1 FROM oauth_clients AS client
                  WHERE client.id = consent.client_id
                    AND (client.cimd_url = access_token.extra_data->>'client_id'
                         OR client.id::text = access_token.extra_data->>'client_id')
                )
                OR NOT EXISTS (
                  SELECT 1 FROM oauth_clients AS client
                  WHERE client.cimd_url = access_token.extra_data->>'client_id'
                     OR client.id::text = access_token.extra_data->>'client_id'
                )
              )
          )
        """)

      Logger.info("Deleted #{deleted} OAuth consents without a company and without a live grant")
    end)
  end

  def down, do: :ok
end
