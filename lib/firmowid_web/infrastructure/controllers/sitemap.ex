defmodule FirmowidWeb.Infrastructure.Controllers.Sitemap do
  @moduledoc """
  Serves XML sitemap for public pages.
  """
  use FirmowidWeb, :controller

  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Landing.Utilities.Guides
  alias FirmowidWeb.Landing.Utilities.Integrations

  @public_paths [
    "/",
    "/ksef",
    "/kalkulator-rentownosci-projektu",
    "/historie/bonobo",
    "/cennik",
    "/funkcje",
    "/faq",
    "/o-nas",
    "/kontakt",
    "/poradnik",
    "/pomoc",
    "/polityka-prywatnosci",
    "/regulamin"
  ]

  @doc """
  Returns sitemap.xml containing canonical public URLs.
  """
  # sobelow_skip ["XSS.SendResp"]
  # This XML contains only fixed public paths, compiled guide, feature, help and news paths and dates, and
  # the configured endpoint URL, never request input; it is served as application/xml.
  def index(conn, _params) do
    entries =
      Enum.map(public_paths(), &{&1, nil}) ++
        Enum.map(
          Guides.all() ++
            Guides.in_section(:feature) ++ Guides.in_section(:help) ++ Guides.in_section(:news),
          &{&1.path, &1.updated}
        )

    urls =
      Enum.map_join(entries, "\n", fn {path, lastmod} ->
        """
        <url>
          <loc>#{Endpoint.url()}#{path}</loc>#{lastmod && "\n  <lastmod>#{Date.to_iso8601(lastmod)}</lastmod>"}
        </url>
        """
      end)

    body =
      """
      <?xml version="1.0" encoding="UTF-8"?>
      <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
      #{urls}
      </urlset>
      """

    conn
    |> put_resp_content_type("application/xml")
    |> put_resp_header("cache-control", "public, max-age=3600")
    |> send_resp(200, body)
  end

  defp public_paths do
    @public_paths ++
      if(Guides.news?(), do: ["/blog"], else: []) ++
      if(Integrations.published?(), do: ["/integracje", "/zasady-powierzenia"], else: [])
  end
end
