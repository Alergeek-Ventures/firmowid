defmodule FirmowidWeb.Landing.Controllers.GuidesFeed do
  @moduledoc """
  Serves the RSS 2.0 feed of the guides of `/poradnik` at `/poradnik/rss.xml`.

  The feed lists every published guide, newest first, with its description
  instead of the full text. A scheduled guide joins it on its `published` date.
  """
  use FirmowidWeb, :controller

  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Landing.Utilities.Guides

  @doc "Returns the feed as `application/rss+xml`."
  # sobelow_skip ["XSS.SendResp"]
  # This XML contains only compiled guide texts, escaped, and the configured
  # endpoint URL, never request input; it is served as application/rss+xml.
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    guides = Guides.all()
    page = Guides.index_page()

    body = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom">
    <channel>
      <title>#{escape(page.heading)}</title>
      <link>#{Endpoint.url()}/poradnik</link>
      <description>#{escape(page.intro)}</description>
      <language>pl</language>
      <atom:link href="#{Endpoint.url()}/poradnik/rss.xml" rel="self" type="application/rss+xml" />
    #{Enum.map_join(guides, &item/1)}</channel>
    </rss>
    """

    conn
    |> put_resp_content_type("application/rss+xml")
    |> put_resp_header("cache-control", "public, max-age=3600")
    |> send_resp(200, body)
  end

  defp item(guide) do
    url = Endpoint.url() <> guide.path

    """
      <item>
        <title>#{escape(guide.title)}</title>
        <link>#{url}</link>
        <guid isPermaLink="true">#{url}</guid>
        <pubDate>#{publication_time(guide.published)}</pubDate>
        <category>#{escape(guide.category.name)}</category>
        <description>#{escape(guide.description)}</description>
      </item>
    """
  end

  # A guide appears at midnight in Poland; RSS dates follow RFC 822.
  defp publication_time(date) do
    date
    |> DateTime.new!(~T[00:00:00], "Europe/Warsaw")
    |> Calendar.strftime("%a, %d %b %Y %H:%M:%S %z")
  end

  defp escape(text), do: Plug.HTML.html_escape(text)
end
