import Config

alias FirmowidWeb.Core.Endpoint

if config_env() in [:dev, :test] do
  Firmowid.Config.LocalEnv.load!()
end

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/firmowid start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :firmowid, Endpoint, server: true
end

# CEIDG register of sole proprietorships; tests use a stub (config/test.exs).
if config_env() != :test do
  config :firmowid, :ceidg_api_token, System.get_env("CEIDG_API_TOKEN")

  # GUS BIR register of all businesses; development and production share one key.
  config :gusex, api_key: System.get_env("GUS_BIR_API_KEY"), environment: :production
end

# Public URL of this instance: the domain in staging and production, the worktree's
# URL in development (written to .env.worktree by `mix dev.up`). Tests keep the URL
# from config/config.exs.
if config_env() != :test do
  %URI{scheme: scheme, host: host, port: port} =
    URI.parse(System.get_env("PHX_URL") || raise("PHX_URL environment variable is not set"))

  config :firmowid, Endpoint, url: [scheme: scheme, host: host, port: port]
end

# import_config/1 is not enabled for this configuration file.
# Some configuration files do not allow importing other files as they are often copied to external systems

# The secret key base signs and encrypts cookies, while the vault key encrypts
# application data. Local dev/test loads both from Infisical before this file runs.
secret_key_base = System.fetch_env!("SECRET_KEY_BASE")

# The messages never quote a value: it may be a mistyped key.
decode_vault_key = fn variable, value ->
  case Base.decode64(value) do
    {:ok, <<key::binary-size(32)>>} -> key
    _other -> raise "#{variable} must hold 32 bytes in Base64"
  end
end

vault_key = decode_vault_key.("CLOAK_VAULT_KEY", System.fetch_env!("CLOAK_VAULT_KEY"))

# Further keys that only decrypt, separated by commas, while the key above is being replaced
# (see `Firmowid.Vault`).
vault_decrypt_only_keys =
  "CLOAK_VAULT_DECRYPT_ONLY_KEYS"
  |> System.get_env("")
  |> String.split([",", " "], trim: true)
  |> Enum.map(&decode_vault_key.("CLOAK_VAULT_DECRYPT_ONLY_KEYS", &1))

# Catches the roles swapped in one variable only: the same key in both. The container then does not
# start and the previous release keeps running. A previous key missing from the list is not detected
# here: its values show as unreadable in `Firmowid.Vault.Reencryption.count/0`.
if vault_key in vault_decrypt_only_keys do
  raise "CLOAK_VAULT_DECRYPT_ONLY_KEYS contains CLOAK_VAULT_KEY; it must list the other keys"
end

ksef_env =
  System.get_env("KSEF_ENV") ||
    raise "KSEF_ENV environment variable is required (allowed: test | prod)"

if ksef_env not in ["test", "prod"] do
  raise "KSEF_ENV must be one of: test, prod"
end

default_ksef_base_url =
  if ksef_env == "prod",
    do: "https://api.ksef.mf.gov.pl/v2/",
    else: "https://api-test.ksef.mf.gov.pl/v2/"

default_ksef_qr_code_base_url =
  if ksef_env == "prod", do: "https://qr.ksef.mf.gov.pl", else: "https://qr-test.ksef.mf.gov.pl"

config :firmowid, Endpoint, secret_key_base: secret_key_base
config :firmowid, Firmowid.Vault, key: vault_key, decrypt_only_keys: vault_decrypt_only_keys

config :firmowid, :ksef,
  base_url: default_ksef_base_url,
  qr_code_base_url: default_ksef_qr_code_base_url

# Stripe card payments. Production must have its keys; development and tests boot without them
# (only a call to Stripe or an event fails then).
case {config_env(), System.get_env("STRIPE_SECRET_KEY"), System.get_env("STRIPE_WEBHOOK_SECRET")} do
  {:prod, nil, _webhook_secret} ->
    raise "STRIPE_SECRET_KEY environment variable is not set"

  {:prod, _secret_key, nil} ->
    raise "STRIPE_WEBHOOK_SECRET environment variable is not set"

  {_env, secret_key, webhook_secret} ->
    if secret_key, do: config(:stripity_stripe, api_key: secret_key)
    if webhook_secret, do: config(:firmowid, :stripe, webhook_secret: webhook_secret)
