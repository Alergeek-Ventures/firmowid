import Config

# Only in tests, remove the complexity from the password hashing algorithm
config :argon2_elixir, t_cost: 1, m_cost: 8

config :ash, policies: [show_policy_breakdowns?: true]

# In test we don't send emails
config :firmowid, Firmowid.Mailer, adapter: Swoosh.Adapters.Test

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
#
# CI uses DATABASE_URL, local dev can use individual params or set DATABASE_URL
config :firmowid, Firmowid.Repo,
  username: System.get_env("POSTGRES_USER", "postgres"),
  password: System.get_env("POSTGRES_PASSWORD", "postgres"),
  hostname: System.get_env("POSTGRES_HOST", "localhost"),
  database: "firmowid_test#{System.get_env("MIX_TEST_PARTITION")}",
  port: String.to_integer(System.get_env("DB_PORT", "5433")),
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: 15,
  queue_target: 5_000,
  queue_interval: 10_000,
  ownership_timeout: 300_000

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :firmowid, FirmowidWeb.Core.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  server: false

config :firmowid, Oban, testing: :inline
config :firmowid, :assistant_notes_request_options, req_http_options: [plug: {Req.Test, :assistant_notes}]

# Keep production retry counts, but do not sleep between mocked responses.
config :firmowid, :bank_data_api_client,
  bank_data_institutions: [
    plug: {Req.Test, :bank_data_institutions},
    retry_delay: 0
  ],
  bank_data_institution: [
    plug: {Req.Test, :bank_data_institution},
    retry_delay: 0
  ],
  bank_data_requisition: [
    plug: {Req.Test, :bank_data_requisition},
    retry_delay: 0
  ],
  bank_data_account: [
    plug: {Req.Test, :bank_data_account},
    retry_delay: 0
  ],
  bank_data_transactions: [
    plug: {Req.Test, :bank_data_transactions},
    retry_delay: 0
  ]

# The seller id of the dev seeds (priv/repo/seeds/bytecraft.exs); a test issuing an advance
# invoice creates its seller organization with it. BILLING_SELLER_ORGANIZATION_ID overrides it.
config :firmowid, :billing, seller_organization_id: "00000000-0000-0000-0000-000000000001"
config :firmowid, :ceidg_api_request_options, plug: Firmowid.Test.Support.CeidgApiStub
config :firmowid, :ceidg_api_token, "test-ceidg-api-token"
config :firmowid, :cost_invoice_file_request_options, plug: {Req.Test, :cost_invoice_file}

# Gotenberg is not running during tests, so it is excluded from /health.
config :firmowid, :health_checks, [:database, :oban]
config :firmowid, :krs_api_request_options, plug: {Req.Test, :krs_api}

# Tests never reach the real KSeF API; a test that submits stubs `:ksef_api`.
config :firmowid, :ksef, request_options: [plug: {Req.Test, :ksef_api}]
config :firmowid, :ksef_announcements_request_options, plug: {Req.Test, :ksef_announcements}
config :firmowid, :nbp_api_request_options, plug: Firmowid.Test.Support.NbpApiStub
config :firmowid, :nip_api_request_options, plug: {Req.Test, :nip_api}
config :firmowid, :openai_api_key, "test-openai-api-key"
config :firmowid, :openai_enrichment_module, Firmowid.Test.Support.FixedDescriptionEnrichment
# OpenaiEx clients fall back to api.openai.com. A closed local port fails at once,
# so tests never wait for the real API; tests needing a response start a stub.
config :firmowid, :openai_ex, base_url: "http://127.0.0.1:9/v1"

# Tests answer for the same NIP in different ways.
config :firmowid, :register_cache, false

config :firmowid, :register_rate_limits, %{
  ceidg: %{every_ms: 0, max_wait_ms: 0},
  gus: %{every_ms: 0, max_wait_ms: 0},
  mf_search: %{per_day: 1_000_000},
  mf_status: %{per_day: 1_000_000},
  mf_guest: %{per_day: 1_000_000}
}

config :firmowid, :s3,
  scheme: System.get_env("S3_SCHEME", "http://"),
  host: System.get_env("S3_HOST", "localhost"),
  port: String.to_integer(System.get_env("S3_PORT", "4566")),
  region: System.get_env("AWS_REGION", "us-east-1"),
  access_key_id: System.get_env("AWS_ACCESS_KEY_ID", "test"),
  secret_access_key: System.get_env("AWS_SECRET_ACCESS_KEY", "test")

config :firmowid,
       :seller_display_name_enrichment_module,
       Firmowid.Test.Support.BlankSellerDisplayNameEnrichment

config :firmowid, :start_gocardless_token_manager, false

# The webhook tests sign their events with this secret. The billing tests that reach Stripe are
# tagged `:external` and use the sandbox key (STRIPE_SECRET_KEY, see config/runtime.exs).
config :firmowid, :stripe, webhook_secret: "test-webhook-secret"
config :firmowid, :vat_status_api_request_options, plug: Firmowid.Test.Support.VatStatusApiStub
config :firmowid, :vies_api_request_options, plug: Firmowid.Test.Support.ViesApiStub

# Keep expected warning noise out of CI test logs.
config :logger, level: :error

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# PostHog keeps captured events in memory for assertions. runtime.exs still disables the
# application's supervisor in test, so a test that needs capture starts its own.
config :posthog, test_mode: true

# The AI features would otherwise reach OpenRouter with the real key from the
# environment. A closed local port fails at once, so tests never call it; tests
# needing an answer start a stub.
config :req_llm, :openrouter, base_url: "http://127.0.0.1:9/v1"

config :req_llm,
  openai_api_key: "test-openai-api-key",
  openrouter_api_key: "test-openrouter-api-key"

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false
