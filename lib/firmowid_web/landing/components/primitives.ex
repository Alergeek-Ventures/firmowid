defmodule FirmowidWeb.Landing.Components.Primitives do
  @moduledoc """
  Navigation, actions and footer shared by public pages.
  """

  use FirmowidWeb, :html

  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.CoreComponents, only: [popover: 1, show_popover: 1]
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Infrastructure.Plugs.Locale
  alias FirmowidWeb.Landing.Utilities.DataProcessingTerms
  alias FirmowidWeb.Landing.Utilities.Guides
  alias FirmowidWeb.Landing.Utilities.Integrations
  alias Phoenix.LiveView.Rendered

  @legal_entity Application.compile_env!(:firmowid, :legal_entity)

  @repository "https://github.com/Alergeek-Ventures/firmowid"

  @doc """
  Renders the landing-page navbar.
  """
  @spec landing_navbar(map()) :: Rendered.t()
  def landing_navbar(assigns) do
    assigns = assign(assigns, :repository, @repository)

    # PostHog opens the page at #landing-navbar for heatmap screenshots: it scrolls while capturing,
    # and a sticky bar would be left mid-page.
    ~H"""
    <header
      id="landing-navbar"
      phx-hook="LandingNavbarTheme"
      class="group/navbar sticky top-0 z-50 h-(--landing-nav-height) px-2 py-1.5 transition-none target:static lg:px-8 lg:pt-5 lg:pb-2.5"
    >
      <nav
        class="mx-auto flex h-13 max-w-324 items-center justify-between rounded-lg border border-white/50 bg-[rgb(203_203_203/0.6)] px-4 py-1.5 backdrop-blur-md transition-[background-color,border-color,box-shadow] duration-180 group-data-[theme=dark]/navbar:border-[rgb(245_241_234/0.28)] group-data-[theme=dark]/navbar:bg-[rgb(245_241_234/0.1)] group-data-[theme=dark]/navbar:shadow-[0_0.625rem_1.875rem_rgb(0_0_0/0.18)] max-sm:pr-2 max-sm:pl-3 lg:h-16.5 lg:px-6"
        aria-label={gettext("Main navigation")}
      >
        <.link
          kind="unstyled"
          redirect={~p"/#top"}
          class="flex items-center gap-1.5 font-logo text-lg leading-[1.2] font-extrabold text-[#0f0f0f] transition-colors duration-180 group-data-[theme=dark]/navbar:text-[#f5f1ea] lg:text-2xl"
        >
          <img src={~p"/images/logo-head.svg"} alt="" class="h-8 w-5.5 object-cover lg:h-11 lg:w-7.5" />
          Firmowid
        </.link>

        <div class="flex items-center sm:gap-4">
          <div class="flex items-center gap-2">
            <a
              href={~p"/ksef"}
              class="hidden rounded-sm px-3 py-3.75 text-base/5 font-medium text-[#0f0f0f] transition-colors duration-180 group-data-[theme=dark]/navbar:text-[#f5f1ea] hover:text-rust-600 group-data-[theme=dark]/navbar:hover:text-rust-500 lg:block xl:px-5"
            >
              KSeF
            </a>
            <a
              href={~p"/cennik"}
              class="hidden rounded-sm px-3 py-3.75 text-base/5 font-medium text-[#0f0f0f] transition-colors duration-180 group-data-[theme=dark]/navbar:text-[#f5f1ea] hover:text-rust-600 group-data-[theme=dark]/navbar:hover:text-rust-500 lg:block xl:px-5"
            >
              {gettext("Pricing")}
            </a>
            <a
              href={~p"/funkcje"}
              class="hidden rounded-sm px-3 py-3.75 text-base/5 font-medium text-[#0f0f0f] transition-colors duration-180 group-data-[theme=dark]/navbar:text-[#f5f1ea] hover:text-rust-600 group-data-[theme=dark]/navbar:hover:text-rust-500 lg:block xl:px-5"
            >
              {gettext("Features")}
            </a>
            <a
              data-landing-cta="github"
              href={@repository}
              target="_blank"
              rel="noopener noreferrer"
              class="hidden rounded-sm px-3 py-3.75 text-base/5 font-medium text-[#0f0f0f] transition-colors duration-180 group-data-[theme=dark]/navbar:text-[#f5f1ea] hover:text-rust-600 group-data-[theme=dark]/navbar:hover:text-rust-500 lg:block xl:px-5"
            >
              GitHub
            </a>
            <.locale_switcher />
          </div>
          <div class="flex items-center sm:gap-4">
            <.landing_button
              navigate={~p"/zaloguj"}
              variant={:navbar_outline}
              class="max-[390px]:hidden max-sm:w-auto max-sm:px-1 max-sm:text-sm max-sm:whitespace-nowrap max-sm:before:hidden"
              data-landing-cta="navbar_login"
            >
              {gettext("Log in")}
            </.landing_button>
            <.landing_button
              navigate={~p"/zarejestruj"}
              variant={:navbar_filled}
              class="max-sm:w-24 max-sm:px-2 max-sm:text-sm max-sm:before:w-[97px] max-sm:before:mask-size-[100%_100%]"
              data-landing-cta="navbar_trial"
            >
              {gettext("Try it")}
            </.landing_button>
            <.mobile_menu />
          </div>
        </div>
      </nav>
    </header>
    """
  end

  # What the bar has no room for: page links on phones and tablets, the language
  # up to 440px and the login below 390px. The trial always stays in the bar.
  defp mobile_menu(assigns) do
    assigns =
      assign(assigns,
        locale: Gettext.get_locale(Firmowid.Gettext),
        languages: Locale.languages()
      )

    ~H"""
    <div class="lg:hidden">
      <button
        id="landing-menu-trigger"
        type="button"
        aria-haspopup="dialog"
        aria-expanded="false"
        aria-label={pgettext("main navigation", "Navigation menu")}
        phx-click={show_popover("landing-menu")}
        class="grid size-9 cursor-pointer place-content-center rounded-md text-[#0f0f0f] transition-colors duration-180 group-data-[theme=dark]/navbar:text-[#f5f1ea] hover:bg-black/6 group-data-[theme=dark]/navbar:hover:bg-white/12"
      >
        <Lucideicons.menu class="size-5" aria-hidden="true" />
      </button>
      <.popover
        id="landing-menu"
        reference_id="landing-menu-trigger"
        placement="bottom-end"
        aria-label={pgettext("main navigation", "Navigation menu")}
      >
        <div class="mt-4.25 flex w-51.5 flex-col gap-0.5 rounded-lg border border-black/8 bg-white p-1.5 font-landing text-base/6 font-medium text-black shadow-[0_0.5rem_0.75rem_rgb(0_0_0/0.1)] *:rounded-md *:p-3 *:hover:bg-[#f0f0f0]">
          <.link
            kind="unstyled"
            navigate={~p"/zaloguj"}
            class="min-[390px]:hidden"
            data-landing-cta="navbar_login"
          >
            {gettext("Log in")}
          </.link>
          <a href={~p"/ksef"}>KSeF</a>
          <a href={~p"/cennik"}>{gettext("Pricing")}</a>
          <a href={~p"/funkcje"}>{gettext("Features")}</a>
          <.form
            for={%{}}
            action={~p"/jezyk"}
            id="landing-menu-locale-switcher"
            aria-label={gettext("Language")}
            class="flex gap-0.5 p-0! hover:bg-transparent! min-[441px]:hidden"
          >
            <button
              :for={{code, name} <- @languages}
              type="submit"
              name="jezyk"
              value={code}
              lang={code}
              aria-label={name}
              aria-current={code == @locale && "true"}
              class="flex-1 cursor-pointer rounded-md py-3 hover:bg-[#f0f0f0] aria-current:bg-[#f0f0f0]"
            >
              {locale_code(code)}
            </button>
          </.form>
        </div>
      </.popover>
    </div>
    """
  end

  defp locale_switcher(assigns) do
    assigns =
      assign(assigns,
        locale: Gettext.get_locale(Firmowid.Gettext),
        languages: Locale.languages()
      )

    ~H"""
    <div class="flex max-[441px]:hidden">
      <button
        id="landing-locale-trigger"
        type="button"
        aria-haspopup="menu"
        aria-label={gettext("Language")}
        phx-click={show_popover("landing-locale-menu")}
        class="flex h-9 cursor-pointer items-center gap-1.5 rounded-md px-4 text-base/5 font-medium text-[#0f0f0f] transition-colors duration-180 group-data-[theme=dark]/navbar:text-[#f5f1ea] hover:bg-black/6 group-data-[theme=dark]/navbar:hover:bg-white/12 max-sm:gap-1 max-sm:px-1"
      >
        <img
          src={~p"/images/landing/icons/globe.svg"}
          alt=""
          width="18"
          height="18"
          class="size-4.5 group-data-[theme=dark]/navbar:hidden max-sm:hidden"
        />
        <img
          src={~p"/images/landing/icons/globe-inverse.svg"}
          alt=""
          width="18"
          height="18"
          class="hidden size-4.5 sm:group-data-[theme=dark]/navbar:block"
        />
        {locale_code(@locale)}
        <img
          src={~p"/images/landing/icons/chevron-down.svg"}
          alt=""
          width="14"
          height="14"
          class="size-3.5 group-data-[theme=dark]/navbar:hidden"
        />
        <img
          src={~p"/images/landing/icons/chevron-down-inverse.svg"}
          alt=""
          width="14"
          height="14"
          class="hidden size-3.5 group-data-[theme=dark]/navbar:block"
        />
      </button>
      <.popover id="landing-locale-menu" reference_id="landing-locale-trigger" placement="bottom-end">
        <.form
          for={%{}}
          action={~p"/jezyk"}
          id="landing-locale-switcher"
          role="menu"
          aria-label={gettext("Language")}
          class="mt-4.25 flex translate-x-2 flex-col gap-0.5 rounded-lg border border-black/8 bg-white p-1.5 font-landing shadow-[0_0.5rem_0.75rem_rgb(0_0_0/0.1)]"
        >
          <button
            :for={{code, name} <- @languages}
            type="submit"
            role="menuitem"
            name="jezyk"
            value={code}
            lang={code}
            aria-current={code == @locale && "true"}
            class="group/item flex w-51.5 cursor-pointer items-center justify-between gap-2.5 rounded-md px-3 py-2.25 text-left hover:bg-[#f0f0f0] aria-current:bg-[#f0f0f0]"
          >
            <span class="flex items-center gap-2.5 text-[15px]/[normal] text-black group-aria-current/item:font-medium">
              <img src={flag(code)} alt="" width="20" height="14" class={flag_styles()} />
              {name}
            </span>
            <span class="text-[13px]/[normal] text-[#737373]">{locale_code(code)}</span>
          </button>
        </.form>
      </.popover>
    </div>
    """
  end

  # Ukrainian is labelled with the country code UA, as in the flag, not the ISO 639 code.
  defp locale_code("uk"), do: "UA"
  defp locale_code(code), do: String.upcase(code)

  defp flag("pl"), do: ~p"/images/flags/pl.svg"
  defp flag("en"), do: ~p"/images/flags/gb.svg"
  defp flag("uk"), do: ~p"/images/flags/ua.svg"

  defp flag_styles, do: "h-3.5 w-5 rounded-[2px] object-cover shadow-[0_0_0_1px_rgb(15_15_15/0.15)]"

  @doc """
  Renders a public-page action with brush artwork.
  """
  @spec landing_button(map()) :: Rendered.t()
  attr :navigate, :string, default: nil
  attr :external, :string, default: nil

  attr :variant, :atom,
    values: [
      :black,
      :rust,
      :outline,
      :pricing_outline,
      :navbar_filled,
      :navbar_outline
    ],
    default: :black

  attr :class, :any, default: nil

  attr :rest, :global, include: ~w(target rel data-landing-cta data-landing-plan data-landing-billing-period)

  slot :inner_block, required: true

  def landing_button(assigns) do
    variant_class =
      case assigns.variant do
        :black ->
          "bg-[#0f0f0f] text-white [&:hover]:bg-rust-700"

        :rust ->
          "bg-rust-500 text-[#0f0f0f] [&:hover]:bg-rust-300"

        :outline ->
          "min-w-37.75 text-[#0f0f0f] hover:text-rust-700 before:h-[54px] before:w-[153px] before:bg-[url('/images/landing/frames/button-login.svg')] before:bg-auto before:bg-center before:bg-no-repeat lg:w-37.75 lg:px-5"

        :pricing_outline ->
          "min-w-0 self-center text-[#0f0f0f] hover:text-rust-700 before:h-[calc(100%+2px)] before:w-[calc(100%+2px)] before:bg-[url('/images/landing/frames/button-pricing.svg')] before:bg-size-[100%_100%] before:bg-center before:bg-no-repeat lg:w-full"

        :navbar_filled ->
          "h-9 min-h-9 w-27.25 bg-white text-[#0f0f0f] hover:bg-rust-700 hover:text-white hover:before:bg-rust-700 before:h-[38px] before:w-[110px] before:bg-grey-100 before:mask-[url('/images/landing/frames/nav-trial-dark.svg')] before:mask-size-auto before:mask-center before:mask-no-repeat group-data-[theme=dark]/navbar:hover:bg-rust-500 group-data-[theme=dark]/navbar:hover:before:bg-rust-500"

        :navbar_outline ->
          "h-9 min-h-9 w-29.75 text-[#0f0f0f] hover:text-rust-700 before:h-[38px] before:w-[120px] before:bg-white before:mask-[url('/images/landing/frames/nav-login.svg')] before:mask-size-auto before:mask-center before:mask-no-repeat group-data-[theme=dark]/navbar:text-[#f5f1ea] group-data-[theme=dark]/navbar:before:bg-grey-700 group-data-[theme=dark]/navbar:hover:text-rust-500"
      end

    assigns = assign(assigns, :variant_class, variant_class)

    ~H"""
    <.link
      kind="unstyled"
      navigate={@navigate}
      external={@external}
      class={[
        "relative isolate inline-flex items-center justify-center gap-2.5 text-center text-base/6 font-medium transition-colors duration-200 focus-visible:outline-2 focus-visible:outline-offset-4 disabled:pointer-events-none disabled:opacity-45 aria-disabled:pointer-events-none aria-disabled:opacity-45",
        if(@variant == :navbar_filled, do: "rounded-md", else: "rounded-sm"),
        if(@variant in [:outline, :pricing_outline, :navbar_filled, :navbar_outline],
          do:
            "before:pointer-events-none before:absolute before:top-1/2 before:left-1/2 before:-z-10 before:-translate-1/2 before:transition-colors before:duration-200"
        ),
        if(@variant in [:navbar_filled, :navbar_outline],
          do: "px-3 py-1.5",
          else: "min-h-13 px-8 py-3.5"
        ),
        if(@variant == :outline,
          do: "max-lg:before:w-[calc(100%+2px)] max-lg:before:bg-size-[100%_100%]"
        ),
        @variant_class,
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </.link>
    """
  end

  @doc """
  Renders the final CTA and the footer.

  The static pages in `priv/static/landing`, such as the home page, carry the same
  footer in their own HTML. A change here goes there too; `preview_test.exs`
  compares the links and texts of both.
  """
  @spec cta_footer(map()) :: Rendered.t()
  def cta_footer(assigns) do
    assigns =
      assigns
      |> assign(:legal_entity, @legal_entity)
      |> assign(:repository, @repository)

    ~H"""
    <section
      id="cta-footer"
      data-landing-dark-surface
      class="overflow-clip border-t border-[#f5f1ea]/20 bg-[#0f0f0f] text-[#f5f1ea] antialiased"
    >
      <div class="mx-auto w-[calc(100%-var(--spacing)*8)] max-w-285">
        <div class="relative py-20 min-[861px]:py-30">
          <p class="origin-left -rotate-4 font-hand text-[clamp(24px,2.8vw,32px)] leading-none text-[#d2936d]">
            {gettext("YOUR MOVE!")}
          </p>
          <h2 class="my-4 text-[clamp(32px,4.2vw,48px)] leading-[1.05] font-bold tracking-[-0.03em]">
            {gettext("Run your business")}<br />
            {gettext("with a lighter mind.")}
          </h2>
          <p class="mb-8 text-lg/tight text-[rgb(245_241_234/0.72)]">
            {gettext("See how much stays in your company.")}
          </p>

          <div class="flex flex-wrap gap-x-6 gap-y-4 *:min-h-16 *:px-11 *:text-h5/tight max-sm:*:w-full max-sm:*:px-4">
            <.link
              kind="unstyled"
              navigate={~p"/zarejestruj"}
              class="inline-flex items-center justify-center rounded-sm bg-[#d2936d] text-center font-medium text-[#0f0f0f] transition-colors duration-200 hover:bg-[#e9c3ac] focus-visible:outline-2 focus-visible:outline-offset-4"
              data-landing-cta="footer_register"
            >
              {pgettext("footer", "Create a free account")}
            </.link>
            <.link
              kind="unstyled"
              external="https://cal.com/franek-madej/firmowid"
              class="inline-flex items-center justify-center rounded-sm border-[1.5px] border-[#f5f1ea] text-center font-medium transition-colors duration-200 hover:text-[#d2936d] focus-visible:outline-2 focus-visible:outline-offset-4"
              data-landing-cta="footer_demo_booking"
              target="_blank"
              rel="noopener noreferrer"
            >
              {gettext("Book a 15-minute call")}
            </.link>
          </div>
          <p class="mt-4 text-sm/tight text-[rgb(245_241_234/0.72)]">
            {gettext("No card. Unlimited KSeF invoices, for 0 zł forever.")}
          </p>
          <img
            id="cta-footer-figurine"
            src={~p"/images/landing/figurine.webp"}
            alt=""
            loading="lazy"
            decoding="async"
            class="pointer-events-none mx-auto mt-10 -mb-10 block h-65 w-auto min-[961px]:absolute min-[961px]:right-0 min-[961px]:bottom-0 min-[961px]:m-0 min-[961px]:h-[88%]"
          />
        </div>

        <div
          id="footer-links"
          class="relative flex flex-col pt-10 pb-8 before:absolute before:top-0 before:left-1/2 before:w-screen before:-translate-x-1/2 before:border-t before:border-[#f5f1ea]/20 lg:grid lg:grid-cols-[minmax(0,1fr)_auto] lg:gap-x-17 lg:pt-26 lg:pb-10"
        >
          <div class="grid grid-cols-2 gap-x-6 gap-y-8 lg:col-2 lg:row-1 lg:grid-cols-[repeat(3,auto)] lg:gap-17">
            <div>
              <.footer_heading>{gettext("Product")}</.footer_heading>
              <.footer_link href={~p"/ksef"}>{gettext("Free KSeF invoices")}</.footer_link>
              <.footer_link href={~p"/funkcje"}>{gettext("Features")}</.footer_link>
              <.footer_link href={~p"/cennik"}>{gettext("Pricing")}</.footer_link>
            </div>
            <div>
              <.footer_heading>AI</.footer_heading>
              <.footer_link href={~p"/funkcje/chatgpt"}>{gettext("Firmowid in ChatGPT")}</.footer_link>
              <.footer_link href={~p"/funkcje/asystent"}>{gettext("AI assistant")}</.footer_link>
              <.footer_link href={~p"/funkcje/claude-chatgpt-mcp"}>{gettext("MCP for Claude")}</.footer_link>
            </div>
            <div>
              <.footer_heading>{gettext("Help")}</.footer_heading>
              <.footer_link href={~p"/kontakt"}>{gettext("Contact")}</.footer_link>
              <.footer_link href={~p"/o-nas"}>{gettext("About us")}</.footer_link>
              <.footer_link href={~p"/faq"}>{gettext("Questions and answers")}</.footer_link>
              <.footer_link href={~p"/pomoc"}>{gettext("Help")}</.footer_link>
              <.footer_link href={~p"/poradnik"}>{gettext("Guides")}</.footer_link>
              <.footer_link :if={Guides.news?()} href={~p"/blog"}>{gettext("What's new")}</.footer_link>
            </div>
          </div>

          <div class="order-1 mt-8 border-t border-[#f5f1ea]/20 pt-2 lg:order-0 lg:col-1 lg:row-1 lg:mt-0 lg:border-t-0 lg:pt-0">
            <span class="block font-logo text-h5/tight font-extrabold tracking-[-0.01em] lg:text-[24px]/[1.25]">
              Firmowid
            </span>
            <p class="mt-3 text-sm/normal text-[rgb(245_241_234/0.72)] lg:mt-1 lg:leading-5">
              {gettext("Invoices, bank transfers and working hours in one place.")}
              <br />{gettext("Built in Kraków. The code is open.")}
            </p>
          </div>

          <div class="order-2 mt-2 flex flex-col-reverse gap-2 text-xs/normal text-[rgb(245_241_234/0.72)] lg:col-span-full lg:row-2 lg:mt-8 lg:gap-4 lg:bg-[url('/images/landing/decorations/dark-separator.svg')] lg:bg-size-[100%_--spacing(0.5)] lg:bg-top lg:bg-no-repeat lg:pt-10">
            <p class="font-light">
              © {Date.utc_today().year} Firmowid · {@legal_entity.name}, {@legal_entity.address} · NIP {@legal_entity.nip} · KRS {@legal_entity.krs} · REGON {@legal_entity.regon} · {@legal_entity.registry_court} · kapitał zakładowy {@legal_entity.share_capital}
            </p>
            <div class="flex flex-wrap gap-x-4 gap-y-2 text-sm lg:text-xs [&>*:hover]:text-white">
              <a href={~p"/regulamin#top"}>{gettext("Terms of Service")}</a>
              <a href={~p"/polityka-prywatnosci#top"}>{pgettext(
                "footer-policy-link",
                "Privacy Policy"
              )}</a>
              <a :if={Integrations.published?()} href={~p"/integracje#top"}>{gettext(
                "Integrations and providers"
              )}</a>
              <a :if={Integrations.published?()} href={~p"/zasady-powierzenia#top"}>{DataProcessingTerms.title()}</a>
              <button type="button" data-cookie-settings class="cursor-pointer">
                {gettext("Cookie settings")}
              </button>
              <a href={@repository} target="_blank" rel="noopener noreferrer">GitHub</a>
              <a
                href="https://pl.linkedin.com/showcase/firmowid/"
                target="_blank"
                rel="noopener noreferrer"
              >
                LinkedIn
              </a>
              <a href="https://x.com/firmowid" target="_blank" rel="noopener noreferrer">
                Twitter
              </a>
            </div>
          </div>
        </div>
      </div>
    </section>
    """
  end

  slot :inner_block, required: true

  defp footer_heading(assigns) do
    ~H"""
    <p class="mb-4 text-xs/tight font-bold tracking-[0.08em] uppercase lg:mb-3">
      {render_slot(@inner_block)}
    </p>
    """
  end

  attr :href, :string, required: true
  slot :inner_block, required: true

  defp footer_link(assigns) do
    ~H"""
    <a
      href={@href}
      class="block py-1 text-base/5 text-[rgb(245_241_234/0.72)] lg:text-sm/4.5 [&:hover]:text-white"
    >{render_slot(@inner_block)}</a>
    """
  end
end
