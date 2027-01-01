defmodule FirmowidWeb.Landing.Controllers.Preview do
  @moduledoc """
  Serves the home page at `/`, its case study pages, such as `/historie/bonobo`,
  the KSeF pricing page at `/ksef`, the project profitability calculator at
  `/kalkulator-rentownosci-projektu` and the page about the company at `/o-nas`.
  `/landing`, the address of the home page while it was a preview, redirects to
  `/`, and `/landing/bonobo` to `/historie/bonobo`.

  The pages are self-contained static documents kept in `priv/static/landing`,
  written in Polish. The English and Ukrainian versions are built from them at
  compile time with the replacement lists in `priv/landing/translations`, and the
  page follows the language chosen in the session. The KSeF page, the
  calculator and the about page are Polish only.

  Every page loads the `landing_preview.js` telemetry script with the settings the root layout gives
  the other pages. Before a choice in the cookie banner it counts page views and
  autocaptured clicks anonymously, like the other public pages; after "accept"
  it also reports clicks on the calls to action. Whoever refused, including
  before the deferred script ran, gets no telemetry script.
  """
  use FirmowidWeb, :controller

  alias Firmowid.Analytics
  alias Firmowid.Core
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Infrastructure.UserAuth
  alias FirmowidWeb.Landing.Utilities.Guides

  @dir Application.app_dir(:firmowid, "priv/static/landing")
  @translations_dir Application.app_dir(:firmowid, "priv/landing/translations")
  @files ["index.html", "bonobo.html"]
  @polish_only_files ["ksef.html", "kalkulator.html", "o-nas.html"]
  @locales ["en", "uk"]

  for file <- @files ++ @polish_only_files, do: @external_resource(Path.join(@dir, file))
  for locale <- @locales, do: @external_resource(Path.join(@translations_dir, "#{locale}.json"))

  # %{file => %{locale => html}}. Each translation is a list of [polish, translated]
  # pairs; longer fragments go first, so a short one never cuts into a longer one.
  translated_pages =
    for file <- @files, into: %{} do
      source = File.read!(Path.join(@dir, file))

      translated =
        for locale <- @locales, into: %{} do
          pairs =
            @translations_dir
            |> Path.join("#{locale}.json")
            |> File.read!()
            |> Jason.decode!()
            |> Map.fetch!(file)
            |> Enum.sort_by(fn [from, _to] -> -String.length(from) end)

          {locale,
           Enum.reduce(pairs, source, fn [from, to], html ->
             String.replace(html, from, to)
           end)}
        end

      {file, Map.put(translated, "pl", source)}
    end

  polish_only_pages =
    Map.new(@polish_only_files, &{&1, %{"pl" => File.read!(Path.join(@dir, &1))}})

  @pages Map.merge(translated_pages, polish_only_pages)

  # The CDN keeps static files for hours, so the pages link to digested copies
  # of their stylesheets and scripts. Each deploy then changes their URLs.
  @assets [
    "/landing/styles.css",
    "/landing/case-study.css",
    "/landing/ksef.css",
    "/landing/kalkulator.css",
    "/landing/o-nas.css",
    "/landing/app.js",
    "/landing/case-study.js",
    "/landing/ksef.js",
    "/landing/kalkulator.js"
  ]

  @doc "Returns the home page, or sends a signed-in member to the app."
  @spec home(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def home(conn, _params) do
    user = conn.assigns[:current_user]

    case user && Core.load_member(user, get_session(conn, UserAuth.organization_session_key())) do
      %{member: %{} = member} ->
        redirect(conn, to: UserAuth.signed_in_path_for_member(member))

      _guest_or_no_member ->
        render_page(conn, "index.html")
    end
  end

  @doc "Permanently redirects the former preview address `/landing` to `/`."
  @spec landing(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def landing(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/")
  end

  @doc "Permanently redirects the former case study address `/landing/bonobo`."
  @spec landing_bonobo(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def landing_bonobo(conn, _params) do
    conn
    |> put_status(301)
    |> redirect(to: ~p"/historie/bonobo")
  end

  @doc "Returns the Bonobo case study."
  @spec bonobo(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def bonobo(conn, _params), do: render_page(conn, "bonobo.html")

  @doc "Returns the KSeF pricing page."
  @spec ksef(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def ksef(conn, _params), do: render_page(conn, "ksef.html")

  @doc "Returns the project profitability calculator."
  @spec profitability_calculator(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def profitability_calculator(conn, _params), do: render_page(conn, "kalkulator.html")

  @doc "Returns the page about the company behind Firmowid."
  @spec about(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def about(conn, _params), do: render_page(conn, "o-nas.html")

  # sobelow_skip ["XSS.HTML"]
  # Each page is built at compile time from our own files. The substitutions are
  # static paths of our own assets, the current year and the CSRF token for the language menu;
  # nothing comes from the request. The telemetry script tag is escaped by Phoenix.HTML.
  defp render_page(conn, file) do
    versions = Map.fetch!(@pages, file)
    page = Map.get(versions, Gettext.get_locale(Firmowid.Gettext), versions["pl"])

    page =
      @assets
      |> Enum.reduce(page, fn path, page ->
        String.replace(page, ~s("#{path}"), ~s("#{Endpoint.static_path(path)}"))
      end)
      |> String.replace("__CSRF_TOKEN__", get_csrf_token())
      |> String.replace("__YEAR__", to_string(Date.utc_today().year))
      |> String.replace("__TELEMETRY_SCRIPT__", telemetry_script(conn))
      |> then(&if Guides.news?(), do: &1, else: remove_news_link(&1))

    html(conn, page)
  end

  defp remove_news_link(page), do: String.replace(page, ~r{<a href="/blog">[^<]*</a>}, "")

  # The script reads its settings from its own data attributes, as on every other page.
  defp telemetry_script(conn) do
    user = conn.assigns[:current_user]
    settings = Application.get_env(:firmowid, :frontend_observability, [])
    conn = fetch_cookies(conn)

    if Keyword.get(settings, :posthog_enabled, false) and not impersonating?(user) do
      tag = telemetry_script_tag(user, conn.assigns[:current_org], settings)

      if conn.cookies["cookie_consent"] == "rejected", do: "", else: tag
    else
      ""
    end
  end

  defp telemetry_script_tag(user, organization, settings) do
    attributes = [
      defer: true,
      src: Endpoint.static_path("/assets/landing_preview.js"),
      "data-telemetry-config": "true",
      "data-public-marketing": "true",
      "data-posthog-enabled": "true",
      "data-analytics-location-and-recordings": to_string(Analytics.location_and_recordings?()),
      "data-session-recording": "false",
      "data-posthog-api-key": Keyword.get(settings, :posthog_api_key, ""),
      "data-current-user-id": (user && user.id) || "",
      "data-current-user-role": member_field(user, :role),
      "data-current-organization-id": member_field(user, :organization_id),
      "data-current-organization-plan": organization_plan(organization)
    ]

    "<script#{attributes |> Phoenix.HTML.attributes_escape() |> Phoenix.HTML.safe_to_string()}></script>"
  end

  defp impersonating?(%Core.User{} = user), do: not is_nil(Core.impersonator_id(user))
  defp impersonating?(_user), do: false

  defp member_field(%{member: %{} = member}, field), do: member |> Map.get(field) |> to_string()
  defp member_field(_user, _field), do: ""

  defp organization_plan(%{billing_plan: plan}) when not is_nil(plan), do: to_string(plan)
  defp organization_plan(_organization), do: ""
end
