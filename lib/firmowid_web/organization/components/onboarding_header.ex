defmodule FirmowidWeb.Organization.Components.OnboardingHeader do
  @moduledoc """
  Header of the onboarding pages, which hide the app navigation: the way back to
  the previous step (the wordmark on a step without one), the progress through
  the steps, and the way out, into the app for a member and logging out for
  anyone else.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.ClientLogo, only: [client_logo: 1]
  import Phoenix.Component, except: [link: 1]

  alias Phoenix.LiveView.Rendered

  @step_count 5

  @doc "Renders the header. `exit_path` leads a member into the app; without it the user can log out."
  @spec onboarding_header(map()) :: Rendered.t()
  attr :exit_path, :string, default: nil

  attr :back, :any,
    default: nil,
    doc:
      "the previous step, a path patched to on the same page or `{:navigate, path}` on another; the wordmark stands in its place without it"

  attr :step, :any,
    default: nil,
    doc: "the step number, `:done` once every step is behind, or nil for no progress"

  attr :connecting_client, :map,
    default: nil,
    doc: "the AI client the person returns to after the last step, named with its logo beside the progress"

  def onboarding_header(assigns) do
    assigns = assign(assigns, :step_count, @step_count)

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
      }

      @media (min-width: 64rem) {
        :root {
          --onboarding-header-h: 105px;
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
      <div class="mx-auto flex w-full max-w-[1440px] flex-col px-1 sm:px-4 lg:h-[105px] lg:justify-center lg:px-40 lg:py-0">
        <div class="flex h-12 w-full items-center justify-between gap-2 lg:h-[41px] lg:gap-3">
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
          <%!-- A phone keeps the chevron's slot empty, so the progress stays where it is. --%>
          <span :if={is_nil(@back)} class="size-12 shrink-0 lg:hidden"></span>
          <span class="hidden font-logo text-[24px] leading-none font-extrabold tracking-[-0.6px] text-grey-900 sm:w-[124px] sm:text-[1.6875rem]/[2.53125rem] sm:font-bold sm:tracking-[-0.68px] lg:inline">
            Firmowid
          </span>

          <p
            :if={@step}
            class="flex flex-1 items-center gap-1 text-sm text-grey-600 lg:flex-none lg:gap-2 lg:justify-self-center"
          >
            <span
              class="flex min-w-0 flex-1 items-center gap-1 lg:flex-none lg:gap-2"
              aria-hidden="true"
            >
              <span
                :for={number <- 1..@step_count}
                class={[
                  "h-1 flex-1 rounded-full lg:h-2 lg:w-10 lg:flex-none",
                  if(@step == :done or number <= @step, do: "bg-black", else: "bg-grey-200")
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
          <div class="shrink-0">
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
                class="flex"
                action={~p"/wyloguj"}
                method="delete"
                data-posthog-reset-on-submit="true"
              >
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
                    class="flex size-[18px] items-center justify-center rounded text-grey-900 transition-opacity hover:opacity-60 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-(--focus-ring) max-lg:size-12"
                  >
                    <Lucideicons.log_out class="size-[18px]" aria-hidden="true" />
                  </.button>
                </.tooltip>
              </.form>
            <% end %>
          </div>
        </div>

        <%!-- Narrower, where it ends takes a row of its own under the header, so it neither
             crowds the bars nor pushes the page wider than the screen. --%>
        <p
          :if={@connecting_client && @step not in [nil, :done]}
          class="mt-2 flex items-center justify-center gap-1.5 text-center text-xs text-grey-600 sm:text-sm md:hidden"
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

      <%!-- 1px of flow above the header, pulled back by its negative margin: the observer sees
      the top edge of the page leave without the layout moving. --%>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".ScrolledHeader">
        export default {
          mounted() {
            this.edge = this.el.querySelector("[data-role='scroll-edge']");

            // The top edge of the page, watched instead of the scroll position: the sentinel
            // leaves the viewport with the first scrolled pixel, without the layout moving.
            this.sentinel = document.createElement("div");
            this.sentinel.setAttribute("aria-hidden", "true");
            this.sentinel.style.cssText = "height:1px;margin-bottom:-1px;pointer-events:none;";
            this.el.parentElement.insertBefore(this.sentinel, this.el);
            this.observer = new IntersectionObserver(([entry]) => {
              this.edge.classList.toggle("opacity-100", !entry.isIntersecting);
              this.edge.classList.toggle("opacity-0", entry.isIntersecting);
            });
            this.observer.observe(this.sentinel);

            this.syncHeight();
            this.sizing = new ResizeObserver(() => this.syncHeight());
            this.sizing.observe(this.el);
          },
          syncHeight() {
            const height = Math.round(this.el.getBoundingClientRect().height);
            document.documentElement.style.setProperty("--onboarding-header-h", `${height}px`);
          },
          disconnected() {
            this.observer?.disconnect();
            this.sizing?.disconnect();
            document.documentElement.style.removeProperty("--onboarding-header-h");
          },
          reconnected() {
            this.observer.observe(this.sentinel);
            this.sizing.observe(this.el);
            this.syncHeight();
          },
        };
      </script>
    </header>
    """
  end

  defp back_link({:navigate, path}), do: %{navigate: path}
  defp back_link(path), do: %{patch: path}
end
