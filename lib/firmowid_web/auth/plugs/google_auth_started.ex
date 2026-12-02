defmodule FirmowidWeb.Auth.Plugs.GoogleAuthStarted do
  @moduledoc """
  Counts a Google sign-up or sign-in attempt before the OAuth strategy redirects to Google.

  Only the buttons on the sign-up and sign-in pages name their page (see
  FirmowidWeb.Auth.Utilities.Navigation), so a direct visit or another Google flow is not
  counted as a registration attempt. Nothing is stored on the visitor's device: the callback
  is told apart by whether the visitor is already signed in (see
  FirmowidWeb.Auth.Controllers.AuthController).
  """

  @behaviour Plug

  alias Firmowid.Analytics
  alias FirmowidWeb.Infrastructure.Utilities.PosthogVisitor

  @doc false
  @impl true
  @spec init(keyword()) :: keyword()
  def init(opts), do: opts

  @doc false
  @impl true
  @spec call(Plug.Conn.t(), keyword()) :: Plug.Conn.t()
  def call(
        %Plug.Conn{method: "GET", path_info: ["auth", "user", "google"], query_params: %{"strona" => "zarejestruj"}} =
          conn,
        _opts
      ), do: start(conn, :registration)

  def call(
        %Plug.Conn{method: "GET", path_info: ["auth", "user", "google"], query_params: %{"strona" => "zaloguj"}} = conn,
        _opts
      ), do: start(conn, :login)

  def call(conn, _opts), do: conn

  defp start(conn, page) do
    Analytics.capture_google_auth_started(%{page: page}, PosthogVisitor.from_conn(conn))
    conn
  end
end
