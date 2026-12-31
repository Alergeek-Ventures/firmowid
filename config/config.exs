# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

import Config

alias FirmowidWeb.Core.Endpoint

# Existing data uses UUIDv4 PKs generated before the uuid_v7 switch.
# Allow Ash to load both v4 and v7 UUIDs from the DB.
config :ash, Ash.Type.UUIDv7, match_v4_uuids?: true

config :ash,
  default_string_length_count: :codepoints,
  default_belongs_to_type: :uuid_v7,
  # TEMPORARY: Repo.put_org_id stores org context in the process dictionary.
  # Ash spawns async tasks for relationship loading which don't inherit it,
  # causing org_id loss. This disables async globally — a meaningful performance
  # trade-off (no parallel relationship loading).
  #
  # TODO: remove once Repo.put_org_id is eliminated and all multitenancy is
  # handled via Ash's attribute-based strategy (which passes tenant explicitly).
  disable_async?: true,
  include_embedded_source_by_default?: false,
  show_keysets_for_all_actions?: false,
  allow_forbidden_field_for_relationships_by_default?: true,
  default_page_type: :keyset,
  known_types: [AshMoney.Types.Money],
  policies: [no_filter_static_forbidden_reads?: false],
  keep_read_action_loads_when_loading?: false,
  default_actions_require_atomic?: true,
  read_action_after_action_hooks_in_order?: true,
  bulk_actions_default_to_errors?: true,
  transaction_rollback_on_error?: true,
  redact_sensitive_values_in_errors?: true,
  infer_generic_action_reactors?: false

config :ash_authentication,
  oauth2_interstitial_renderer: {FirmowidWeb.Auth.Plugs.ProviderPost, :render_repost}

config :ash_oban, pro?: false

config :elixir, :time_zone_database, Tz.TimeZoneDatabase

config :esbuild,
  version: "0.28.2",
  path: Path.expand("../assets/node_modules/.bin/esbuild", __DIR__),
  mcp: [
    args: ~w(js/mcp/bridge.js --bundle --target=es2022 --format=iife --outfile=../priv/static/assets/mcp.js),
    cd: Path.expand("../assets", __DIR__)
  ],
  mcp_dev_host: [
    args: ~w(js/mcp/dev_host.js --bundle --target=es2022 --format=iife --outfile=../priv/static/assets/mcp_dev_host.js),
    cd: Path.expand("../assets", __DIR__)
  ],
  # Copies the PDF.js legacy build and its image decoders, which the PDF viewer loads on demand.
  pdfjs: [
    args:
      ~w(node_modules/pdfjs-dist/legacy/build/pdf.min.mjs node_modules/pdfjs-dist/legacy/build/pdf.worker.min.mjs node_modules/pdfjs-dist/wasm/jbig2.wasm node_modules/pdfjs-dist/wasm/openjpeg.wasm --loader:.mjs=copy --loader:.wasm=copy --entry-names=[name] --outdir=../priv/static/assets/pdfjs),
    cd: Path.expand("../assets", __DIR__)
  ],
  firmowid: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Mix.Project.build_path()}
  ],
  # The storybook's hooks (development only, built by its dev watcher).
  storybook: [
    args:
      ~w(js/storybook.js --bundle --target=es2022 --outdir=../priv/static/assets --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Mix.Project.build_path()}
  ],
  # Public pages (home, pricing, guides, legal pages): LiveView and only the hooks they render.
  landing: [
    args:
      ~w(js/landing.js --bundle --target=es2022 --outdir=../priv/static/assets --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Mix.Project.build_path()}
  ],
  # Telemetry for the static home page and KSeF pricing page, which have no LiveView.
  landing_preview: [
    args: ~w(js/landing_preview.js --bundle --target=es2022 --outdir=../priv/static/assets --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Mix.Project.build_path()}
  ]

config :ex_cldr,
  default_backend: Firmowid.Cldr,
  default_locale: "pl"

config :ex_money,
  auto_start_exchange_rate_service: true,
  exchange_rates_retrieve_every: :never,
  exchange_rates_cache_module: Firmowid.Currencies.DatabaseCache

