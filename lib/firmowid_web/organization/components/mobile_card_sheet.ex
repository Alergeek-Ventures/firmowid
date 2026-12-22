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
  Renders the sheet. `stamps` are maps with `:kind` (`:industry`, `:ksef` or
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
      |> assign(:card, assigns.id <> "-sheet")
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

      <%!-- The stamps of the sheet need their own ink and ring: the desktop card's
      are hidden on phones, where they are never painted. --%>
      <svg width="0" height="0" class="absolute" aria-hidden="true">
        <defs>
          <filter id={"#{@card}-ink"} x="-5%" y="-5%" width="110%" height="110%">
            <feTurbulence type="fractalNoise" baseFrequency=".85" numOctaves="2" seed="4" result="n" />
            <feDisplacementMap
              in="SourceGraphic"
              in2="n"
              scale="2.4"
              xChannelSelector="R"
              yChannelSelector="G"
              result="d"
            />
            <feTurbulence type="fractalNoise" baseFrequency="2.2" seed="9" result="g" />
            <feColorMatrix
              in="g"
              type="matrix"
              values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 -1.3 1.55"
              result="m"
            />
            <feComposite in="d" in2="m" operator="in" />
          </filter>
          <path id={"#{@card}-ring"} d="M75 75m-52 0a52 52 0 1 1 104 0a52 52 0 1 1-104 0" />
        </defs>
      </svg>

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

      <%!-- Open: the full card, over the dimmed page. It stands on the cookie banner, so closed it moves
      down by the banner's height too (and its shadow's), or its top would show around the banner. --%>
      <section
        id={@id <> "-panel"}
        data-role="panel"
        role="dialog"
        aria-modal="true"
        aria-label={gettext("Company card")}
        inert
        style="bottom: var(--cookie-banner-h, 0px)"
        class="fixed inset-x-0 z-20 flex max-h-[calc(88vh-var(--cookie-banner-h,0px))] translate-y-full flex-col items-center gap-4 overflow-y-auto overscroll-contain rounded-t bg-white px-4 pt-2 pb-8 shadow-[0_-4px_24px_rgba(0,0,0,0.12)] transition-transform duration-300 ease-out motion-reduce:transition-none [&.translate-y-full]:translate-y-[calc(100%+var(--cookie-banner-h,0px)+2rem)]"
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
            <.stamp_field :for={stamp <- @stamps} stamp={stamp} card={@card} />
          </div>
        </div>

        <%!-- The step's own action takes the person on: the hook lets the sheet go
        when it is used. --%>
        <div data-role="action" class="mx-auto flex w-full max-w-[640px] flex-col">
          {render_slot(@action, "-panel")}
        </div>
      </section>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".CardSheet">
        // The sheet slides up over the dimmed page, which turns inert behind it so
        // Tab stays between its controls; Esc, a tap on the dimming and "Collapse"
        // close it and hand focus back to the peek. LiveView renders the sheet closed,
        // so the state it was opened in is put back after every update.
        export default {
          mounted() {
            this.collected = Number(this.el.dataset.collected || 0);
            this.siblings = new Set();
            this.open = false;
            this.onKey = (event) => {
              if (!this.open) return;
              if (event.key === "Escape") this.hide();
              if (event.key === "Tab") this.trapFocus(event);
            };
            document.addEventListener("keydown", this.onKey);
            // One listener for the whole sheet: LiveView swaps the action's button as
            // the step changes, and a listener on that button would go with it.
            this.el.addEventListener("click", (event) => this.onClick(event));
          },
          updated() {
            // The server renders the sheet closed: without this, a re-render while it
            // is open (a step change, a register answer) would leave the page dimmed,
            // locked, and behind a sheet that no longer answers a tap.
            this.apply();
            // A stamp pressed while the sheet is closed nudges the counter.
            const collected = Number(this.el.dataset.collected || 0);
            if (collected !== this.collected) {
              this.collected = collected;
              if (!this.open && !this.reduceMotion()) this.nudge();
            }
          },
          // Found afresh on every use: the next step leaves new markup under the same
          // hook, and LiveView copies this object, so these must stay plain methods.
          panel() {
            return this.el.querySelector("[data-role='panel']");
          },
          closed() {
            return this.el.querySelector("[data-role='closed']");
          },
          overlay() {
            return this.el.querySelector("[data-role='overlay']");
          },
          toggles() {
            return Array.from(this.el.querySelectorAll("[data-role='toggle']"));
          },
          // The header, the form and the cookies banner are out of reach while the
          // dialog is open: Tab goes round the sheet's own controls and no further.
          trapFocus(event) {
            const panel = this.panel();
            if (!panel) return;
            const focusable = Array.from(
              panel.querySelectorAll(
                "a[href], button:not([disabled]), input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex='-1'])"
              )
            ).filter((element) => element.offsetParent !== null);
            if (focusable.length === 0) return;
            const first = focusable[0];
            const last = focusable[focusable.length - 1];
            const active = document.activeElement;
            if (event.shiftKey) {
              if (active === first || !panel.contains(active)) {
                event.preventDefault();
                last.focus();
              }
            } else if (active === last || !panel.contains(active)) {
              event.preventDefault();
              first.focus();
            }
          },
          onClick(event) {
            if (event.target.closest("[data-role='toggle']")) {
              if (this.open) this.hide();
              else this.show();
              return;
            }
            if (event.target.closest("[data-role='overlay']")) {
              this.hide();
              return;
            }
            if (!this.open) return;
            // Correcting the data and the step's own action both let the sheet go: the
            // form under it takes over, and the step ahead shows on the page.
            const leaves =
              event.target.closest("[data-role='edit']") ||
              event.target.closest("[data-role='action']");
            if (leaves) this.hide();
          },
          apply() {
            const panel = this.panel();
            const closed = this.closed();
            const overlay = this.overlay();
            if (!panel || !closed || !overlay) return;
            if (this.open) {
              this.lockScroll();
              panel.inert = false;
              panel.classList.remove("translate-y-full");
              overlay.classList.remove("opacity-0", "pointer-events-none");
              overlay.classList.add("opacity-100", "pointer-events-auto");
              // The peek sits behind the dialog: it turns inert only while the focus is
              // elsewhere, or the browser would drop the focus to the page.
              if (!closed.contains(document.activeElement)) closed.inert = true;
              this.inertPage(true);
            } else {
              this.unlockScroll();
              panel.classList.add("translate-y-full");
              overlay.classList.add("opacity-0", "pointer-events-none");
              overlay.classList.remove("opacity-100", "pointer-events-auto");
              closed.inert = false;
              if (!panel.contains(document.activeElement)) panel.inert = true;
              this.inertPage(false);
            }
            this.toggles().forEach((toggle) =>
              toggle.setAttribute("aria-expanded", String(this.open))
            );
          },
          // Everything beside the sheet — the header and the step's form — is inert while
          // it is open, so nothing of the page under the dialog can be reached by Tab.
          inertPage(inert) {
            const around = Array.from(this.el.parentElement?.children || []).filter(
              (element) => element !== this.el
            );
            if (inert) {
              for (const element of around) {
                if (element.inert) continue;
                this.siblings.add(element);
                element.inert = true;
              }
            } else {
              for (const element of this.siblings) element.inert = false;
              this.siblings.clear();
            }
          },
          reduceMotion() {
            return window.matchMedia("(prefers-reduced-motion: reduce)").matches;
          },
          nudge() {
            const count = this.el.querySelector("[data-role='count']");
            if (!count) return;
            count.animate(
              [
                { transform: "scale(1)", opacity: 1 },
                { transform: "scale(1.18)", opacity: 0.55, offset: 0.4 },
                { transform: "scale(1)", opacity: 1 },
              ],
              { duration: 320, easing: "cubic-bezier(0.23, 1, 0.32, 1)" }
            );
          },
          show() {
            if (this.open) return;
            this.open = true;
            const panel = this.panel();
            // The dialog cannot take the focus while it is still inert.
            if (panel) panel.inert = false;
            const title = this.el.querySelector("[data-role='sheet-title']");
            if (title) title.focus({ preventScroll: true });
            this.apply();
          },
          hide() {
            if (!this.open) return;
            this.open = false;
            const closed = this.closed();
            if (closed) closed.inert = false;
            const toggle = this.toggles()[0];
            if (toggle) toggle.focus({ preventScroll: true });
            this.apply();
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
            this.open = false;
            this.inertPage(false);
            this.unlockScroll();
          },
        };
      </script>
    </div>
    """
  end

  attr :stamp, :map, required: true
  attr :card, :string, required: true, doc: "the sheet's own ink filter and ring"

  defp stamp_field(assigns) do
    ~H"""
    <div class="flex size-[94px] shrink-0 items-center justify-center">
      <div class="flex-none" style={"rotate: #{@stamp.rotate}deg"}>
        <div class="relative size-[88px]">
          <%= case {@stamp.kind, @stamp.state} do %>
            <% {:industry, :done} -> %>
              <.stamp
                card={@card}
                text={@stamp.text}
                icon={@stamp.icon}
                rotate={@stamp.rotate}
              />
            <% {:industry, :preview} -> %>
              <.stamp
                card={@card}
                text={@stamp.text}
                icon={@stamp.icon}
                rotate={@stamp.rotate}
                preview
              />
            <% {_kind, :done} -> %>
              <.done_stamp card={@card} label={@stamp.label} rotate={@stamp.rotate} />
            <% {_kind, :preview} -> %>
              <.done_stamp
                card={@card}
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
