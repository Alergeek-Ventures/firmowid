defmodule FirmowidWeb.Landing.Views.Guides do
  @moduledoc """
  Public guide list (`/poradnik`) and guide articles (`/poradnik/:slug`), feature
  pages (`/funkcje/:slug`), the help list (`/pomoc`) and help articles
  (`/pomoc/:slug`), and the monthly news (`/blog`, `/blog/:slug`).
  """

  use FirmowidWeb, :live_view

  import FirmowidWeb.Landing.Components.FeaturePage, only: [feature_page: 1]
  import FirmowidWeb.Landing.Components.LegalPage, only: [legal_page: 1]
  import FirmowidWeb.Landing.Components.Primitives, only: [landing_button: 1]

  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Landing.Utilities.Guides

  # The heading every guide ends with; the box about Firmowid goes above it.
  @sources_heading "<h2>Źródła</h2>"

  # Guides are read, not skimmed like the legal pages that share this shell:
  # from `lg` the text grows to 18 px and the column widens with it, so a line
  # keeps about 70 characters instead of 16 px text in a 690 px strip.
  # A long address in the sources wraps, so it does not widen a phone screen.
  # TODO(design-review): now inline code is plain mono, as on the feature pages; alternative: the
  # typography plugin's default, smaller bold mono between backticks.
  @reading_class "prose prose-neutral mx-auto w-full max-w-3xl px-6 pt-32 pb-20 wrap-break-word prose-code:text-[1em] prose-code:[font-weight:inherit] prose-code:text-inherit prose-code:before:content-none prose-code:after:content-none lg:prose-lg lg:max-w-[50rem] lg:px-10"

  @impl true
  def mount(params, _session, socket) do
    {:ok, socket |> assign(public_marketing?: true) |> assign_page(socket.assigns.live_action, params), layout: false}
  end

  defp assign_page(socket, :index, _params) do
    assign(socket,
      guide_categories: Guides.by_category(),
      index_page: Guides.index_page(),
      page_title: gettext("Firmowid guides — KSeF and invoicing"),
      meta_description: gettext("Practical guides on KSeF, e-invoices and invoicing software for small businesses.")
    )
  end

  defp assign_page(socket, :help_index, _params) do
    index_page = Guides.help_index_page()

    assign(socket,
      guide_categories: Guides.by_category(:help),
      index_page: index_page,
      page_title: index_page.title,
      meta_description: index_page.description
    )
  end

  defp assign_page(socket, :news_index, _params) do
    if not Guides.news?(), do: raise(Ecto.NoResultsError, queryable: "guides")

    index_page = Guides.news_index_page()

    assign(socket,
      news: Guides.in_section(:news),
      index_page: index_page,
      page_title: index_page.title,
      meta_description: index_page.description
    )
  end

  # The open-source page is a feature page served at its own address.
  defp assign_page(socket, :open_source, _params), do: assign_page(socket, :feature, %{"slug" => "open-source"})

  defp assign_page(socket, action, %{"slug" => slug}) do
    section = Map.fetch!(%{show: :guide, feature: :feature, help: :help, news: :news}, action)

    case Guides.fetch(slug, section) do
      {:ok, guide} ->
        {body, sources} = split_sources(guide.html)
        {lead, rest} = split_lead(body)

        assign(socket,
          article: guide,
          article_lead: lead,
          article_rest: rest,
          article_sources: sources,
          read_next: if(section == :guide, do: Guides.read_next(guide), else: []),
          read_next_heading: Guides.index_page().read_next,
          product: guide.category && guide.category.product,
          product_register: Guides.index_page().product_register,
          share_url: Endpoint.url() <> guide.path,
          page_title: guide.meta_title,
          meta_description: guide.description
        )

      :error ->
        raise Ecto.NoResultsError, queryable: "guides"
    end
  end

  # Most readers leave after the first section, so the box also follows it.
  defp split_lead(html) do
    case String.split(html, ~r/(?=<h2>)/, parts: 3) do
      [intro, first, rest] -> {intro <> first, rest}
      _ -> {html, ""}
    end
  end

  defp split_sources(html) do
    case String.split(html, @sources_heading, parts: 2) do
      [body, sources] -> {body, @sources_heading <> sources}
      [body] -> {body, ""}
    end
  end

  @impl true
  @spec render(map()) :: Phoenix.LiveView.Rendered.t()
  def render(%{live_action: action} = assigns) when action in [:index, :help_index] do
    ~H"""
    <.legal_page class={reading_styles()}>
      <h1>{@index_page.heading}</h1>
      <p>{@index_page.intro}</p>
      <ul>
        <li :for={{category, _guides} <- @guide_categories}>
          <a href={"#" <> category.slug}>{category.name}</a>
        </li>
      </ul>
      <section :for={{category, guides} <- @guide_categories} id={category.slug}>
        <h2>{category.name}</h2>
        <p>{category.description}</p>
        <article :for={guide <- guides}>
          <h3><a href={guide.path}>{guide.title}</a></h3>
          <p>{guide.description}</p>
          <p class="text-sm text-grey-600">
            <time datetime={Date.to_iso8601(guide.updated)}>
              {TimeFormatter.format_date(guide.updated, :long)}
            </time>
          </p>
        </article>
      </section>
    </.legal_page>
    """
  end

  def render(%{live_action: :news_index} = assigns) do
    ~H"""
    <.legal_page class={reading_styles()}>
      <h1>{@index_page.heading}</h1>
      <p>{@index_page.intro}</p>
      <article :for={entry <- @news}>
        <h2><a href={entry.path}>{entry.title}</a></h2>
        <p>{entry.description}</p>
        <p class="text-sm text-grey-600">
          <time datetime={Date.to_iso8601(entry.published)}>
            {TimeFormatter.format_date(entry.published, :long)}
          </time>
        </p>
      </article>
    </.legal_page>
    """
  end

  def render(%{live_action: action} = assigns) when action in [:feature, :open_source] do
    ~H"""
    <.feature_page article={@article} />
    """
  end

  # sobelow_skip ["XSS.Raw"]
  # Guide HTML is compiled from Markdown committed in priv/guides with raw HTML disabled.
  def render(assigns) do
    assigns =
      assign(
        assigns,
        :article_class,
        "[&_table]:block [&_table]:overflow-x-auto [&_:is(h2,h3)+div>table]:mt-0 [&_tr.firmowid]:bg-[#1c1f23] [&_tr.firmowid_*]:text-white [&_tr.firmowid>td:first-child]:ps-3 [&_tr.firmowid>td:last-child]:pe-3"
      )

    ~H"""
    <.legal_page class={reading_styles()}>
      <nav class="not-prose text-sm">
        <ol class="flex flex-wrap gap-x-2 text-grey-600">
          <%= for {crumb, index} <- Enum.with_index(@article.breadcrumbs) do %>
            <li :if={index > 0} aria-hidden="true">/</li>
            <li><a href={crumb.path} class="underline">{crumb.name}</a></li>
          <% end %>
        </ol>
      </nav>
      <h1>{@article.title}</h1>
      <p :if={@article.section == :news} class="text-sm text-grey-600">
        <time datetime={Date.to_iso8601(@article.published)}>
          {TimeFormatter.format_date(@article.published, :long)}
        </time>
      </p>
      <p :if={@article.section != :news} class="text-sm text-grey-600">
        {gettext("Updated:")}
        <time datetime={Date.to_iso8601(@article.updated)}>
          {TimeFormatter.format_date(@article.updated, :long)}
        </time>
      </p>
      <div class={@article_class}>
        {Phoenix.HTML.raw(@article_lead)}
      </div>
      <aside
        :if={@product && @article_rest != ""}
        id="guide-product-top"
        class="not-prose my-8 flex flex-wrap items-center justify-between gap-4 rounded-sm border border-grey-300 bg-white p-5"
      >
        <div :if={@article.product_top} class="min-w-0 flex-1 basis-80">
          <p class="text-base font-semibold">{@article.product_top.heading}</p>
          <p class="mt-1 text-base/7">{@article.product_top.text}</p>
        </div>
        <p :if={!@article.product_top} class="text-base font-semibold">{@product.heading}</p>
        <.landing_button
          navigate={~p"/zarejestruj"}
          variant={:rust}
          data-landing-cta="guide_register_top"
        >
          {@product_register}
        </.landing_button>
      </aside>
      <div :if={@article_rest != ""} class={@article_class}>
        {Phoenix.HTML.raw(@article_rest)}
      </div>
      <aside
        :if={@product}
        id="guide-product"
        class="not-prose mt-12 rounded-sm border border-grey-300 bg-white p-6"
      >
        <p class="text-xl font-semibold">{@product.heading}</p>
        <p class="mt-2 text-base/7">{@product.text}</p>
        <div class="mt-5 flex flex-wrap items-center gap-x-6 gap-y-3">
          <.landing_button
            navigate={~p"/zarejestruj"}
            variant={:rust}
            data-landing-cta="guide_register"
          >
            {@product_register}
          </.landing_button>
          <a
            href={@product.link_path}
            class="font-medium underline"
            data-landing-cta="guide_feature"
          >
            {@product.link_label}
          </a>
        </div>
      </aside>
      <div :if={@article_sources != ""} class={@article_class}>
        {Phoenix.HTML.raw(@article_sources)}
      </div>
      <section :if={@read_next != []} id="read-next" class="mt-12 border-t border-grey-300 pt-6">
        <h2>{@read_next_heading}</h2>
        <article :for={guide <- @read_next}>
          <h3><a href={guide.path}>{guide.title}</a></h3>
          <p>{guide.description}</p>
        </article>
      </section>
      <div class="not-prose mt-12 flex flex-wrap items-center gap-3 border-t border-grey-300 pt-6 text-sm font-medium [&>a]:rounded-full [&>a]:border [&>a]:border-grey-300 [&>a]:px-4 [&>a]:py-2 [&>a:hover]:border-grey-900 [&>button]:rounded-full [&>button]:border [&>button]:border-grey-300 [&>button]:px-4 [&>button]:py-2 [&>button:hover]:border-grey-900">
        <.icon name="hero-share" class="size-5 text-grey-600" />
        <a
          href={"https://www.linkedin.com/sharing/share-offsite/?" <> URI.encode_query(url: @share_url)}
          target="_blank"
          rel="noopener noreferrer"
        >
          LinkedIn
        </a>
        <a
          href={"https://www.facebook.com/sharer/sharer.php?" <> URI.encode_query(u: @share_url)}
          target="_blank"
          rel="noopener noreferrer"
        >
          Facebook
        </a>
        <a
          href={"https://x.com/intent/post?" <> URI.encode_query(url: @share_url, text: @article.title)}
          target="_blank"
          rel="noopener noreferrer"
        >
          X
        </a>
        <button
          id="copy-guide-link"
          type="button"
          phx-hook="CopyToClipboard"
          data-copy-text={@share_url}
        >
          <span data-copy-label>{gettext("Copy")}</span>
          <span data-copy-done class="hidden">{gettext("Link copied to the clipboard.")}</span>
        </button>
      </div>
    </.legal_page>
    """
  end

  defp reading_styles, do: @reading_class
end