end

# The Firmowid app in Stripe: a company installs it to connect its Stripe account with one click
# (see `Firmowid.Invoicing.StripeApp`). Stripe exchanges the app's OAuth tokens only for the
# developer account's full secret key, so it is kept apart from the restricted billing key above
# and used for nothing else. Without it the Stripe page offers only the restricted key.
if stripe_app_secret_key = System.get_env("STRIPE_APP_SECRET_KEY") do
  config :firmowid, :stripe_app,
    secret_key: stripe_app_secret_key,
    install_url: System.fetch_env!("STRIPE_APP_INSTALL_URL"),
    # The signing secret of the Connect webhook endpoint that hears companies uninstall the app.
    webhook_secret: System.get_env("STRIPE_APP_WEBHOOK_SECRET")
end

# The organization that sells Firmowid: it issues the advance invoices of Stripe payments.
# Development and tests default to the seeded organization (config/dev.exs, config/test.exs).
case {config_env(), System.get_env("BILLING_SELLER_ORGANIZATION_ID")} do
  {:prod, nil} -> raise "BILLING_SELLER_ORGANIZATION_ID environment variable is not set"
  {_env, nil} -> :ok
  {_env, seller_id} -> config :firmowid, :billing, seller_organization_id: seller_id
end

config :firmowid,
  go_limitless_secret_id: System.get_env("GO_LIMITLESS_SECRET_ID"),
  go_limitless_secret_key: System.get_env("GO_LIMITLESS_SECRET_KEY"),
  openai_api_key: System.get_env("OPENAI_API_KEY") || Application.get_env(:firmowid, :openai_api_key),
  google_client_id: System.get_env("GOOGLE_CLIENT_ID"),
  # use DATABASE_URL if set
  google_client_secret: System.get_env("GOOGLE_CLIENT_SECRET"),
  # Each provider's button shows only when all of its values are set (see Firmowid.Core.IdentityProvider).
  identity_providers: [
    facebook: [
      client_id: System.get_env("FACEBOOK_CLIENT_ID"),
      client_secret: System.get_env("FACEBOOK_CLIENT_SECRET")
    ],
    microsoft: [
      client_id: System.get_env("MICROSOFT_CLIENT_ID"),
      client_secret: System.get_env("MICROSOFT_CLIENT_SECRET")
    ],
    apple: [
      client_id: System.get_env("APPLE_CLIENT_ID"),
      team_id: System.get_env("APPLE_TEAM_ID"),
      private_key_id: System.get_env("APPLE_PRIVATE_KEY_ID"),
      private_key: System.get_env("APPLE_PRIVATE_KEY")
    ]
  ]

config :firmowid,
  oauth2_signing_secret: System.fetch_env!("OAUTH2_SIGNING_SECRET"),
  oauth2_resource_url: System.fetch_env!("MCP_RESOURCE_URL")

if System.get_env("DATABASE_URL") do
  database_url = System.get_env("DATABASE_URL")

  # For test env, replace the database name in the URL
  # (setting a separate `database:` key doesn't override the URL)
  database_url =
    if config_env() == :test do
      test_db = "firmowid_test#{System.get_env("MIX_TEST_PARTITION")}"

      database_url
      |> URI.new!()
      |> Map.put(:path, "/#{test_db}")
      |> URI.to_string()
    else
      database_url
    end

  repo_config = [
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE", "5"))
  ]

  config :firmowid, Firmowid.Repo, repo_config
else
  :ok
end

# S3 configuration
# S3_PORT: local dev/worktree (uses localhost)
# S3_HOST/S3_SCHEME/S3_PORT: prod with custom S3-compatible endpoint
# For real AWS S3, set AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY
s3_base = [
  region: System.get_env("AWS_REGION", "us-east-1"),
  access_key_id: System.get_env("AWS_ACCESS_KEY_ID", ""),
  secret_access_key: System.get_env("AWS_SECRET_ACCESS_KEY", "")
]