config :firmowid, ChromicPDF,
  discard_stderr: false,
  no_sandbox: true

config :firmowid, Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  # The code for pages still connected when Bandit stops, such as one whose only LiveView is busy
  # with an event. The pages that Phoenix closes just before get 1012 and reconnect. Bandit's
  # default, 1000, makes LiveView reload the page, which loses what the visitor typed.
  http: [websocket_options: [shutdown_close: 1012]],
  render_errors: [
    formats: [
      html: FirmowidWeb.Infrastructure.Components.ErrorHtml,
      json: FirmowidWeb.Infrastructure.Components.ErrorJson
    ],
    layout: {FirmowidWeb.Infrastructure.Layouts, :root}
  ],
  pubsub_server: Firmowid.PubSub,
  live_view: [signing_salt: "s6RVH6WQ"]

config :firmowid, Firmowid.Currencies.Converter, rates_provider: :mock

# The model of every AI feature and the fallbacks OpenRouter tries when it fails. Requests
# reach only the providers in `only`; each one is a sub-processor in the Data Processing
# Terms, so adding a provider there comes with a change to those terms.
config :firmowid, Firmowid.LLM,
  routing: %{only: ["anthropic", "openai"], data_collection: "deny"},
  features: [
    # The assistant of the plans with `:advanced_assistant`.
    assistant: [
      model: "anthropic/claude-opus-5.5",
      fallbacks: ["anthropic/claude-sonnet-5.5", "openai/gpt-6.3-astra"]
    ],
    # The other plans' assistant in the organization's welcome period.
    welcome_assistant: [
      model: "anthropic/claude-sonnet-5.5",
      fallbacks: ["openai/gpt-6-luna"]
    ],
    # The other plans' assistant after the welcome period.
    basic_assistant: [
      model: "openai/gpt-6-luna",
      fallbacks: ["anthropic/claude-haiku-5.5"]
    ],
    cost_description: [model: "openai/gpt-6-luna"],
    counterparty_cleanup: [model: "openai/gpt-6-luna"],
    counterparty_website: [model: "openai/gpt-6-luna"],
    item_suggestions: [model: "openai/gpt-6-luna"],
    seller_name: [model: "openai/gpt-6-luna"]
  ]

# local mailer uses /mailbox route
config :firmowid, Firmowid.Mailer, adapter: Swoosh.Adapters.Local

config :firmowid, Firmowid.Repo,
  stacktrace: true,
  show_sensitive_data_on_connection_error: true,
  migration_primary_key: [name: :id, type: :binary_id],
  migration_timestamps: [type: :utc_datetime],
  # Up to version 18, Postgres by default compiles a query's expressions (JIT) when its estimated cost
  # is high. An invoice's values after corrections are many cheap subqueries, and their cost adds up
  # over a company's invoices: with 18,000 made-up ones, compiling took 5 s for a query that runs in 0.1 s.
  parameters: [jit: "off"],
  types: Firmowid.PostgrexTypes

config :firmowid, FirmowidMcp, endpoint: Endpoint

# The policy is only reported while `false`; `true` makes browsers enforce it.
config :firmowid, FirmowidWeb.Infrastructure.Plugs.ContentSecurityPolicy, enforce?: false

