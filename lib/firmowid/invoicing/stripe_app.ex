defmodule Firmowid.Invoicing.StripeApp do
  @moduledoc """
  The Firmowid app in Stripe, through which a company connects its Stripe account with one click
  instead of a restricted key (`Firmowid.Invoicing.StripeConnection`).

  Installing the app sends the admin back with a one-time code, which Firmowid exchanges for an
  access token, valid for an hour, and a refresh token, valid for a year and replaced on every
  exchange. Both exchanges need the developer account's full secret key (`:stripe_app` config),
  never the company's token or a restricted key. The app asks Stripe for the same read
  permissions as the restricted key.

  Disconnecting uninstalls the app from the company's Stripe account through Stripe's Installs
  API, again with the developer account's key. A company that uninstalls the app in Stripe
  loses its connection at once: Stripe reports it with `account.application.deauthorized`.
  """

  alias Firmowid.Billing.StripeTerms
  alias Firmowid.Invoicing
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  # The app (`pl.firmowid`) has one id in live mode and in its managed sandbox.
  @app_id "app_61VqcPpMJsGZ9CKkP41K5t69p1dKr1yS"
  # The Installs API needs this API version; the library's pinned one does not have it.
  @installs_api_version "2026-10-28.endive"

  @doc "Whether the app is configured, so the Stripe page can offer it."
  @spec configured?() :: boolean()
  def configured?, do: Application.get_env(:firmowid, :stripe_app) != nil

  @doc """
  The link that installs the app and comes back to `redirect_uri` with `state`. Stripe's install
  link is configured per environment (the app's live or test link).
  """
  @spec install_url(String.t(), String.t()) :: String.t()
  def install_url(redirect_uri, state) do
    install_url = Application.fetch_env!(:firmowid, :stripe_app)[:install_url]
    separator = if String.contains?(install_url, "?"), do: "&", else: "?"
    install_url <> separator <> URI.encode_query(%{redirect_uri: redirect_uri, state: state})
  end

  @doc """
  Exchanges the code of an installation (`%{grant_type: "authorization_code", code: code}`) or a
  refresh token (`%{grant_type: "refresh_token", refresh_token: token}`) for new tokens.
  """
  @spec token(map()) :: {:ok, map()} | {:error, term()}
  def token(params) do
    secret_key = Application.fetch_env!(:firmowid, :stripe_app)[:secret_key]
    StripeTerms.request(:post, "/v1/oauth/token", params, api_key: secret_key)
  end

  @doc """
  Uninstalls the app from the Stripe account. An account that already uninstalled it has
  nothing left to uninstall.
  """
  @spec uninstall(String.t()) :: :ok | {:error, term()}
  def uninstall(stripe_account_id) do
    params = %{app: @app_id, account: stripe_account_id, status: "installed"}

    with {:ok, %{"data" => installs}} <- installs_request(:get, "/v1/apps/installs", params, []) do
      uninstall_each(installs, stripe_account_id)
    end
  end

  defp uninstall_each([], _stripe_account_id), do: :ok

  # Stripe refuses an uninstall that does not act on the installing account (`Stripe-Account`).
  defp uninstall_each([%{"id" => id} | rest], stripe_account_id) do
    path = "/v1/apps/installs/#{id}/uninstall"

    with {:ok, _install} <- installs_request(:post, path, %{}, connect_account: stripe_account_id),
         do: uninstall_each(rest, stripe_account_id)
  end

  defp installs_request(method, path, params, opts) do
    secret_key = Application.fetch_env!(:firmowid, :stripe_app)[:secret_key]
    opts = [api_key: secret_key, api_version: @installs_api_version] ++ opts
    StripeTerms.request(method, path, params, opts)
  end

  @doc """
  Removes the connections of a Stripe account that uninstalled the app, in every organization
  that connected it. An account Firmowid does not know is ignored.
  """
  @spec remove_uninstalled(String.t()) :: :ok | {:error, term()}
  def remove_uninstalled(stripe_account_id) do
    finder = %SystemActor{org_id: nil, role: :stripe_invoicing}

    with {:ok, connections} <-
           Invoicing.list_stripe_connections_of_account(stripe_account_id, actor: finder) do
      Enum.reduce_while(connections, :ok, fn connection, :ok ->
        scope =
          Scope.new!(
            %SystemActor{org_id: connection.organization_id, role: :stripe_invoicing},
            connection.organization_id
          )

        case Invoicing.remove_uninstalled_stripe(connection, scope: scope) do
          :ok -> {:cont, :ok}
          {:error, error} -> {:halt, {:error, error}}
        end
      end)
    end
  end
end
