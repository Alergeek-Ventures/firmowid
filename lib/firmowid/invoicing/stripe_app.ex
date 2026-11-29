defmodule Firmowid.Invoicing.StripeApp do
  @moduledoc """
  The Firmowid app in Stripe, through which a company connects its Stripe account with one click
  instead of a restricted key (`Firmowid.Invoicing.StripeConnection`).

  Installing the app sends the admin back with a one-time code, which Firmowid exchanges for an
  access token, valid for an hour, and a refresh token, valid for a year and replaced on every
  exchange. Both exchanges need the developer account's full secret key (`:stripe_app` config),
  never the company's token or a restricted key. The app asks Stripe for the same read
  permissions as the restricted key.
  """

  alias Firmowid.Billing.StripeTerms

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
end