config :firmowid, Oban,
  repo: Firmowid.Repo,
  prefix: "oban",
  engine: Oban.Engines.Basic,
  shutdown_grace_period: to_timeout(second: 25),
  queues: [
    assistant: 2,
    assistant_notes: 1,
    bank_data: 1,
    requisition_checks: 1,
    invoicing: 1,
    vat_id_checks: 1,
    counterparty_websites: 1,
    item_suggestions: 1,
    document_blobs: 5,
    pictures: 2,
    sales_invoice_emails: 2,
    ksef_submissions: 2,
    ksef_sessions: 5,
    ksef_fetch: 2,
    leave_request_emails: 2,
    analysis_classification: 1,
    cost_invoices: 2,
    notification_emails: 2,
    default: 1
  ],
  plugins: [
    {Oban.Plugins.Lifeline, rescue_after: to_timeout(minute: 30)},
    {Oban.Pruner, max_age: {30, :days}},
    {Oban.Plugins.Cron,
     timezone: "Europe/Warsaw",
     crontab: [
       {"0 6 1 * *", Firmowid.Billing.Workers.MonthlySnapshotDispatcher, args: %{}},
       {"15 * * * *", Firmowid.Invoicing.Workers.MatchingWorker, args: %{name: "matching"}},
       {"20 * * * *", Firmowid.Core.Workers.ExpungeExpiredAuthRecordsWorker, args: %{}},
       {"35 * * * *", Firmowid.Core.Workers.SignUpFollowUpWorker, args: %{}},
       {"45 * * * *", Firmowid.Analysis.Workers.CategoryDispatcher, args: %{}},
       {"0 */2 * * *", Firmowid.Ksef.Workers.FetchDispatcher, args: %{}},
       # After the night, when member states take their VIES registers down for backups, and
       # before the working day, which shares the queue and the white list's daily limit.
       # Registers also fail for minutes at other times, so the later runs ask again only
       # about the numbers that got no answer; the others are not due any more.
       {"30 7-9 * * *", Firmowid.Invoicing.Workers.VatIdCheckWorker, args: %{}},
       {"0 4 * * *", Firmowid.Invoicing.Workers.CounterpartyWebsiteWorker, args: %{}},
       {"30 3 * * *", Firmowid.Invoicing.Workers.ItemSuggestionsWorker, args: %{}},
       {"0 9 * * *", Firmowid.Billing.Workers.PlanLimitsWorker, args: %{}},
       {"0 10 * * 1-5", Firmowid.Guidance.Workers.Dispatcher, args: %{}},
       {"0 3 * * *", Firmowid.Invoicing.Workers.ExpungeAbandonedWizardStatesWorker, args: %{}},
       {"30 0 * * *", Firmowid.Invoicing.Workers.RecurringInvoicesWorker, args: %{}},
       {"10 3 * * *", Firmowid.Core.Workers.ExpungeExpiredOnboardingDraftsWorker, args: %{}},
       # 23:30 UTC in winter and 22:30 in summer: GoCardless counts its limit by UTC months.
       {"30 0 * * *", Firmowid.Finances.Workers.ReconcileRequisitionsWorker, args: %{}},
       {"0 5 * * 0", Firmowid.Blobs.Workers.CheckStoredFilesWorker, args: %{}}
     ]}
  ]

# Packmatic URL source - increase connect timeout for batch downloads
config :firmowid, Packmatic.Source.URL, timeout: 30_000

# PostHog geolocation of browser and server events, and consent-gated session recordings,
# as the privacy policy of FIR-443 describes them. Turn it off only together with a policy
# that no longer promises them.
config :firmowid, :analytics_location_and_recordings, true
config :firmowid, :environment, config_env()
config :firmowid, :gotenberg, base_url: "http://localhost:3000"

# The MCP server for people without an account (FirmowidMcp.Guest). Turning it on in production
# publishes it, which is the owner's decision.
config :firmowid, :guest_tools_enabled, config_env() != :prod
# The public integrations page and the Data Processing Terms, published with the legal
# texts of FIR-443, which link to both.
config :firmowid, :integrations_page_published, true

config :firmowid, :legal_entity, %{
  name: "Alergeek Ventures sp. z o.o.",
  official_name: "Alergeek Ventures spółka z ograniczoną odpowiedzialnością",
  address: "ul. Władysława Syrokomli 24/10, 30-102 Kraków",
  # The same address split into fields for the PostalAddress in the site's structured data.
  street_address: "ul. Władysława Syrokomli 24/10",
  postal_code: "30-102",
  locality: "Kraków",
  krs: "0000874932",
  nip: "6793209719",
  regon: "387738728",
  registry_court: "Sąd Rejonowy dla Krakowa-Śródmieścia w Krakowie, XI Wydział Gospodarczy KRS",
  share_capital: "10 100,00 zł",
  email: "kontakt@firmowid.pl"
}

