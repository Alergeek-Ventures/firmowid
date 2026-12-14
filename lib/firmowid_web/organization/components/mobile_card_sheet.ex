defmodule FirmowidWeb.Organization.Components.MobileCardSheet do
  @moduledoc """
  The company card as a bottom sheet on phones and tablets: a peek with the
  company's name and the step's main action, which opens into the card's data
  and the stamps collected so far.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button

  import FirmowidWeb.Organization.Components.CompanyCard,
    only: [stamp: 1, done_stamp: 1, stamp_slot: 1]

  alias FirmowidWeb.Organization.Components.CompanyCard
  alias Phoenix.LiveView.Rendered

  @doc """
  Renders the sheet. `stamps` are maps with `:kind` (`:billing`, `:ksef` or
  `:bank`), `:state` (`:waiting`, `:preview` or `:done`), `:label`, `:hint` and
  `:rotate`; `register` marks data that came from the register. The `:action`
  slot holds the step's main action and is rendered in the peek and again at the
  bottom of the open sheet, with an id suffix.
  """
  @spec mobile_card_sheet(map()) :: Rendered.t()
  attr :id, :string, default: "mobile-card-sheet"
  attr :name, :string, default: nil
  attr :rows, :list, default: []
  attr :register, :boolean, default: false
  attr :edit, :string, default: nil, doc: "the event that starts correcting register data"

  attr :stamps, :list, default: []

  slot :action

  def mobile_card_sheet(assigns) do
    assigns =
      assigns
      |> assign(:split, CompanyCard.split_name(assigns.name))
      |> assign(:collected, Enum.count(assigns.stamps, &(&1.state == :done)))

    ~H"""
    <div
      id={@id}
      phx-hook=".CardSheet"
      data-collected={@collected}
      class="fixed inset-x-0 z-30 lg:hidden"
      style="bottom: var(--cookie-banner-h, 0px)"
    >
      <div
        data-role="overlay"
        aria-hidden="true"
        class="pointer-events-none fixed inset-0 z-10 bg-black/40 opacity-0 transition-opacity duration-300 ease-out motion-reduce:transition-none"
      >
      </div>

      <%!-- Closed: the handle, the company's name and the step's action. --%>
      <div
        data-role="closed"
        class="relative z-0 flex flex-col items-center gap-4 rounded-t bg-white px-4 pt-2 pb-8 shadow-[0_-4px_24px_rgba(0,0,0,0.12)]"
      >
        <div class="h-1 w-8 shrink-0 rounded bg-[#D9D9D9]"></div>
        <div class="mx-auto flex w-full max-w-[640px] items-center justify-between gap-3">
          <div class="flex min-w-0 flex-col gap-0.5">
            <p class="truncate text-base/[21px] font-semibold text-grey-900">
              {@name || gettext("Your company")}
            </p>
            <p class="truncate text-xs/[16px] text-[#737373]">{peek_meta(@collected, @stamps)}</p>
          </div>
          <.button
            variant="unstyled"
            type="button"
            data-role="toggle"
            aria-expanded="false"
            aria-controls={@id <> "-panel"}
            class="shrink-0 rounded text-sm text-grey-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-grey-900"
          >
            {gettext("Show the card")}
          </.button>
        </div>
        <div class="flex w-full max-w-[640px] flex-col">
          {render_slot(@action, "-peek")}
        </div>
      </div>

      <%!-- Open: the full card, over the dimmed page. --%>
      <section
        id={@id <> "-panel"}
        data-role="panel"
        role="dialog"
        aria-modal="true"
        aria-label={gettext("Company card")}
        inert
        style="bottom: var(--cookie-banner-h, 0px)"
        class="fixed inset-x-0 z-20 flex max-h-[calc(88vh-var(--cookie-banner-h,0px))] translate-y-full flex-col items-center gap-4 overflow-y-auto overscroll-contain rounded-t bg-white px-4 pt-2 pb-8 shadow-[0_-4px_24px_rgba(0,0,0,0.12)] transition-transform duration-300 ease-out motion-reduce:transition-none"
      >
        <div class="h-1 w-8 shrink-0 rounded bg-[#D9D9D9]"></div>

        <div class="mx-auto flex w-full max-w-[640px] items-start justify-between gap-3">
          <div class="flex min-w-0 flex-col gap-1">
            <h2
              tabindex="-1"
              data-role="sheet-title"
              class="flex flex-wrap items-baseline gap-2 text-[24px]/[31px] font-semibold text-grey-900 focus:outline-none"
            >
              <span>{@split.base_name || gettext("Your company")}</span>
              <span :if={@split.legal_form} class="text-sm font-normal text-[#737373]">
                {@split.legal_form}
              </span>
            </h2>
            <p :if={@register} class="text-xs text-[#737373]">
              {gettext("Data from the register")}
            </p>
          </div>
          <.button
            variant="unstyled"
            type="button"
            data-role="toggle"
            aria-expanded="true"
            aria-controls={@id <> "-panel"}
            class="shrink-0 rounded text-sm text-grey-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-grey-900"
          >
            {gettext("Collapse")}
          </.button>
        </div>

        <dl :if={@rows != []} class="mx-auto flex w-full max-w-[640px] flex-col text-sm/[18px]">
          <div
            :for={{row, index} <- Enum.with_index(@rows)}
            class="flex items-start justify-between gap-4 border-b border-grey-100 py-3 last:border-b-0"
          >
            <dt class="shrink-0 text-grey-600">{row.label}</dt>
            <%!-- A row still waiting for its value shows the blank bar of the card. --%>
            <dd class="grid min-w-0 justify-items-end text-right wrap-break-word text-grey-900">
              <%!-- Data from the register carries the same highlighter as on the card. --%>
              <span
                :if={row.value}
                class={[
                  row[:fresh] &&
                    "bg-[linear-gradient(transparent_60%,var(--color-moss-200)_60%)] box-decoration-clone bg-no-repeat motion-safe:animate-marker"
                ]}
                style={row[:fresh] && "animation-delay: #{150 + index * 90}ms"}
              >
                {row.value}
              </span>
              <span
                :if={is_nil(row.value)}
                class="mt-2 h-2.5 w-24 rounded-full bg-grey-100"
                aria-hidden="true"
              ></span>
            </dd>
          </div>
        </dl>

        <.button
          :if={@edit}
          variant="unstyled"
          type="button"
          data-role="edit"
          phx-click={@edit}
          class="mx-auto flex w-full max-w-[640px] items-center gap-1.5 text-left text-sm text-[#737373]"
        >
          <span>{gettext("Something is wrong?")}</span>
          <span class="font-medium text-grey-700">{gettext("Fix the data")}</span>
        </.button>

        <div :if={@stamps != []} class="mx-auto flex w-full max-w-[640px] flex-col gap-3 py-2">
          <div class="flex w-full items-start justify-between text-sm">
            <p class="font-semibold text-grey-900">{gettext("Stamps to collect")}</p>
            <p data-role="count" class="text-[#737373]">{@collected}/3</p>
          </div>
          <div class="flex w-full items-start justify-center gap-4">
            <.stamp_field :for={stamp <- @stamps} stamp={stamp} />
          </div>
        </div>

        <div class="mx-auto flex w-full max-w-[640px] flex-col">
          {render_slot(@action, "-panel")}
        </div>
      </section>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".CardSheet">
        // The sheet slides up over the dimmed page and takes focus; Esc, a tap on
        // the dimming and "Collapse" close it and hand focus back to the peek.
        export default {
          mounted() {
            this.panel = this.el.querySelector("[data-role='panel']");
            this.closed = this.el.querySelector("[data-role='closed']");
            this.overlay = this.el.querySelector("[data-role='overlay']");
            this.toggles = Array.from(this.el.querySelectorAll("[data-role='toggle']"));
            this.count = this.el.querySelector("[data-role='count']");
            this.collected = Number(this.el.dataset.collected || 0);
            this.open = false;
            this.onKey = (event) => {
              if (event.key === "Escape" && this.open) this.hide();
            };
            document.addEventListener("keydown", this.onKey);
            this.toggles.forEach((toggle) =>
              toggle.addEventListener("click", () => (this.open ? this.hide() : this.show()))
            );
            this.overlay.addEventListener("click", () => this.hide());
            // Correcting the data leaves the sheet before the form switches to manual entry.
            this.el.addEventListener(
              "click",
              (event) => {
                if (event.target.closest("[data-role='edit']")) this.hide();
              },
              true
            );
          },
          updated() {
            // A stamp pressed while the sheet is closed nudges the counter.
            const collected = Number(this.el.dataset.collected || 0);
            if (collected !== this.collected) {
              this.collected = collected;
              if (!this.open && this.count && !this.reduceMotion()) this.nudge();
            }
          },
          reduceMotion() {
            return window.matchMedia("(prefers-reduced-motion: reduce)").matches;
          },
          nudge() {
            this.count.animate(
              [
                { transform: "scale(1)", opacity: 1 },
                { transform: "scale(1.18)", opacity: 0.55, offset: 0.4 },
                { transform: "scale(1)", opacity: 1 },
              ],
              { duration: 320, easing: "cubic-bezier(0.23, 1, 0.32, 1)" }
            );
          },
          show() {
            this.open = true;
            this.lockScroll();
            this.panel.inert = false;
            this.panel.classList.remove("translate-y-full");
            this.overlay.classList.remove("opacity-0", "pointer-events-none");
            this.overlay.classList.add("opacity-100", "pointer-events-auto");
            this.toggles.forEach((toggle) => toggle.setAttribute("aria-expanded", "true"));
            // LiveView may have patched the heading since the hook mounted, so it
            // is looked up again here.
            this.el.querySelector("[data-role='sheet-title']").focus({ preventScroll: true });
            // The peek sits behind the dialog: it turns inert only once focus has
            // moved, or the browser would drop the focus to the page.
            setTimeout(() => {
              if (this.open) this.closed.inert = true;
            }, 0);
          },
          hide() {
            this.open = false;
            this.unlockScroll();
            this.closed.inert = false;
            this.panel.classList.add("translate-y-full");
            this.overlay.classList.add("opacity-0", "pointer-events-none");
            this.overlay.classList.remove("opacity-100", "pointer-events-auto");
            this.toggles.forEach((toggle) => toggle.setAttribute("aria-expanded", "false"));
            this.toggles[0].focus({ preventScroll: true });
            setTimeout(() => {
              if (!this.open) this.panel.inert = true;
            }, 0);
          },
          // The page under the open sheet does not scroll; its scroll is given back
          // on the way out, and the scrollbar's width with it, so nothing jumps.
          lockScroll() {
            if (this.scrollLocked) return;
            this.scrollLocked = true;
            this.savedOverflow = document.body.style.overflow;
            this.savedPaddingRight = document.body.style.paddingRight;
            const scrollbar = window.innerWidth - document.documentElement.clientWidth;
            document.body.style.overflow = "hidden";
            if (scrollbar > 0) document.body.style.paddingRight = `${scrollbar}px`;
          },
          unlockScroll() {
            if (!this.scrollLocked) return;
            this.scrollLocked = false;
            document.body.style.overflow = this.savedOverflow;
            document.body.style.paddingRight = this.savedPaddingRight;
          },
          destroyed() {
            document.removeEventListener("keydown", this.onKey);
            this.unlockScroll();
          },
        };
      </script>
    </div>
    """
  end

  attr :stamp, :map, required: true

  defp stamp_field(assigns) do
    ~H"""
    <div class="flex size-[94px] shrink-0 items-center justify-center">
      <div class="flex-none" style={"rotate: #{@stamp.rotate}deg"}>
        <div class="relative size-[88px]">
          <%= case {@stamp.kind, @stamp.state} do %>
            <% {:billing, :done} -> %>
              <.stamp
                card="company-card"
                text={@stamp.text}
                icon={@stamp.icon}
                rotate={@stamp.rotate}
              />
            <% {:billing, :preview} -> %>
              <.stamp
                card="company-card"
                text={@stamp.text}
                icon={@stamp.icon}
                rotate={@stamp.rotate}
                preview
              />
            <% {_kind, :done} -> %>
              <.done_stamp card="company-card" label={@stamp.label} rotate={@stamp.rotate} />
            <% {_kind, :preview} -> %>
              <.done_stamp
                card="company-card"
                label={@stamp.label}
                rotate={@stamp.rotate}
                preview
              />
            <% {_kind, _state} -> %>
              <%!-- The card's printed rings are drawn for a field twice this size, so
              the stroke is widened to stay one pixel once the drawing is scaled down. --%>
              <.stamp_slot
                label={@stamp.label}
                hint={@stamp.hint}
                class="size-full [&_circle]:stroke-[1.65]"
              />
          <% end %>
        </div>
      </div>
    </div>
    """
  end

  defp peek_meta(_collected, []), do: gettext("Company card")

  defp peek_meta(collected, _stamps), do: gettext("Company card · %{count}/3 stamps", count: collected)
end
