defmodule Firmowid.Core.SecretsTest do
  @moduledoc """
  Pins the Google OAuth redirect URI that production sends to Google.
  """
  use ExUnit.Case, async: false

  alias Firmowid.Core.Secrets
  alias FirmowidWeb.Core.Endpoint

  # async: false because Application env is global: the endpoint config is
  # swapped for a production-shaped one and restored on exit below.
  test "the Google redirect URI is the callback registered in the Google console" do
    previous = Application.fetch_env(:firmowid, Endpoint)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:firmowid, Endpoint, value)
        :error -> Application.delete_env(:firmowid, Endpoint)
      end
    end)

    # Exactly what config/runtime.exs stores for PHX_URL=https://firmowid.pl
    # (URI.parse fills in the default https port). Google receives the URI
    # without the default port, so that is the form compared.
    config =
      case previous do
        {:ok, value} -> Keyword.put(value, :url, scheme: "https", host: "firmowid.pl", port: 443)
        :error -> [url: [scheme: "https", host: "firmowid.pl", port: 443]]
      end

    Application.put_env(:firmowid, Endpoint, config)

    assert {:ok, redirect_uri} =
             Secrets.secret_for(
               [:authentication, :strategies, :google, :redirect_uri],
               Firmowid.Core.User,
               [],
               %{}
             )

    assert redirect_uri |> URI.parse() |> URI.to_string() ==
             "https://firmowid.pl/auth/user/google/callback"
  end
end
