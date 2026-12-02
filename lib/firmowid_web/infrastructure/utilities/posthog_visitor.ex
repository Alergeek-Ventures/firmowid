defmodule FirmowidWeb.Infrastructure.Utilities.PosthogVisitor do
  @moduledoc """
  Reads what a server-side PostHog event may say about the visitor from the request.

  The browser stores the cookie-banner answer in the cookie_consent cookie (see
  assets/js/telemetry/consent.js) and the team-browser marker in the fw_internal cookie (see
  assets/js/telemetry/internal.js). A LiveView cannot read cookies, so its socket gets the
  same values as connect parameters (see assets/js/live_socket.js).
  """

  alias Firmowid.Analytics

  @doc "Builds the visitor description from the request cookies."
  @spec from_conn(Plug.Conn.t()) :: Analytics.visitor()
  def from_conn(conn) do
    conn = Plug.Conn.fetch_cookies(conn)

    %{
      consent: Analytics.consent_status(conn.cookies["cookie_consent"]),
      internal?: conn.cookies["fw_internal"] == "1"
    }
  end

  @doc "Builds the visitor description from a LiveView's connect parameters."
  @spec from_connect_params(map() | nil) :: Analytics.visitor()
  def from_connect_params(params) do
    params = params || %{}

    %{
      consent: Analytics.consent_status(params["consent"]),
      internal?: params["is_internal"] == true
    }
  end
end
