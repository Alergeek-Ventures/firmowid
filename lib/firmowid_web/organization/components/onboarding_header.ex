defmodule FirmowidWeb.Organization.Components.OnboardingHeader do
  @moduledoc """
  Header of the onboarding pages, which hide the app navigation: the way back to
  the previous step (the wordmark on a step without one), the progress through
  the steps, and the way out, into the app for a member and logging out for
  anyone else.

  The wordmark always stands on the left where there is nothing to go back to;
  below 1024px a step's back chevron takes that place, from 1024px the wordmark
  stands beside it.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.ClientLogo, only: [client_logo: 1]
  import Phoenix.Component, except: [link: 1]

  alias Phoenix.LiveView.Rendered

  @default_step_count 5

  @doc "Renders the header. `exit_path` leads a member into the app; without it the user can log out."
  @spec onboarding_header(map()) :: Rendered.t()
  attr :exit_path, :string, default: nil

  attr :account, :atom,
    default: nil,
    values: [nil, :guest, :none],
    doc:
      "the sign-up flow's visitor: `:guest` offers `login_path` where the exit would be, `:none` offers nothing; without it the exit or the logout"

  attr :login_path, :string, default: nil

  attr :account_email, :string,
    default: nil,
    doc: "the signed-in account's address, set beside the logout; below 640px only a screen reader reads it"

  attr :home, :boolean,
    default: false,
    doc: "whether the wordmark leads to the home page of the site (the sign-up flow); the old first steps keep it plain"

  attr :centered, :boolean,
    default: false,
    doc:
      "from the desktop, keeps the progress in the middle of the page whatever stands on either side (the sign-up flow); without it the progress stands between the two sides"

  attr :back, :any,
    default: nil,
    doc:
      "the previous step, a path patched to on the same page or `{:navigate, path}` on another; below 1024px it takes the wordmark's place on the left, and the wordmark stands there without it"

  attr :step, :any,
    default: nil,
    doc: "the step number, `:done` once every step is behind, or nil for no progress"

  attr :step_count, :integer,
    default: @default_step_count,
    doc: "how many steps the flow has: the old first steps have five, the sign-up flow four"

  attr :connecting_client, :map,
    default: nil,
    doc: "the AI client the person returns to after the last step, named with its logo beside the progress"

  def onboarding_header(assigns) do
    ~H"""
    <%!-- The wordmark is set in Lexend, which the app layout does not preload; hint it
    here so the browser fetches it together with the page instead of late. --%>
    <link
      rel="preload"
      as="font"
      type="font/woff2"
      href={~p"/fonts/lexend-latin.woff2"}
      crossorigin
    />
    <%!-- The card beside the form sticks below the header, so its height lives in one place.
    These are the Figma values (48 on a phone, 105 from the desktop); the hook refreshes the
    variable once the header sets a client on a row of its own and grows. --%>
    <style>
      :root {
        --onboarding-header-h: 48px;
        /* The side margin the header and the page content below it share, so the wordmark
           and the way out line up with the title and the card at every width. From the desktop
           it grows with the window: 64px beside the content at 1024, the Figma 160px at 1440. */
        --onboarding-gutter-left: 16px;
        --onboarding-gutter-right: 16px;
      }

      @media (min-width: 64rem) {
        :root {
          --onboarding-header-h: 105px;
          --onboarding-gutter-left: clamp(64px, calc(64px + (100vw - 1024px) * 0.2308), 160px);
          --onboarding-gutter-right: clamp(64px, calc(64px + (100vw - 1024px) * 0.2308), 160px);
          /* Figma sets 116px between the form and the card at 1440; it narrows with the window
             instead of collapsing, so the two columns never squeeze against each other. */
          --onboarding-column-gap: clamp(40px, 8.0556vw, 116px);
        }
      }

      /* A 1440 window keeps the Figma frame: 160px left of the content, 120px right of the card. */
      @media (min-width: 90rem) {
        :root {
          --onboarding-gutter-left: 160px;
          --onboarding-gutter-right: 120px;
        }
      }
    </style>
    <%!-- Stays at the top while the step below it scrolls, on the page background and
    across the whole window; the hairline under it appears only once something scrolls away. --%>
    <header
      id="onboarding-header"
      phx-hook=".ScrolledHeader"
      class="sticky top-0 z-20 w-full bg-grey-100"
    >
      <div class={
        [
          "mx-auto flex w-full max-w-[1440px] flex-col px-1 sm:px-4 lg:h-[105px] lg:justify-center lg:py-0 lg:pr-(--onboarding-gutter-right) lg:pl-(--onboarding-gutter-left)",
          # the same margin on both sides, so the progress is in the middle of the page, as in Figma
          @centered && "lg:pr-(--onboarding-gutter-left)!",
          # The phone header of the sign-up flow (Figma "Onboarding / Nagłówek – mobile"): 4px from the
          # top and the sides, the same up to the desktop.
          @centered && "max-lg:px-1! max-lg:pt-1"
        ]
      }>
        <div class={[
          "flex h-12 w-full items-center justify-between gap-2 lg:h-[41px] lg:gap-3",
          @centered && "lg:grid lg:grid-cols-[minmax(0,1fr)_auto_minmax(0,1fr)]"
        ]}>
          <%!-- A phone trades the wordmark for the way back; from the desktop the wordmark always
          stands on the left and the way back sits above the title, in the page. --%>
          <.link
            :if={@back}
            id="onboarding-header-back"
            kind="unstyled"
            {back_link(@back)}
            aria-label={gettext("Back")}
            class="group flex size-12 shrink-0 items-center justify-center rounded text-grey-700 transition-colors hover:text-grey-900 focus-visible:outline-2 focus-visible:outline-(--focus-ring) lg:hidden"
          >
            <Lucideicons.chevron_left class="size-5" aria-hidden="true" />
          </.link>
          <%!-- Where there is nothing to go back to, the wordmark stands in the chevron's
          place at every width; its own margin below 1024px lines it up with the page content. --%>
          <%!-- The phone header of the sign-up flow has three places of 48px, as in Figma: the arrow, the
          progress and the way out. The arrow takes the wordmark's place: it goes back to the previous step,
          and where the desktop has no way back it leads to the home page, so the progress is the same
          width and in the same place on every screen. --%>
          <.link
            :if={@centered && !@back}
            id="onboarding-header-home"
            kind="unstyled"
            redirect={~p"/"}
            aria-label={pgettext("registration", "Firmowid - home page")}
            class="group flex size-12 shrink-0 items-center justify-center rounded text-grey-700 transition-colors hover:text-grey-900 focus-visible:outline-2 focus-visible:outline-(--focus-ring) lg:hidden"
          >
            <Lucideicons.chevron_left class="size-5" aria-hidden="true" />
          </.link>
          <.wordmark home={@home} back={@back} centered={@centered} />

          <p
            :if={@step}
            class="flex flex-1 items-center gap-1 text-sm text-grey-600 lg:flex-none lg:gap-2"
          >
            <span
              class="flex min-w-0 flex-1 items-center gap-1 lg:flex-none lg:gap-2"
              aria-hidden="true"
            >
              <span
                :for={number <- 1..@step_count}
                class={[
                  "h-1 flex-1 rounded-full lg:h-2 lg:w-10 lg:flex-none",
                  if(@step == :done or number <= @step,
                    do: ["bg-black", @centered && "max-lg:bg-grey-900"],
                    else: "bg-grey-200"
                  )
                ]}
              ></span>
            </span>
            <%= cond do %>
              <% @step == :done -> %>
              <% @connecting_client -> %>
                <span class="ms-1 flex items-center gap-2 max-lg:sr-only">
                  <.client_logo app={@connecting_client.app} class="size-5 rounded-md p-1" />
                  {gettext("Step %{number} of %{total}, then back to %{client}",
                    number: @step,
                    total: @step_count,
                    client: @connecting_client.name
                  )}
                </span>
              <% true -> %>
                <span class="sr-only">
                  {gettext("Step %{number} of %{total}", number: @step, total: @step_count)}
                </span>
            <% end %>
          </p>
          <div class={[
            "shrink-0",
            @centered &&
              "max-lg:min-w-12 max-sm:size-12 lg:col-start-3 lg:flex lg:min-w-0 lg:justify-end"
          ]}>
            <%= cond do %>
              <% @account == :none -> %>
              <% @account == :guest -> %>
                <.link
                  :if={@centered}
                  kind="unstyled"
                  navigate={@login_path}
                  aria-label={pgettext("registration", "Log in")}
                  class="flex size-12 items-center justify-center rounded text-grey-900 transition-opacity hover:opacity-60 focus-visible:outline-2 focus-visible:outline-(--focus-ring) lg:hidden"
                >
                  <Lucideicons.log_in class="size-[18px]" aria-hidden="true" />
                </.link>
                <p class={[
                  "flex items-center gap-1 text-sm text-grey-600",
                  @centered && "max-lg:hidden"
                ]}>
                  <span class="max-sm:sr-only">
                    {pgettext("registration", "Already have an account?")}
                  </span>
                  <.link
                    kind="text"
                    size="small"
                    navigate={@login_path}
                    class="max-sm:min-h-12 max-sm:min-w-12 max-sm:px-2"
                  >
                    {pgettext("registration", "Log in")}
                  </.link>
                </p>
              <% true -> %>
                <%= if @exit_path do %>
                  <.link
                    kind="unstyled"
                    navigate={@exit_path}
                    class="text-sm text-grey-900 underline underline-offset-4 max-sm:inline-flex max-sm:h-10.5 max-sm:items-center max-sm:rounded max-sm:border max-sm:border-grey-200 max-sm:bg-white max-sm:px-3 max-sm:font-medium max-sm:no-underline"
                  >
                    {gettext("Go to Firmowid")}
                  </.link>
                <% else %>
                  <.form
                    for={%{}}
                    id="organization-logout-form"
                    class={[
                      "flex",
                      @account_email && "min-w-0 items-center gap-2 max-lg:justify-end"
                    ]}
                    action={~p"/wyloguj"}
                    method="delete"
                    data-posthog-reset-on-submit="true"
                  >
                    <%!-- One line, cut with an ellipsis at 360px; a phone keeps only the icon. --%>
                    <span
                      :if={@account_email}
                      id="onboarding-account-email"
                      class="max-w-[360px] min-w-0 truncate text-sm/normal text-grey-600 max-sm:sr-only"
                    >
                      {@account_email}
                    </span>
                    <.tooltip
                      id="organization-logout-tooltip"
                      title={pgettext("organization onboarding", "Log out")}
                      text={gettext("You will come back here after logging in again.")}
                      placement="bottom"
                    >
                      <.button
                        variant="unstyled"
                        type="submit"
                        aria-label={pgettext("organization onboarding", "Log out")}
                        class={[
                          "flex items-center justify-center rounded focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-(--focus-ring) max-lg:size-12",
                          @account_email &&
                            "relative size-4.5 text-grey-600 transition-colors after:absolute after:-inset-0.75 after:content-[''] hover:text-grey-900 max-lg:after:hidden",
                          !@account_email &&
                            "size-6 text-grey-900 transition-opacity hover:opacity-60"
                        ]}
                      >
                        <Lucideicons.log_out class="size-[18px]" aria-hidden="true" />
                      </.button>
                    </.tooltip>
                  </.form>
                <% end %>
            <% end %>
          </div>
        </div>

        <%!-- Narrower, where it ends takes a row of its own under the header, so it neither
             crowds the bars nor pushes the page wider than the screen. --%>
        <p
          :if={@connecting_client && @step not in [nil, :done]}
          class="mt-2 flex items-center justify-center gap-1.5 text-center text-xs text-grey-600 sm:text-sm lg:hidden"
          aria-hidden="true"
        >
          <.client_logo
            app={@connecting_client.app}
            class="size-4 rounded p-0.5 sm:size-5 sm:rounded-md sm:p-1"
          />
          {gettext("At the end you return to %{client}", client: @connecting_client.name)}
        </p>
      </div>

      <%!-- Hidden at the top of the page, like the Figma frame; fades in with the first scrolled pixel. --%>
      <div
        data-role="scroll-edge"
        aria-hidden="true"
        class="pointer-events-none absolute inset-x-0 bottom-0 h-px bg-grey-200 opacity-0 transition-opacity duration-150 ease-out motion-reduce:transition-none"
      >
      </div>

      <%!-- The page scrolls, not a marker node: a marker placed here would be dropped by the next
      LiveView patch, and the hairline would stay hidden from then on. --%>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".ScrolledHeader">
        export default {
          mounted() {
            this.edge = this.el.querySelector("[data-role='scroll-edge']");
            this.onScroll = () => {
              const scrolled = window.scrollY > 0;
              this.edge.classList.toggle("opacity-100", scrolled);
              this.edge.classList.toggle("opacity-0", !scrolled);
            };
            window.addEventListener("scroll", this.onScroll, { passive: true });
            this.onScroll();

            this.syncHeight();
            this.sizing = new ResizeObserver(() => this.syncHeight());
            this.sizing.observe(this.el);
          },
          syncHeight() {
            const height = Math.round(this.el.getBoundingClientRect().height);
            document.documentElement.style.setProperty("--onboarding-header-h", `${height}px`);
          },
          destroyed() {
            window.removeEventListener("scroll", this.onScroll);
            this.sizing?.disconnect();
            document.documentElement.style.removeProperty("--onboarding-header-h");
          },
        };
      </script>
    </header>
    """
  end

  defp back_link({:navigate, path}), do: %{navigate: path}
  defp back_link(path), do: %{patch: path}

  attr :home, :boolean, required: true
  attr :back, :any, default: nil
  attr :centered, :boolean, default: false

  defp wordmark(assigns) do
    ~H"""
    <%= if @home do %>
      <.link
        id="onboarding-home"
        kind="unstyled"
        redirect={~p"/"}
        aria-label={pgettext("registration", "Firmowid - home page")}
        class={[
          "rounded font-logo text-[24px] leading-none font-extrabold tracking-[-0.6px] text-grey-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black max-lg:ms-3 sm:w-[124px] sm:text-[1.6875rem]/[2.53125rem] sm:font-bold sm:tracking-[-0.68px]",
          if(@back || @centered, do: "hidden lg:inline", else: "inline")
        ]}
      >
        Firmowid
      </.link>
    <% else %>
      <span class={[
        "font-logo text-[24px] leading-none font-extrabold tracking-[-0.6px] text-grey-900 max-lg:ms-3 sm:w-[124px] sm:text-[1.6875rem]/[2.53125rem] sm:font-bold sm:tracking-[-0.68px]",
        if(@back, do: "hidden lg:inline", else: "inline")
      ]}>
        Firmowid
      </span>
    <% end %>
    """
  end
end