s3_config =
  if System.get_env("S3_PORT") do
    s3_base ++
      [
        host: System.get_env("S3_HOST", "localhost"),
        scheme: System.get_env("S3_SCHEME", "http://"),
        port: String.to_integer(System.get_env("S3_PORT"))
      ]
  else
    s3_base
  end

release_name = System.get_env("RELEASE_NAME")

production_release_runtime =
  config_env() == :prod and is_binary(release_name) and String.trim(release_name) != ""

# Gotenberg - Chromium HTML-to-PDF service
# GOTENBERG_URL: full URL for prod (e.g., "http://gotenberg:3000")
# GOTENBERG_PORT: port only, uses localhost (for local dev/worktree)
#
# A production release without either variable cannot render PDFs, so fail at
# config evaluation rather than on the first invoice. Dev and test supply a
# base URL from their own config, so the raise is release-only.
gotenberg_base_url =
  System.get_env("GOTENBERG_URL") ||
    case System.get_env("GOTENBERG_PORT") do
      nil -> nil
      port -> "http://localhost:#{port}"
    end

# Open Exchange Rates API for currency conversion (optional)
config :ex_money,
  open_exchange_rates_app_id: System.get_env("OPEN_EXCHANGE_RATES_APP_ID")

config :firmowid, :s3, s3_config

# S3 bucket for uploads
config :firmowid,
  uploads_bucket: System.get_env("S3_BUCKET", "firmowid-uploads")

cond do
  gotenberg_base_url ->
    config :firmowid, :gotenberg, base_url: gotenberg_base_url

  production_release_runtime ->
    raise """
    Gotenberg base URL is not set. Provide the GOTENBERG_URL environment variable \
    or GOTENBERG_PORT to use http://localhost:<port> during local development.\
    """

  true ->
    :ok
end

cond do
  gotenberg_url = System.get_env("GOTENBERG_URL") ->
    config :firmowid, :gotenberg, base_url: gotenberg_url

  gotenberg_port = System.get_env("GOTENBERG_PORT") ->
    config :firmowid, :gotenberg, base_url: "http://localhost:#{gotenberg_port}"

  production_release_runtime ->
    raise """
    GOTENBERG_URL is not set. Provide the Gotenberg base URL \
    or GOTENBERG_PORT to use \
    http://localhost:<port> during local development.\
    """

  true ->
    :ok
end

# Analytics configuration
# Env vars:
#   POSTHOG_ENABLED - enable PostHog analytics, defaults to "false"
#   POSTHOG_API_KEY - PostHog project API key (required if PostHog enabled)
#   POSTHOG_API_HOST - PostHog API host for server events and feature flags, defaults to "https://eu.i.posthog.com"
#   SENTRY_DSN - shared browser and server Sentry DSN, or the exact token "disabled"
#   SENTRY_ENVIRONMENT - Sentry environment name, defaults to "production" in prod
posthog_enabled = System.get_env("POSTHOG_ENABLED", "false") == "true"

sentry_environment =
  System.get_env("SENTRY_ENVIRONMENT") ||
    if config_env() == :prod, do: "production", else: to_string(config_env())

sentry_release = System.get_env("SENTRY_RELEASE") || System.get_env("SOURCE_COMMIT")

defmodule RuntimeSentry do
  @moduledoc false

  def validate(nil, _), do: nil
  def validate("disabled", _), do: nil

  def validate(val, name) when is_binary(val) do
    case URI.parse(val) do
      %URI{scheme: scheme, host: host, userinfo: userinfo, path: path}
      when scheme in ["http", "https"] and is_binary(host) and is_binary(userinfo) and
             path not in [nil, "", "/"] ->
        val

      _ ->
        raise "Invalid Sentry DSN in #{name}: #{val}. Provide a valid DSN or the exact token 'disabled'."
    end
  end

  def validate(val, name),
    do: raise("Invalid Sentry DSN in #{name}: #{inspect(val)}. Provide a valid DSN or the exact token 'disabled'.")
end

# Pre-validate the shared browser and server DSN
sentry_raw = System.get_env("SENTRY_DSN")

if production_release_runtime and is_nil(sentry_raw) do
  raise "SENTRY_DSN is missing. Provide a valid DSN or the exact token 'disabled'."
