defmodule FirmowidMcp.Utilities.ReadOnlyConnection do
  @moduledoc """
  Refuses the writes of a connected app that its person set to read only
  (`Firmowid.Core.OauthConsent`).

  As a plug it guards the routes of the `api` scope, after
  `FirmowidMcp.Utilities.Authenticate`: reading passes, every other request is a JSON 403.
  `FirmowidMcp.Router` answers a tool call with the same `refusal/2`.
  """
  @behaviour Plug

  use Gettext, backend: Firmowid.Gettext

  import Plug.Conn

  alias Firmowid.Core
  alias Firmowid.Core.User
  alias FirmowidWeb.Settings.Components.ConnectedApps
  alias FirmowidWeb.Settings.Utilities.Navigation

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(%{method: method} = conn, _opts) when method in ["GET", "HEAD"], do: conn

  def call(conn, _opts) do
    user = Ash.PlugHelpers.get_actor(conn)
    claims = conn.assigns.oauth_claims

    case Core.read_only_connection(user, claims["tenant"], claims["client_id"]) do
      nil ->
        conn

      app ->
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(403, Jason.encode!(%{error: "read_only", message: refusal(user, app)}))
        |> halt()
    end
  end

  @doc """
  Tells the app that nothing was saved and how its person can allow changes. The names of the
  section and the switch are the ones the person sees, in the language of their account.
  """
  @spec refusal(User.t(), Core.connected_app()) :: String.t()
  def refusal(user, app) do
    locale = to_string(user.locale || Gettext.get_locale(Firmowid.Gettext))

    {switch, section, name} =
      Gettext.with_locale(Firmowid.Gettext, locale, fn ->
        {gettext("Read only"), gettext("Connected apps"), ConnectedApps.app_name(app)}
      end)

    company = if app.organization_name, do: " (#{app.organization_name})"
    address = FirmowidMcp.endpoint().url() <> Navigation.integration_path(:mcp)

    ~s|Nothing was saved. The user set this app to "#{switch}" (read only) in Firmowid, so it can | <>
      "read the company's data but cannot add or change anything. This is the user's own setting, " <>
      "not a fault: do not retry and do not try another tool for the same change. Reading still " <>
      ~s|works. If the user wants this change, they open #{address}, find "#{name}"#{company} under | <>
      ~s|"#{section}" and turn off the "#{switch}" switch in its row. It works at once, without | <>
      "connecting the app again; then repeat the request."
  end
end