config :firmowid,
  ecto_repos: [Firmowid.Repo],
  generators: [timestamp_type: :utc_datetime],
  ash_domains: [
    Firmowid.Assistant,
    Firmowid.Analysis,
    Firmowid.Blobs,
    Firmowid.Billing,
    Firmowid.Core,
    Firmowid.Currencies,
    Firmowid.Delegations,
    Firmowid.Finances,
    Firmowid.Guidance,
    Firmowid.Invoicing,
    Firmowid.Payroll,
    Firmowid.Taxes,
    Firmowid.Timetracker,
    Firmowid.Events,
    Firmowid.Ksef,
    FirmowidMcp
  ]

config :localize,
  otp_app: :firmowid,
  default_locale: :pl,
  supported_locales: [:en, :pl],
  allow_runtime_locale_download: false

config :logger, :console,
  format: "$time $metadata[$level] $message\n",
  metadata: [
    :request_id,
    :module,
    :user_id,
    :organization_id,
    :subject_type,
    :oban_job_id,
    :oban_worker,
    :oban_queue,
    :oban_state,
    :oban_attempt,
    :oban_max_attempts,
    :duration_ms,
    :total_in_package,
    :created,
    :skipped_known,
    :skipped_unsupported,
    :skipped_duplicate,
    :failed,
    :is_truncated,
    :bank_account_id,
    :blob_id,
    :account_id,
    :requisition_id,
    :requisition_status,
    :institution_id,
    :leave_request_id,
    :digest_id,
    :invoice_id,
    :error_kind,
    :details_kind,
    :summary,
    :details,
    :service,
    :operation,
    :stage,
    :status,
    :content_type,
    :bytes,
    :kind,
    :key_count,
    :health_check,
    :csp_directive,
    :csp_blocked,
    :csp_document,
    :csp_source,
    :csp_line,
    :passphrase_entered,
    :certificate_file_bytes,
    :key_file_bytes,
    :key_format,
    :key_encryption,
    :key_kdf_iterations,
    :key_kdf_prf,
    :sentry_live_view_captured
  ]

config :mime, :extensions, %{"json" => "application/json"}

config :mime, :types, %{
  "application/vnd.api+json" => ["json"],
  "application/pkix-cert" => ["crt"],
  "application/pkcs8" => ["key"]
}

config :phoenix, :filter_parameters, [
  "password",
  "secret",
  "token",
  "code",
  "kod",
  "otp",
  "onboarding_link",
  "client_assertion",
  "mcp_session"
]

config :phoenix, :json_library, Jason

config :posthog,
  enable: false,
  enable_error_tracking: false,
  # PostHog's GeoIP transformation would otherwise attribute any event without a visitor IP to
  # the server's location. before_send sees every server event, including SDK-generated
  # `$feature_flag_called`, whose allowlist drops global properties; it removes `$ip` and stamps
  # `$geoip_disable` whenever geolocation is off.
  before_send: &Firmowid.Analytics.geoip/1

config :sentry,
  before_send: {Firmowid.Sentry, :before_send},
  before_send_log: {Firmowid.Sentry, :before_send_log}

config :spark,
  formatter: [
    remove_parens?: true,
    "Ash.Resource": [
      section_order: [
        :resource,
        :code_interface,
        :actions,
        :policies,
        :pub_sub,
        :preparations,
        :changes,
        :validations,
        :multitenancy,
        :attributes,
        :relationships,
        :calculations,
        :aggregates,
        :identities
      ]
    ],
    "Ash.Domain": [section_order: [:resources, :policies, :authorization, :domain, :execution]]
  ]

config :tailwind,
  version: "4.3.5",
  version_check: false,
  path: Path.expand("../assets/node_modules/.bin/tailwindcss", __DIR__),
  firmowid: [
    args: ~w(
      --input=css/app.css
      --output=../priv/static/assets/app.css
    ),
    cd: Path.expand("../assets", __DIR__)
  ],
  # The storybook's stylesheet (development only, built by its dev watcher).
  storybook: [
    args: ~w(
      --input=css/storybook.css
      --output=../priv/static/assets/storybook.css
    ),
    cd: Path.expand("../assets", __DIR__)
  ],
  landing: [
    args: ~w(
      --input=css/landing.css
      --output=../priv/static/assets/landing.css
    ),
    cd: Path.expand("../assets", __DIR__)
  ]

import_config "#{config_env()}.exs"