end

sentry_dsn = RuntimeSentry.validate(sentry_raw, "SENTRY_DSN")

# If the raw env was the explicit disable token, remove it from process env
# so Sentry's own config fill-in-from-env won't pick it up.
if System.get_env("SENTRY_DSN") == "disabled" do
  System.delete_env("SENTRY_DSN")
end

if posthog_enabled do
  posthog_api_key =
    System.get_env("POSTHOG_API_KEY") ||
      raise "POSTHOG_API_KEY is required when POSTHOG_ENABLED=true"

  posthog_api_host = System.get_env("POSTHOG_API_HOST", "https://eu.i.posthog.com")

  config :firmowid, :frontend_observability,
    posthog_enabled: true,
    posthog_api_key: posthog_api_key,
    sentry_dsn: sentry_dsn,
    sentry_environment: sentry_environment,
    sentry_release: sentry_release || ""

  config :posthog,
    enable: true,
    enable_error_tracking: false,
    api_key: posthog_api_key,
    api_host: posthog_api_host
else
  config :firmowid, :frontend_observability,
    posthog_enabled: false,
    posthog_api_key: "",
    sentry_dsn: sentry_dsn,
    sentry_environment: sentry_environment,
    sentry_release: sentry_release || ""

  config :posthog,
    enable: false,
    enable_error_tracking: false
end

# Support requests from the help form become PostHog Support email tickets
# Env vars:
#   POSTHOG_SUPPORT_API_KEY - personal API key with the ticket:write scope; without it the form
#     cannot send
#   POSTHOG_PROJECT_ID - id of the PostHog project whose Support inbox receives the requests
#   POSTHOG_APP_HOST - PostHog app host, defaults to "https://eu.posthog.com"
if posthog_support_api_key = System.get_env("POSTHOG_SUPPORT_API_KEY") do
  config :firmowid, :posthog_support,
    api_key: posthog_support_api_key,
    project_id: System.fetch_env!("POSTHOG_PROJECT_ID"),
    host: System.get_env("POSTHOG_APP_HOST", "https://eu.posthog.com")
end

# Shared browser and server Sentry DSN
config :sentry,
  dsn: sentry_dsn,
  environment_name: sentry_environment,
  release: sentry_release

# Phoenix HTTP port - only override if PORT is set (worktree)
if config_env() == :dev and System.get_env("PORT") do
  port = String.to_integer(System.get_env("PORT"))

  config :firmowid, Endpoint, http: [port: port]
end

# LiveDebugger port - only override if DEBUGGER_PORT is set (worktree)
if config_env() == :dev and System.get_env("DEBUGGER_PORT") do
  config :live_debugger, port: String.to_integer(System.get_env("DEBUGGER_PORT"))
end

if config_env() == :prod do
  # SSL configuration for database connection
  # Configure via DATABASE_SSL_CA_CERT environment variable
  # Example: /etc/ssl/certs/ca-certificate.crt
  database_ssl_config =
    case System.get_env("DATABASE_SSL_CA_CERT") do
      nil ->
        # No SSL or rely on DATABASE_URL sslmode parameter
        false

      "" ->
        # Empty string means no SSL config
        false

      cert_path ->
        [
          verify: :verify_peer,
          cacertfile: cert_path,
          customize_hostname_check: [
            match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
          ]
        ]
    end

  # Production e-mail goes through Resend and requires an API key
  config :firmowid, Firmowid.Mailer,
    adapter: Swoosh.Adapters.Resend,
    api_key: System.get_env("RESEND_API_KEY")

  if database_ssl_config do
    config :firmowid, Firmowid.Repo, ssl: database_ssl_config
  end

  # LiveView sockets are accepted only from the public URL. Development keeps
  # `check_origin: false` (config/dev.exs) because worktrees are also opened on
  # http://localhost:PORT, e.g. by agents.
  config :firmowid, Endpoint,
    check_origin: [System.fetch_env!("PHX_URL")],
    http: [
      ip: {0, 0, 0, 0, 0, 0, 0, 0},
      port: String.to_integer(System.get_env("PORT", "4000"))
    ]
end
