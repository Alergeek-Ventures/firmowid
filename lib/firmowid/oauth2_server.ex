defmodule Firmowid.Oauth2Server do
  @moduledoc """
  OAuth 2.1 authorization-server configuration.

  Blocked accounts (in an organization without a billing plan; see the User
  `:access_block` calculation) are rejected by the User authentication
  preparation, which also covers bearer-token user loading. Accounts without an
  organization are rejected by OAuth grant actions and by the MCP authentication
  plug. Grants are bound to the organization chosen on the consent screen (the
  Ash tenant, see `FirmowidWeb.Auth.Utilities.ConsentOrganization` and
  `FirmowidMcp.Utilities.TokenOrganization`). The consent is the connection whose
  lifecycle `Firmowid.Core.OauthConsent` describes; its locks come second in the
  order `Firmowid.Core` sets.

  HTTP exchanges register native access JWTs in Core.Token. Ending a connection
  revokes those records; MCP and widget interactions require an active entry.

  See `AshAuthentication.Oauth2Server` for all options.
  """

  use AshAuthentication.Oauth2Server,
    otp_app: :firmowid,
    user_resource: Firmowid.Core.User,
    issuer_url: {Firmowid.Core.Secrets, []},
    resource_url: {Firmowid.Core.Secrets, []},
    signing_secret: {Firmowid.Core.Secrets, []},
    client_resource: Firmowid.Core.OauthClient,
    authorization_code_resource: Firmowid.Core.OauthAuthorizationCode,
    refresh_token_resource: Firmowid.Core.OauthRefreshToken,
    consent_resource: Firmowid.Core.OauthConsent,
    scopes: ["mcp", "api"],
    # MCP clients register either dynamically (RFC 7591) or with a Client ID
    # Metadata Document: an HTTPS URL pointing at their metadata.
    dcr_enabled?: true,
    cimd_enabled?: true,
    cimd_fetcher: Firmowid.Oauth2.CimdMetadataFetcher,
    sign_in_path: "/zaloguj"
end
