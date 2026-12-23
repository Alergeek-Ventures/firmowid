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
          class="font-logo text-lg leading-[1.2] font-extrabold text-[#0f0f0f] transition-colors duration-180 group-data-[theme=dark]/navbar:text-[#f5f1ea] lg:text-2xl"
        >
          Firmowid
        </.link>

        <div class="flex items-center sm:gap-4">
          <div class="flex items-center gap-2">
            <a
              href={~p"/ksef"}
              class="hidden rounded-sm px-5 py-3.75 text-base/5 font-medium text-[#0f0f0f] transition-colors duration-180 group-data-[theme=dark]/navbar:text-[#f5f1ea] hover:text-rust-600 group-data-[theme=dark]/navbar:hover:text-rust-500 lg:block"
            >
              KSeF
            </a>
            <a
              href={~p"/cennik"}
              class="hidden rounded-sm px-5 py-3.75 text-base/5 font-medium text-[#0f0f0f] transition-colors duration-180 group-data-[theme=dark]/navbar:text-[#f5f1ea] hover:text-rust-600 group-data-[theme=dark]/navbar:hover:text-rust-500 lg:block"
            >
              {gettext("Pricing")}
            </a>
            <a
              href={~p"/funkcje"}
              class="hidden rounded-sm px-5 py-3.75 text-base/5 font-medium text-[#0f0f0f] transition-colors duration-180 group-data-[theme=dark]/navbar:text-[#f5f1ea] hover:text-rust-600 group-data-[theme=dark]/navbar:hover:text-rust-500 lg:block"
            >
              {gettext("Features")}
            </a>
            <a
              data-landing-cta="github"
              href={@repository}
              target="_blank"
              rel="noopener noreferrer"
              class="hidden rounded-sm px-5 py-3.75 text-base/5 font-medium text-[#0f0f0f] transition-colors duration-180 group-data-[theme=dark]/navbar:text-[#f5f1ea] hover:text-rust-600 group-data-[theme=dark]/navbar:hover:text-rust-500 lg:block"
            >
              GitHub
            </a>
            <.locale_switcher />
          </div>
          <div class="flex items-center sm:gap-4">
            <.landing_button
              navigate={~p"/zaloguj"}
              variant={:navbar_outline}
              class="max-[360px]:hidden max-sm:w-auto max-sm:px-1 max-sm:text-sm max-sm:whitespace-nowrap max-sm:before:hidden"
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
  # up to 410px and the login below 360px. The trial always stays in the bar.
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
            class="min-[360px]:hidden"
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
            class="flex gap-0.5 p-0! hover:bg-transparent! min-[411px]:hidden"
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
    <div class="flex max-[411px]:hidden">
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
      :outline_light,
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

        :outline_light ->
          "text-[#f5f1ea] hover:text-rust-500 before:h-[59px] before:w-[294px] before:bg-[url('/images/landing/frames/button-light.svg')] before:bg-auto before:bg-center before:bg-no-repeat hover:before:bg-[url('/images/landing/frames/button-light-hover.svg')]"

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
        if(@variant in [:outline, :pricing_outline, :outline_light, :navbar_filled, :navbar_outline],
          do:
            "before:pointer-events-none before:absolute before:top-1/2 before:left-1/2 before:-z-10 before:-translate-1/2 before:transition-colors before:duration-200"
        ),
        if(@variant in [:navbar_filled, :navbar_outline],
          do: "px-3 py-1.5",
          else: "min-h-13 px-8 py-3.5"
        ),
        if(@variant in [:outline, :outline_light],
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
      class="overflow-clip bg-grey-900 text-[#f5f1ea] lg:bg-[#0f0f0f]"
    >
      <div class="mx-auto w-[calc(100%-var(--spacing)*8)] max-w-284.75 lg:w-[calc(100%-var(--spacing)*16)]">
        <div class="flex flex-col gap-12 pt-18 pb-24 text-left lg:flex-row lg:items-start lg:gap-12 lg:pt-26 lg:pb-18 xl:gap-29.5">
          <div class="order-1 mx-auto w-60 lg:order-0 lg:m-0 lg:w-85 lg:shrink-0 lg:grow-0 lg:basis-85 [&_img]:block [&_img]:h-auto [&_img]:w-full lg:[&_img]:h-138 lg:[&_img]:w-full lg:[&_img]:object-cover lg:[&_img]:object-center">
            <img
              id="cta-footer-figurine"
              src={~p"/images/figurine.png"}
              alt={gettext("Firmowid character holding a tablet")}
              width="905"
              height="1280"
              loading="lazy"
              decoding="async"
              data-image-reveal
              phx-hook="ImageLoadReveal"
            />
          </div>

          <div class="flex flex-col lg:flex-1 lg:pt-0">
            <p class="mb-5 font-['Nothing_You_Could_Do',cursive] text-3xl leading-none text-rust-500 lg:mb-4 lg:text-[2rem] lg:leading-normal">
              {gettext("YOUR MOVE!")}
            </p>
            <h2 class="text-[3rem] leading-[.96] font-bold tracking-[-0.03em] lg:order-0 lg:max-w-170 lg:text-[4rem] lg:leading-[57px] lg:tracking-[-1px]">
              {gettext("Run your business")}<br />
              {gettext("with a lighter mind.")}
            </h2>
            <p class="mt-4 max-w-140 text-h5/6.75 text-grey-200 lg:max-w-170">
              {gettext(
                "Start with the free plan. No card. No commitment. If the software is not for you, delete your account with one click."
              )}
            </p>

            <div class="mt-10 flex flex-col gap-4 *:min-h-14.5 *:text-lg lg:mt-8 lg:max-w-155 lg:flex-row lg:gap-8 lg:*:min-h-14.25 lg:*:min-w-0 lg:*:flex-1 lg:*:px-3">
              <.landing_button
                navigate={~p"/zarejestruj"}
                variant={:rust}
                data-landing-cta="footer_register"
              >
                {gettext("Start for free")}
              </.landing_button>
              <.landing_button
                external="https://cal.com/franek-madej/firmowid"
                variant={:outline_light}
                data-landing-cta="footer_demo_booking"
                target="_blank"
                rel="noopener noreferrer"
              >
                {gettext("Book a 15-minute call")}
              </.landing_button>
            </div>
          </div>
        </div>

        <div class="relative pt-10 pb-8 before:absolute before:top-0 before:left-1/2 before:w-screen before:-translate-x-1/2 before:border-t before:border-[#f5f1ea]/20 lg:grid lg:grid-cols-[minmax(0,1fr)_auto] lg:items-start lg:gap-x-17 lg:pt-25.5 lg:pb-10">
          <div class="grid grid-cols-2 gap-6 lg:col-2 lg:row-1 lg:gap-17">
            <div>
              <p class="mb-4 text-xs font-bold tracking-[0.08em] uppercase lg:mb-3">
                {gettext("Product")}
              </p>
              <a
                href={~p"/funkcje"}
                class="block py-1 text-base text-[rgb(245_241_234/0.75)] lg:text-sm/4.5 [&:hover]:text-white"
              >{gettext("Features")}</a>
              <a
                href={~p"/ksef"}
                class="block py-1 text-base text-[rgb(245_241_234/0.75)] lg:text-sm/4.5 [&:hover]:text-white"
              >KSeF</a>
              <a
                href={~p"/cennik"}
                class="block py-1 text-base text-[rgb(245_241_234/0.75)] lg:text-sm/4.5 [&:hover]:text-white"
              >{gettext("Pricing")}</a>
              <a
                href={~p"/faq"}
                class="block py-1 text-base text-[rgb(245_241_234/0.75)] lg:text-sm/4.5 [&:hover]:text-white"
              >{gettext("Questions and answers")}</a>
              <a
                href={~p"/poradnik"}
                class="block py-1 text-base text-[rgb(245_241_234/0.75)] lg:text-sm/4.5 [&:hover]:text-white"
              >{gettext("Guides")}</a>
              <a
                href={~p"/pomoc"}
                class="block py-1 text-base text-[rgb(245_241_234/0.75)] lg:text-sm/4.5 [&:hover]:text-white"
              >{gettext("Help")}</a>
              <a
                href={~p"/open-source"}
                class="block py-1 text-base text-[rgb(245_241_234/0.75)] lg:text-sm/4.5 [&:hover]:text-white"
              >{gettext("Source code")}</a>
            </div>
            <div>
              <p class="mb-4 text-xs font-bold tracking-[0.08em] uppercase lg:mb-3">
                {gettext("Company")}
              </p>
              <a
                href={~p"/o-nas"}
                class="block py-1 text-base text-[rgb(245_241_234/0.75)] lg:text-sm/4.5 [&:hover]:text-white"
              >
                {gettext("About us")}
              </a>
              <a
                href={~p"/kontakt"}
                class="block py-1 text-base text-[rgb(245_241_234/0.75)] lg:text-sm/4.5 [&:hover]:text-white"
              >
                {gettext("Contact")}
              </a>
              <.link
                kind="unstyled"
                redirect={~p"/regulamin#top"}
                class="block py-1 text-base text-[rgb(245_241_234/0.75)] lg:text-sm/4.5 [&:hover]:text-white"
              >
                {gettext("Terms of Service")}
              </.link>
              <.link
                kind="unstyled"
                redirect={~p"/polityka-prywatnosci#top"}
                class="block py-1 text-base text-[rgb(245_241_234/0.75)] lg:text-sm/4.5 [&:hover]:text-white"
              >
                {pgettext("footer-policy-link", "Privacy Policy")}
              </.link>
              <.link
                :if={Integrations.published?()}
                kind="unstyled"
                redirect={~p"/integracje#top"}
                class="block py-1 text-base text-[rgb(245_241_234/0.75)] lg:text-sm/4.5 [&:hover]:text-white"
              >
                {gettext("Integrations and providers")}
              </.link>
              <.link
                :if={Integrations.published?()}
                kind="unstyled"
                redirect={~p"/zasady-powierzenia#top"}
                class="block py-1 text-base text-[rgb(245_241_234/0.75)] lg:text-sm/4.5 [&:hover]:text-white"
              >
                {DataProcessingTerms.title()}
              </.link>
              <button
                type="button"
                data-cookie-settings
                class="block cursor-pointer py-1 text-left text-base text-[rgb(245_241_234/0.75)] lg:text-sm/4.5 [&:hover]:text-white"
              >
                {gettext("Cookie settings")}
              </button>
            </div>
          </div>

          <div class="order-1 mt-8 border-t border-[#f5f1ea]/20 pt-2 lg:order-0 lg:col-1 lg:row-1 lg:mt-0 lg:border-t-0 lg:pt-0">
            <p class="font-logo text-lg font-bold lg:text-[22px]">Firmowid</p>
            <p class="mt-3 text-sm/normal text-[rgb(245_241_234/0.6)] lg:mt-1 lg:leading-5">
              {gettext("Invoicing, banking, and working hours.")}
              <br />{gettext("Built by entrepreneurs for entrepreneurs.")}
            </p>
          </div>

          <div class="mt-2 flex flex-col-reverse gap-2 text-caps-sm/[1.6] text-[rgb(245_241_234/0.6)] lg:col-span-full lg:row-2 lg:mt-8 lg:flex-row lg:items-center lg:justify-between lg:gap-8 lg:bg-[url('/images/landing/decorations/dark-separator.svg')] lg:bg-size-[100%_--spacing(0.5)] lg:bg-top lg:bg-no-repeat lg:pt-10 lg:text-xs">
            <p class="font-light">
              © {Date.utc_today().year} Firmowid · {@legal_entity.name}, {@legal_entity.address} · NIP {@legal_entity.nip} · KRS {@legal_entity.krs} · REGON {@legal_entity.regon} · {@legal_entity.registry_court} · kapitał zakładowy {@legal_entity.share_capital}
            </p>
            <div class="flex gap-4.5 text-sm lg:text-xs">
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
end
