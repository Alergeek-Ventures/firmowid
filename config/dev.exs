import Config

alias FirmowidWeb.Core.Endpoint

config :ash, policies: [show_policy_breakdowns?: true]

config :ash_authentication, debug_authentication_failures?: true

config :firmowid, Endpoint,
  http: [port: 4000],
  check_origin: false,
  code_reloader: true,
  reloadable_compilers: [:ash_signals, :phoenix_live_view, :gettext, :elixir, :app, :primitives],
  debug_errors: true,
  watchers: [
    esbuild: {Esbuild, :install_and_run, [:firmowid, ~w(--sourcemap=inline --watch)]},
    tailwind: {Tailwind, :install_and_run, [:firmowid, ~w(--watch)]},
    landing_js: {Esbuild, :install_and_run, [:landing, ~w(--sourcemap=inline --watch)]},
    landing_preview_js: {Esbuild, :install_and_run, [:landing_preview, ~w(--sourcemap=inline --watch)]},
    landing_css: {Tailwind, :install_and_run, [:landing, ~w(--watch)]},
    mcp_js: {Esbuild, :install_and_run, [:mcp, ~w(--watch)]},
    mcp_dev_host_js: {Esbuild, :install_and_run, [:mcp_dev_host, ~w(--watch)]},
    storybook_js: {Esbuild, :install_and_run, [:storybook, ~w(--sourcemap=inline --watch)]},
    storybook_css: {Tailwind, :install_and_run, [:storybook, ~w(--watch)]}
  ],
  live_reload: [
    # With E a pattern compares equal each time this file is read. Without it, touching config.exs
    # or dev.exs made Mix see a changed endpoint and recompile the whole application.
    patterns: [
      ~r"priv/static/(?!uploads/).*(js|css|png|jpeg|jpg|gif|svg)$"E,
      ~r"priv/gettext/.*(po)$"E,
      ~r"lib/(firmowid_web|firmowid_ui|firmowid_mcp)/.*(ex|heex)$"E,
      ~r"storybook/.*\.exs$"E
    ]
  ]

# Database (port 5433 matches local/compose.yml)
config :firmowid, Firmowid.Repo,
  url: "postgresql://postgres:postgres@localhost:5433/firmowid",
  pool_size: 5,
  stacktrace: true,
  show_sensitive_data_on_connection_error: true,
  log: false

# The seeded organization with a KSeF test connection (fixed id in priv/repo/seeds/bytecraft.exs)
# sells Firmowid in development; BILLING_SELLER_ORGANIZATION_ID overrides it.
config :firmowid, :billing, seller_organization_id: "00000000-0000-0000-0000-000000000001"

config :firmowid, :s3,
  host: "localhost",
  scheme: "http://",
  port: 4566,
  region: "us-east-1",
  access_key_id: "test",
  secret_access_key: "test"

config :firmowid,
  uploads_bucket: "firmowid-uploads"

# LiveDebugger default port (overridable via DEBUGGER_PORT in .env.worktree for worktrees)
config :live_debugger,
  ip: {127, 0, 0, 1},
  port: 4007

# Do not include metadata nor timestamps in development logs. Explicitly enable
# colors because `mix dev.up` pipes Phoenix output through `tee` into its log.
config :logger, :console, format: "[$level] $message\n", colors: [enabled: true]

config :phoenix, :plug_init_mode, :runtime
config :phoenix, :stacktrace_depth, 20

# Include HEEx debug annotations as HTML comments in rendered markup
# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  debug_heex_annotations: true,
  enable_expensive_runtime_checks: true

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false
