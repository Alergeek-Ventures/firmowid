defmodule FirmowidWeb.Landing.Views.GuidesTest do
  use FirmowidWeb.ConnCase, async: true

  import SweetXml

  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Landing.Utilities.Guides

  defp title(html) do
    [_, title] = Regex.run(~r/<title[^>]*>\s*(.*?)\s*<\/title>/s, html)
    title
  end

  test "the index shows the heading from index.yml and lists every guide", %{conn: conn} do
    html = conn |> get(~p"/poradnik") |> html_response(200)

    assert html =~ Guides.index_page().heading
    assert html =~ ~s("@type":"ItemList")
    for guide <- Guides.all(), do: assert(html =~ ~p"/poradnik/#{guide.slug}")
  end

  test "a guide is in main and has FAQPage data", %{conn: conn} do
    html = conn |> get(~p"/poradnik/tryb-offline-ksef") |> html_response(200)

    assert html =~ "<main>"
    assert html =~ ~s("@type":"FAQPage")
  end

  test "a guide ends with the first three published guides from its read_next", %{conn: conn} do
    {:ok, guide} = Guides.fetch("revolut-wise-program-do-faktur")
    read_next = Guides.read_next(guide)

    assert length(read_next) == 3
    assert Enum.map(read_next, & &1.slug) == Enum.take(guide.read_next, 3)

    html = conn |> get(guide.path) |> html_response(200)

    assert html =~ Guides.index_page().read_next
    for next <- read_next, do: assert(html =~ ~s(href="#{next.path}"))
  end

  test "a guide without enough read_next gets other guides, its category first" do
    {:ok, guide} = Guides.fetch("revolut-wise-program-do-faktur")
    [first | rest] = Guides.read_next(%{guide | read_next: ["faktura-w-walucie-ksef"]})

    assert first.slug == "faktura-w-walucie-ksef"
    assert length(rest) == 2
    for next <- rest, do: assert(next.category == guide.category and next.slug != guide.slug)
  end

  test "every guide is on the read-next list of another guide" do
    guides = Enum.flat_map(Guides.by_category(), fn {_category, guides} -> guides end)
    linked = guides |> Enum.flat_map(&Guides.read_next/1) |> MapSet.new(& &1.slug)

    for guide <- guides, do: assert(guide.slug in linked)
  end

  test "a guide has a box about Firmowid, a help article has none", %{conn: conn} do
    {:ok, guide} = Guides.fetch("revolut-wise-program-do-faktur")
    product = guide.category.product

    html = conn |> get(guide.path) |> html_response(200)

    assert html =~ ~s(id="guide-product")
    assert html =~ product.heading
    assert html =~ ~s(href="#{product.link_path}")
    assert html =~ Guides.index_page().product_register

    [before_sources, _sources] = String.split(html, "<h2>Źródła</h2>", parts: 2)
    assert before_sources =~ ~s(id="guide-product")

    # A shorter box follows the first section, where most readers stop.
    [_intro, after_first_heading] = String.split(html, "<h2>", parts: 2)
    [first_section, _rest] = String.split(after_first_heading, "<h2>", parts: 2)
    assert first_section =~ ~s(id="guide-product-top")
    assert first_section =~ ~s(data-landing-cta="guide_register_top")

    help = build_conn() |> get(~p"/pomoc/polaczenie-z-ksef") |> html_response(200)

    refute help =~ ~s(id="guide-product")
  end

  test "a guide with its own box text shows it after the first section", %{conn: conn} do
    {:ok, guide} = Guides.fetch("faktura-dla-osoby-prywatnej-ksef")

    document = conn |> get(guide.path) |> html_response(200) |> LazyHTML.from_document()
    top = document |> LazyHTML.query("#guide-product-top") |> LazyHTML.text()
    bottom = document |> LazyHTML.query("#guide-product") |> LazyHTML.text()

    assert top =~ guide.product_top.heading
    assert top =~ guide.product_top.text
    refute top =~ guide.category.product.heading
    assert bottom =~ guide.category.product.heading
  end

  test "the help index has its own search title and description", %{conn: conn} do
    html = conn |> get(~p"/pomoc") |> html_response(200)
    help = Guides.help_index_page()

    assert html =~ ~r/<title[^>]*>\s*#{Regex.escape(help.title)}\s*<\/title>/
    assert html =~ ~s(<meta name="description" content="#{help.description}")
    assert html =~ "<h1>#{help.heading}</h1>"
  end

  # Until the first entry goes live on its date, nothing may link to the empty page.
  test "the news index, its links and the sitemap appear with the first published entry", %{
    conn: conn
  } do
    sitemap = conn |> get(~p"/sitemap.xml") |> response(200)
    llms = build_conn() |> get(~p"/llms.txt") |> response(200)

    footers =
      for path <- [~p"/", ~p"/cennik"], do: build_conn() |> get(path) |> html_response(200)

    if Guides.news?() do
      html = build_conn() |> get(~p"/blog") |> html_response(200)

      for entry <- Guides.in_section(:news) do
        assert html =~ ~s(href="#{entry.path}")
        assert sitemap =~ "#{entry.path}</loc>"
        assert build_conn() |> get(entry.path) |> html_response(200)
      end

      assert sitemap =~ "/blog</loc>"
      assert llms =~ "firmowid.pl/blog)"
      for footer <- footers, do: assert(footer =~ ~s(href="/blog"))
    else
      assert_error_sent 404, fn -> get(build_conn(), ~p"/blog") end
      refute sitemap =~ "/blog"
      refute llms =~ "firmowid.pl/blog)"
      for footer <- footers, do: refute(footer =~ "/blog")
    end
  end

  test "a help article has no read-next list", %{conn: conn} do
    html = conn |> get(~p"/pomoc/polaczenie-z-ksef") |> html_response(200)

    refute html =~ ~s(id="read-next")
  end

  test "the bank feature page pairs transfers with invoices and compares prices", %{conn: conn} do
    html = conn |> get(~p"/funkcje/bank") |> html_response(200)

    assert html =~ Guides.feature_page().match_transfer
    assert html =~ "Demopol"
    assert html =~ ~s(<tr class="firmowid">)
    assert html =~ ~s(href="#banki-i-waluty")
    assert html =~ ~s(src="/images/landing/banks/pkobp.png")
  end

  test "a feature page signs its quote with the author from the front matter", %{conn: conn} do
    texts = Guides.feature_page()

    bank = conn |> get(~p"/funkcje/bank") |> html_response(200)
    assert bank =~ texts.quote_franek_name
    assert bank =~ ~s(src="/images/team-franek-madej.webp")
    refute bank =~ ~s(src="/images/team-stanislaw-madej.webp")

    time = conn |> get(~p"/funkcje/czas-pracy") |> html_response(200)
    assert time =~ texts.quote_name
    assert time =~ ~s(src="/images/team-stanislaw-madej.webp")
    refute time =~ ~s(src="/images/team-franek-madej.webp")
  end

  test "a feature page with its own button puts it first in the hero", %{conn: conn} do
    html = conn |> get(~p"/funkcje/chatgpt") |> html_response(200)
    [hero | _] = String.split(html, ~s(<section class="border-y))

    assert hero =~ "Dodaj do ChatGPT"
    assert hero =~ ~s(href="https://chatgpt.com/plugins/)
    assert hero =~ ~s(href="/zarejestruj")
    refute hero =~ "cal.com"

    # The hero draws the request and Firmowid's own window, not a ChatGPT screenshot.
    assert hero =~ Guides.feature_page().confirm_button
    refute hero =~ "chatgpt-karta.webp"
    assert html =~ ~s(href="https://chatgpt.com/?prompt=Firmowid%2C+)
    assert html =~ ~s(<main class="feature-wide">)

    bank = build_conn() |> get(~p"/funkcje/bank") |> html_response(200)
    [bank_hero | _] = String.split(bank, ~s(<section class="border-y))

    assert bank_hero =~ "cal.com"
    refute bank_hero =~ "chatgpt.com/plugins"
  end

  test "the time tracking feature page draws a running timer and compares prices", %{conn: conn} do
    html = conn |> get(~p"/funkcje/czas-pracy") |> html_response(200)

    assert html =~ Guides.feature_page().timer_stop
    assert html =~ "--timer-m: 48; --timer-s: 6; --timer-offset: -2886s"
    assert html =~ "TacoOverflow"
    assert html =~ ~s(<tr class="firmowid">)
    assert html =~ ~s(href="#ile-to-kosztuje")
  end

  test "a long title drops the brand suffix and a short one keeps it", %{conn: conn} do
    long = conn |> get(~p"/poradnik/tryb-offline-ksef") |> html_response(200) |> title()

    short =
      build_conn()
      |> get(~p"/poradnik/masowa-korekta-faktur-ksef")
      |> html_response(200)
      |> title()

    refute long =~ "· Firmowid"
    assert short == "Masowa korekta faktur w KSeF · Firmowid"
  end

  test "the features page has a Polish search description", %{conn: conn} do
    html = conn |> get(~p"/funkcje") |> html_response(200)

    assert html =~ ~s(<meta name="description" content="#{Guides.features_description()}")
  end

  test "the features page lists every feature with its plan and a link", %{conn: conn} do
    html = conn |> get(~p"/funkcje") |> html_response(200)
    hub = Guides.features_hub()

    assert html =~ hub.title
    assert html =~ ~s("@type":"FAQPage")
    assert html =~ "od planu Mini"
    assert html =~ "plan Firma"

    for group <- hub.groups, item <- group.items do
      assert html =~ ~s(href="#{item.href}")
      assert html =~ item.icon, "/funkcje shows no icon for #{item.name}"
    end

    for group <- hub.groups do
      assert html =~ ~s(href="##{group.id}"), "/funkcje has no tile for #{group.name}"
      assert html =~ ~s(id="#{group.id}")
    end

    for page <- Guides.in_section(:feature) do
      assert html =~ ~s(href="#{page.path}"), "/funkcje does not link #{page.path}"
    end
  end

  test "the KSeF page replaces the invoicing feature pages", %{conn: conn} do
    assert conn |> get("/funkcje/fakturowanie") |> redirected_to(301) == "/ksef"
    assert build_conn() |> get("/funkcje/faktury-ksef") |> redirected_to(301) == "/ksef"

    features = build_conn() |> get(~p"/funkcje") |> html_response(200)
    sitemap = build_conn() |> get(~p"/sitemap.xml") |> response(200)

    assert features =~ ~s(href="/ksef")
    refute features =~ "/funkcje/fakturowanie"
    refute sitemap =~ "/funkcje/fakturowanie"
    refute sitemap =~ "/funkcje/faktury-ksef"
  end

  test "the team page covers leave requests and replaces /funkcje/urlopy", %{conn: conn} do
    html = conn |> get(~p"/funkcje/zespol") |> html_response(200)

    assert html =~ ~s(id="urlopy-i-nieobecnosci")
    assert html =~ ~s(href="#ile-to-kosztuje")
    assert html =~ ~s(<tr class="firmowid">)
    assert build_conn() |> get("/funkcje/urlopy") |> redirected_to(301) == "/funkcje/zespol"
    refute build_conn() |> get(~p"/sitemap.xml") |> response(200) =~ "/funkcje/urlopy"
  end

  test "the analysis feature page draws the split of 100 zł and compares programs", %{conn: conn} do
    html = conn |> get(~p"/funkcje/analiza") |> html_response(200)

    assert html =~ Guides.feature_page().split_headline
    assert html =~ "Wynagrodzenia i ZUS"
    assert html =~ "width: 38%; background: var(--color-rust-800)"
    assert html =~ ~s(<tr class="firmowid">)
    assert html =~ ~s(href="#jak-liczy-analiza")
  end

  test "the AI page covers the assistant and replaces /funkcje/asystent", %{conn: conn} do
    html = conn |> get(~p"/funkcje/claude-chatgpt-mcp") |> html_response(200)

    assert html =~ ~s(id="asystent-ai-w-aplikacji")
    assert html =~ ~s(href="#zatwierdzanie-zmian")
    assert html =~ ~s(<tr class="firmowid">)

    assert build_conn() |> get("/funkcje/asystent") |> redirected_to(301) ==
             "/funkcje/claude-chatgpt-mcp"

    refute build_conn() |> get(~p"/sitemap.xml") |> response(200) =~ "/funkcje/asystent"
  end

  test "the service firm program guide redirects to the choosing guide", %{conn: conn} do
    old = "/poradnik/program-do-faktur-dla-firmy-uslugowej"
    target = "/poradnik/jak-wybrac-program-do-faktur"

    assert conn |> get(old) |> redirected_to(301) == target

    html = build_conn() |> get(target) |> html_response(200)
    sitemap = build_conn() |> get(~p"/sitemap.xml") |> response(200)

    assert html =~ "Co jeszcze sprawdzić w firmie usługowej z zespołem?"
    refute sitemap =~ old
  end

  test "the open-source page is a feature page at its own address", %{conn: conn} do
    html = conn |> get(~p"/open-source") |> html_response(200)
    sitemap = build_conn() |> get(~p"/sitemap.xml") |> response(200)
    {:ok, page} = Guides.fetch("open-source", :feature)

    assert page.path == "/open-source"
    assert html =~ page.title
    assert html =~ ~r/rel="canonical" href="[^"]*\/open-source"/
    assert html =~ ~s(href="/poradnik/ksef-self-hosted")
    assert build_conn() |> get("/funkcje/open-source") |> redirected_to(301) == "/open-source"
    assert length(Regex.scan(~r/<loc>[^<]*\/open-source<\/loc>/, sitemap)) == 1
  end

  test "the time tracking feature page replaces /funkcje/projekty", %{conn: conn} do
    assert conn |> get("/funkcje/projekty") |> redirected_to(301) == "/funkcje/czas-pracy"

    html = build_conn() |> get(~p"/funkcje/czas-pracy") |> html_response(200)
    sitemap = build_conn() |> get(~p"/sitemap.xml") |> response(200)

    assert html =~ ~s(id="projekty")
    assert html =~ ~s(href="#projekty")
    refute sitemap =~ "/funkcje/projekty"
  end

  test "the alternatywa-dla-wfirmy guide redirects to the comparison", %{conn: conn} do
    assert conn |> get("/poradnik/alternatywa-dla-wfirmy") |> redirected_to(301) ==
             "/poradnik/firmowid-a-wfirma"

    sitemap = build_conn() |> get(~p"/sitemap.xml") |> response(200)
    refute sitemap =~ "/poradnik/alternatywa-dla-wfirmy"
  end

  test "the merged guide redirects to the free KSeF programs guide", %{conn: conn} do
    assert conn |> get("/poradnik/program-do-faktur-bez-abonamentu") |> redirected_to(301) ==
             "/poradnik/darmowe-programy-ksef"

    html = build_conn() |> get(~p"/poradnik/darmowe-programy-ksef") |> html_response(200)
    sitemap = build_conn() |> get(~p"/sitemap.xml") |> response(200)

    assert html =~ "Plan darmowy czy okres próbny"
    refute sitemap =~ "/poradnik/program-do-faktur-bez-abonamentu"
  end

  test "the 2027 service firm guide redirects to the 2027 guide", %{conn: conn} do
    target = "/poradnik/ksef-od-1-stycznia-2027-male-firmy"

    assert conn |> get("/poradnik/firma-uslugowa-2027") |> redirected_to(301) == target

    html = build_conn() |> get(target) |> html_response(200)
    sitemap = build_conn() |> get(~p"/sitemap.xml") |> response(200)

    assert html =~ "Co z firmą założoną w 2027 r.?"
    refute sitemap =~ "/poradnik/firma-uslugowa-2027"
  end

  test "the alternatywa-dla-infaktu guide redirects to the comparison", %{conn: conn} do
    assert conn |> get("/poradnik/alternatywa-dla-infaktu") |> redirected_to(301) ==
             "/poradnik/firmowid-a-infakt"

    sitemap = build_conn() |> get(~p"/sitemap.xml") |> response(200)
    refute sitemap =~ "/poradnik/alternatywa-dla-infaktu"
  end

  test "two merged guides redirect to the ministry tools guide", %{conn: conn} do
    target = "/poradnik/ksef-w-banku-aplikacja-mf-czy-program"

    assert conn |> get("/poradnik/czy-trzeba-kupowac-program-do-ksef") |> redirected_to(301) ==
             target

    assert build_conn() |> get("/poradnik/aplikacja-mobilna-ksef") |> redirected_to(301) == target

    html = build_conn() |> get(target) |> html_response(200)
    sitemap = build_conn() |> get(~p"/sitemap.xml") |> response(200)

    assert html =~ "Aplikacja mobilna KSeF"
    refute sitemap =~ "/poradnik/aplikacja-mobilna-ksef"
    refute sitemap =~ "/poradnik/czy-trzeba-kupowac-program-do-ksef"
  end

  test "the old guide on KSeF invoices with ChatGPT redirects to the new one", %{conn: conn} do
    assert conn |> get("/poradnik/faktury-ksef-chatgpt-claude-mcp") |> redirected_to(301) ==
             "/poradnik/faktura-w-chatgpt-ksef"

    sitemap = build_conn() |> get(~p"/sitemap.xml") |> response(200)
    refute sitemap =~ "/poradnik/faktury-ksef-chatgpt-claude-mcp"
  end

  test "the alternatywa-dla-fakturowni guide redirects to the comparison", %{conn: conn} do
    assert conn |> get("/poradnik/alternatywa-dla-fakturowni") |> redirected_to(301) ==
             "/poradnik/firmowid-a-fakturownia"

    sitemap = build_conn() |> get(~p"/sitemap.xml") |> response(200)
    refute sitemap =~ "/poradnik/alternatywa-dla-fakturowni"
  end

  test "the RSS feed lists the published guides and the guide pages announce it", %{conn: conn} do
    conn = conn |> put_req_header("accept", "application/rss+xml") |> get(~p"/poradnik/rss.xml")
    feed = response(conn, 200)

    assert get_resp_header(conn, "content-type") == ["application/rss+xml; charset=utf-8"]

    assert xpath(feed, ~x"//item/link/text()"ls) ==
             Enum.map(Guides.all(), &(Endpoint.url() <> &1.path))

    for path <- [~p"/poradnik", ~p"/poradnik/tryb-offline-ksef"] do
      assert build_conn() |> get(path) |> html_response(200) =~ ~s(href="/poradnik/rss.xml")
    end
  end

  test "an unknown guide is not found", %{conn: conn} do
    assert_error_sent 404, fn -> get(conn, ~p"/poradnik/nie-ma-takiego") end
  end
end
