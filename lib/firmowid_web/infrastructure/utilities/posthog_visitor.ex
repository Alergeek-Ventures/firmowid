defmodule FirmowidWeb.Infrastructure.Utilities.PosthogVisitor do
  @moduledoc """
  Reads what a server-side PostHog event may say about the visitor from the request.

  The browser stores the cookie-banner answer in the cookie_consent cookie (see
  assets/js/telemetry/consent.js) and the team-browser marker in the fw_internal cookie (see
  assets/js/telemetry/internal.js). A LiveView cannot read cookies, so its socket gets the
  same values as connect parameters (see assets/js/live_socket.js).

  After consent the fw_ad_click cookie carries the Google Ads click the visitor arrived from
  (see assets/js/telemetry/ad_click.js). Only requests read it: accounts are created in
  `FirmowidWeb.Auth.Controllers.AuthController`.

  A request also carries the visitor's address, but only from a valid `CF-Connecting-IP`
  (see `FirmowidWeb.Infrastructure.Utilities.ClientIp`). Connect parameters come from the
  browser, so a LiveView event has no address.
  """

  alias Firmowid.Analytics
  alias FirmowidWeb.Infrastructure.Utilities.ClientIp

  @doc "Builds the visitor description from the request cookies."
  @spec from_conn(Plug.Conn.t()) :: Analytics.visitor()
  def from_conn(conn) do
    conn = Plug.Conn.fetch_cookies(conn)

    %{
      consent: Analytics.consent_status(conn.cookies["cookie_consent"]),
      internal?: conn.cookies["fw_internal"] == "1",
      ip: ClientIp.from_conn(conn),
      ad_click: Analytics.ad_click(conn.cookies["fw_ad_click"])
    }
  end

  @doc "Builds the visitor description from a LiveView's connect parameters."
  @spec from_connect_params(map() | nil) :: Analytics.visitor()
  def from_connect_params(params) do
    params = params || %{}

    %{
      consent: Analytics.consent_status(params["consent"]),
      internal?: params["is_internal"] == true,
      ip: nil
    }
  end
end
