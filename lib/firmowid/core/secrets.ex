defmodule Firmowid.Core.Secrets do
  @moduledoc """
  Secret resolver for `ash_authentication` strategies and the OAuth2 AS.

  Reads the sign-in providers' credentials and token signing secret from application
  config (populated by runtime.exs from environment variables). The optional
  development canonical resource override affects all product MCP clients.
  """
  use AshAuthentication.Secret

  alias Firmowid.Core.IdentityProvider
  alias Firmowid.Core.User
  alias FirmowidWeb.Core.Endpoint

  @impl true
  def secret_for([:authentication, :tokens, :signing_secret], User, _opts, _context) do
    case Application.fetch_env(:firmowid, Endpoint) do
      {:ok, config} -> {:ok, Keyword.fetch!(config, :secret_key_base)}
      :error -> :error
    end
  end

  def secret_for([:authentication, :strategies, :google, :client_id], User, _opts, _context) do
    fetch_env(:google_client_id)
  end

  def secret_for([:authentication, :strategies, :google, :client_secret], User, _opts, _context) do
    fetch_env(:google_client_secret)
  end

  def secret_for([:authentication, :strategies, :google, :redirect_uri], User, _opts, _context) do
    case Application.fetch_env(:firmowid, Endpoint) do
      {:ok, config} ->
        url = Keyword.get(config, :url, [])
        host = Keyword.get(url, :host, "localhost")
        port = Keyword.get(url, :port, 4000)
        scheme = Keyword.get(url, :scheme, "http")
        {:ok, "#{scheme}://#{host}:#{port}/auth/user/google/callback"}

      :error ->
        :error
    end
  end

  def secret_for([:authentication, :strategies, provider, :redirect_uri], User, _opts, _context)
      when provider in [:facebook, :microsoft, :apple],
      do: {:ok, Endpoint.url() <> IdentityProvider.callback_path(provider)}

  def secret_for([:authentication, :strategies, provider, key], User, _opts, _context)
      when provider in [:facebook, :microsoft, :apple] do
    case Keyword.get(IdentityProvider.credentials(provider), key) do
      nil -> :error
      value -> {:ok, value}
    end
  end

  def secret_for([:issuer_url], Firmowid.Oauth2Server, _opts, _context) do
    {:ok, Endpoint.url()}
  end

  def secret_for([:resource_url], Firmowid.Oauth2Server, _opts, _context) do
    fetch_env(:oauth2_resource_url)
  end

  def secret_for([:signing_secret], Firmowid.Oauth2Server, _opts, _context) do
    fetch_env(:oauth2_signing_secret)
  end

  defp fetch_env(key) do
    case Application.fetch_env(:firmowid, key) do
      {:ok, nil} -> :error
      {:ok, value} -> {:ok, value}
      :error -> :error
    end
  end
end
