defmodule Firmowid.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  alias Firmowid.Sentry
  alias FirmowidWeb.Core.Endpoint

  @impl true
  def start(_type, _args) do
    # Localize briefly caches :en while resolving its default locale. Resolve it
    # before starting any processes that may format values concurrently.
    Localize.default_locale()

    # Increase backtrace depth from default 8 to 64 so that stacktraces
    # from deep framework calls (Ash, Ecto) include app-level caller frames.
    # Recommended by Ash creator: https://elixirforum.com/t/62934
    :erlang.system_flag(:backtrace_depth, 64)

    Oban.Telemetry.attach_default_logger()
    Firmowid.JobTelemetry.attach()
    Firmowid.LLM.Telemetry.attach()
    FirmowidMcp.Telemetry.attach()
    Ecto.DevLogger.install(Firmowid.Repo)
    Sentry.setup()

    # Merge AshOban trigger/scheduled_action cron entries into the Oban runtime config.
    ash_oban_config =
      AshOban.config(
        Application.fetch_env!(:firmowid, :ash_domains),
        Application.fetch_env!(:firmowid, Oban),
        require?: false
      )

    Application.put_env(:firmowid, Oban, ash_oban_config)

    children =
      [
        FirmowidWeb.Core.Telemetry,
        Firmowid.Repo,
        Firmowid.Migrator,
        {DNSCluster, query: Application.get_env(:firmowid, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: Firmowid.PubSub},
        Supervisor.child_spec({Cachex, name: :currencies}, id: :currencies_cache),
        Supervisor.child_spec({Cachex, name: :institutions}, id: :institutions_cache),
        Supervisor.child_spec({Cachex, name: :ksef}, id: :ksef_cache),
        Supervisor.child_spec({Cachex, name: :inbox}, id: :inbox_cache),
        Supervisor.child_spec({Cachex, name: :feature_flags}, id: :feature_flags_cache),
        Supervisor.child_spec({Cachex, name: :registers}, id: :registers_cache),
        Firmowid.Core.Services.RegisterRateLimiter,
        {Firmowid.Core.Services.SignInCodeRateLimiter, clean_period: to_timeout(minute: 10)},
        {Firmowid.Core.Services.CompanyLookupRateLimiter, clean_period: to_timeout(minute: 10)},
        {FirmowidMcp.Guest.Limiter, clean_period: to_timeout(minute: 10)},
        Gusex.SessionCache,
        Firmowid.Vault,
        # One process for each file downloaded from a client's address, only so many at once.
        {Task.Supervisor, name: Firmowid.Invoicing.FileDownloads, max_children: 4},
        {AshAuthentication.Supervisor, otp_app: :firmowid},
        {AshAuthentication.Oauth2Server.Supervisor, [otp_app: :firmowid]}
      ] ++
        maybe_gocardless_token_manager() ++
        [
          # After TokenManager and FileDownloads, which its jobs call: children stop in reverse
          # order, so a job that finishes during a shutdown still has them.
          {Oban, Application.fetch_env!(:firmowid, Oban)},
          # Start to serve requests, typically the last entry
          Endpoint
        ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Firmowid.Supervisor]
    result = Supervisor.start_link(children, opts)

    result
  end

  defp maybe_gocardless_token_manager do
    if Application.get_env(:firmowid, :start_gocardless_token_manager, true) do
      [Firmowid.Finances.GoCardless.TokenManager]
    else
      []
    end
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    Endpoint.config_change(changed, removed)
    :ok
  end
end
