defmodule Firmowid.MixProject do
  use Mix.Project

  def project do
    [
      app: :firmowid,
      version: "0.1.0",
      elixir: "~> 1.19",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      compilers: [:ash_signals, :phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader],
      test_paths: ["lib"],
      # Keep the POT stable across branches: no line numbers in references and a
      # fixed order, so moving code or adding strings elsewhere does not conflict.
      gettext: [write_reference_line_numbers: false, sort_by_msgid: :case_sensitive],
      test_pattern: "*_test.exs",
      test_coverage: [tool: ExCoveralls],
      licenses: ["AGPL-3.0-or-later"],
      hex: [
        ignore_advisories: [
          # No Cloak release fixes these yet (checked 2026-11-14; recheck with every
          # dependency update). Once one does, remove both here and in osv-scanner.toml,
          # then rerun mix hex.audit.
          # The vault uses authenticated AES-GCM, never the affected AES-CTR cipher.
          "CVE-2026-95105",
          # Encrypted fields use Cloak.Ecto.Binary, not the affected PBKDF2 field.
          "CVE-2026-94206"
        ]
      ],

      # TEMP: remove this once https://github.com/jeremyjh/dialyxir/issues/561 is resolved
      dialyzer: [
        flags: [:no_opaque],
        plt_core_path: "_build/plts/core",
        # Outside the build path, which CI moves into the runner's build cache.
        plt_local_path: "_build/plts/local",
        plt_add_apps: [:mix, :ex_unit, :esc]
      ],
      usage_rules: usage_rules(),
      consolidate_protocols: Mix.env() != :dev
    ]
  end

  def cli do
    [
      preferred_envs: [
        check: :test,
        coveralls: :test,
        "coveralls.detail": :test,
        "coveralls.html": :test,
        "coveralls.json": :test,
        "coveralls.xml": :test,
        "coveralls.cobertura": :test,
        "coveralls.lcov": :test
      ]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {Firmowid.Application, []},
      extra_applications: [:logger, :runtime_tools, :os_mon, :crypto, :sentry]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:ash_authentication_oauth2_server, "~> 0.4.0"},
      {:ash_ai, "~> 1.5.4"},
      {:sourceror, "~> 1.8"},
      {:ash, "~> 3.36"},
      # Spark 2.7.11 reads the DSL attributes of modules that another compiler process may still
      # be finishing, which fails a full parallel compile with "is not a Spark DSL module".
      # Pin until a release makes that read safe; then drop the pin and the spark entry in
      # .github/dependabot.yml.
      {:spark, "2.7.10"},
      {:ash_json_api, "~> 1.7"},
      {:ash_postgres, "~> 2.15"},
      {:ash_phoenix, "~> 2.3"},
      {:ash_oban, "~> 0.10.1"},
      {:ash_authentication, "~> 5.0.0-rc.19"},
      {:assent, "~> 0.4.0"},
      {:nimble_totp, "~> 1.0"},
      {:ash_authentication_phoenix, "~> 3.0.0-rc.12"},
      {:ash_state_machine, "~> 0.3.0"},
      {:ash_events, "~> 0.7"},
      {:simple_sat, "~> 0.1"},
      {:cloak_ecto, "~> 1.3.0"},
      {:x509, "~> 0.9"},
      {:argon2_elixir, "~> 4.1"},
      {:phoenix, "~> 1.8.0"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.15.0"},
      {:postgrex, ">= 0.0.0"},
      {:uuid_v7, "~> 0.6.0"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.2.1"},
      {:phoenix_live_dashboard, "~> 0.9.0"},
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.4", runtime: Mix.env() == :dev},
      {:yaml_elixir, "~> 2.12"},
      {:tz, "~> 0.28"},
      {:swoosh, "~> 1.6"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:gettext, "~> 1.0", override: true},
      {:jason, "~> 1.2"},
      {:dns_cluster, "~> 0.3.0"},
      {:bandit, "~> 1.14"},
      {:ex_cldr, "~> 2.37"},
      {:ex_cldr_dates_times, "~> 2.5"},
      {:ex_cldr_territories, "~> 2.11"},
      {:ash_money, "~> 0.2.6"},
      {:ex_money, "~> 6.3.0"},
      {:ex_money_sql, "~> 2.2.0"},
      {:req, "~> 0.7.3", override: true},
      {:req_s3, "~> 0.2.3"},
      {:sign_core, "~> 0.1.4"},
      {:sweet_xml, "~> 0.6"},
      {:gusex, "~> 1.3"},
      {:mime, "~> 2.0"},
      {:akin, "~> 0.2.0"},
      {:live_toast, "~> 0.11.0"},
      {:packmatic, "~> 2.1.0"},
      {:image, "~> 0.37"},
      {:briefly, "~> 0.5.0"},
      {:sentry, "~> 14.0"},
      {:stripity_stripe, "~> 3.3.3"},
      {:recase, "~> 0.9.0"},
      {:oban, "~> 2.21"},
      {:ecto_psql_extras, "~> 0.6"},
      {:any_ascii, "~> 0.3.3"},
      {:multipart, "~> 0.6.0"},
      {:posthog, "~> 2.24.0"},
      {:ecto_dev_logger, "~> 0.14"},
      {:nx, "~> 0.13.1"},
      {:mdex, "~> 0.7"},
      # Fork for socket-scoped `# sobelow_skip ["Config.CSWH"]` comments, not in an upstream release yet.
      {:sobelow,
       github: "Alergeek-Ventures/sobelow",
       ref: "0e29ba41822cf6c18d1f7961458cc361cac75bc7",
       only: [:dev, :test],
       runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:excoveralls, "~> 0.18", only: :test},
      # Ash already requires it in every environment, so `only: :test` would diverge.
      {:stream_data, "~> 1.4"},
      {:openai_ex, "~> 0.10.0"},
      {:req_llm, "~> 1.31.0"},
      {:live_debugger, "~> 1.0", only: [:dev], runtime: Mix.env() == :dev},
      {:oban_web, "~> 2.11"},
      {:igniter, "~> 0.5", only: [:dev]},
      {:tidewave, "~> 0.2", only: :dev},
      {:lazy_html, ">= 0.1.0"},
      {:erlsom, "~> 1.5"},
      {:styler, "~> 1.5", only: [:dev, :test], runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:ash_credo, "~> 0.12", only: [:dev, :test], runtime: false},
      {:credo_naming, "~> 2.1", only: [:dev, :test], runtime: false},
      {:ex_slop, "~> 0.4.0", only: [:dev, :test], runtime: false},
      # Fork of v1.5.4 that fingerprints without copying every fragment's AST out of a task:
      # upstream's Credo check needs over 3 GiB and is OOM-killed on the 4 GiB CI runners.
      # Return to Hex once a release includes elixir-vibe/ex_dna#16.
      {:ex_dna,
       github: "Alergeek-Ventures/ex_dna",
       ref: "6da4bed3f4feb0ccd8595a660fc1c71c693f3122",
       only: [:dev, :test],
       runtime: false},
      {:cachex, "~> 4.0"},
      {:csv, "~> 3.2"},
      {:lucide_icons, "~> 2.0"},
      {:eqrcode, "~> 0.3.0"},
      {:usage_rules, "~> 1.3.0", only: [:dev]},
      {:canonical_tailwind, "~> 0.1", only: [:dev, :test], runtime: false},
      {:depscheck, "~> 1.0.11", only: [:dev, :test], runtime: false},
      {:esc, "~> 0.9", runtime: false}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp usage_rules do
    [
      file: "AGENTS.md",
      usage_rules: [
        {"phoenix:ecto", link: :markdown},
        {"phoenix:html", link: :markdown},
        {"phoenix:liveview", link: :markdown},
        {"phoenix:phoenix", link: :markdown},
        {:ash,
         sub_rules: [
           :actions,
           :aggregates,
           :authorization,
           :calculations,
           :code_interfaces,
           :code_structure,
           :data_layers,
           :exist_expressions,
           :generating_code,
           :migrations,
           :query_filter,
           :querying_data,
           :relationships,
           :testing
         ],
         link: :markdown},
        {"ash_postgres", link: :markdown},
        {:usage_rules, sub_rules: [:elixir, :otp], main: false, link: :markdown}
      ]
    ]
  end

  defp aliases do
    [
      "localize.setup": ["localize.download_locales pl"],
      setup: [&fetch_translations/1, "deps.get", "assets.setup", "dev.setup"],
      # `mix dev.up` runs this part; worktree hooks install deps and translations before compiling.
      "dev.setup": ["localize.setup", "db.setup", "usage_rules.sync --yes", "assets.build"],
      "db.setup": ["ash.setup", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ash_postgres.drop --force --force-drop", "db.setup"],
      # Test drops need no confirmation; AshPostgres forwards --force to compilation.
      test: ["ash_postgres.drop --force-drop --quiet", "ash.setup --quiet", "test"],
      "assets.setup": ["cmd npm ci --prefix assets"],
      "assets.build": [
        "tailwind firmowid",
        "tailwind landing",
        "esbuild firmowid",
        "esbuild landing",
        "esbuild landing_preview",
        "esbuild pdfjs",
        "assets.mcp"
      ],
      "assets.mcp": ["esbuild mcp --minify"],
      "assets.deploy": [
        "tailwind firmowid --minify",
        "tailwind landing --minify",
        "esbuild firmowid --minify",
        "esbuild landing --minify",
        "esbuild landing_preview --minify",
        "esbuild pdfjs",
        "assets.mcp",
        "phx.digest"
      ],
      "assets.sentry.deploy": [
        "tailwind firmowid --minify",
        "tailwind landing --minify",
        "esbuild firmowid --minify --sourcemap=external",
        "esbuild landing --minify --sourcemap=external",
        "esbuild landing_preview --minify --sourcemap=external",
        "esbuild pdfjs",
        "assets.mcp",
        "phx.digest"
      ],
      "assets.licenses": ["cmd npm run licenses:check --prefix assets"],
      "assets.audit": ["cmd npm run audit:check --prefix assets"]
    ]
  end

  defp fetch_translations(_args) do
    arguments = [
      "scripts/accent.exs",
      "export",
      "--version",
      git!(["rev-parse", "HEAD"]),
      "--fallback-version",
      git!(["rev-parse", "origin/main"])
    ]

    case System.cmd("elixir", arguments, stderr_to_stdout: true) do
      {_, 0} ->
        :ok

      {output, exit_status} ->
        Mix.raise("Accent catalog export failed (status #{exit_status}): #{String.trim(output)}")
    end
  end

  defp git!(args) do
    case System.cmd("git", args, stderr_to_stdout: true) do
      {output, 0} -> String.trim(output)
      {output, _status} -> Mix.raise("git #{Enum.join(args, " ")} failed: #{String.trim(output)}")
    end
  end
end
