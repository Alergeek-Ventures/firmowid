defmodule FirmowidWeb.Onboarding.Components.CardDrawer do
  @moduledoc """
  The company card as the bottom drawer of the sign-up flow on phones and tablets (Figma "Mobile C" and
  "C2"). It is one panel: the handle, the company's name, the card's data and stamps, and the step's
  action at the bottom. Closed, only the handle, the name and the action show; the data and the stamps
  grow out of the panel, under the name, as it is pulled up or opened, and go back into it as it is
  pulled down. The panel never changes into another one: `--drawer-p` (0 closed, 1 open) is the only
  thing that moves, set by a finger on the handle or the name, and the name, the data and the dimming
  of the page follow it.

  The handle is a button, so a tap, Enter and Space open and close it too; Esc closes it. Open, the
  page behind it is inert and does not scroll. With reduced motion it settles without a transition.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button

  import FirmowidWeb.Organization.Components.CompanyCard,
    only: [stamp: 1, done_stamp: 1, stamp_slot: 1]

  alias FirmowidWeb.Organization.Components.CompanyCard
  alias Phoenix.LiveView.Rendered

  @doc """
  Renders the drawer. `stamps` are maps with `:kind` (`:industry`, `:ksef` or `:bank`), `:state` (`:waiting`,
  `:preview` or `:done`), `:label`, `:hint` and `:rotate`. The `:action` slot is the step's main action.
  """
  @spec card_drawer(map()) :: Rendered.t()
  attr :id, :string, default: "card-drawer"
  attr :name, :string, default: nil
  attr :rows, :list, default: []
  attr :register, :boolean, default: false
  attr :edit, :string, default: nil, doc: "the event that starts correcting register data"
  attr :stamps, :list, default: []
  attr :faint, :boolean, default: false

  attr :closed_class, :any,
    default: nil,
    doc: "more classes of the closed drawer, for a page that keeps its height from step to step"

  slot :action

  def card_drawer(assigns) do
    assigns =
      assigns
      |> assign(:split, CompanyCard.split_name(assigns.name))
      |> assign(:card, assigns.id <> "-sheet")
      |> assign(:collected, Enum.count(assigns.stamps, &(&1.state == :done)))

    ~H"""
    <div
      id={@id}
      phx-hook=".CardDrawer"
      data-collected={@collected}
      data-open-label={pgettext("registration", "Show the company card")}
      data-close-label={pgettext("registration", "Collapse the company card")}
      class="fixed inset-x-0 z-30 lg:hidden"
      style="bottom: var(--cookie-banner-h, 0px)"
    >
      <div
        data-role="overlay"
        aria-hidden="true"
        class="pointer-events-none fixed inset-0 -z-10 bg-black/40 opacity-(--drawer-p)"
      >
      </div>

      <%!-- The stamps of the drawer need their own ink and ring: the desktop card's are hidden on phones,
      where they are never painted. --%>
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

      <section
        data-role="panel"
        aria-label={gettext("Company card")}
        class={[
          "flex flex-col items-center rounded-t bg-white px-4 pt-2 pb-8 shadow-[0_-4px_24px_rgba(0,0,0,0.12)]",
          @closed_class
        ]}
      >
        <.button
          variant="unstyled"
          type="button"
          data-role="toggle"
          data-grip
          aria-expanded="false"
          aria-controls={@id <> "-details"}
          aria-label={pgettext("registration", "Show the company card")}
          class="relative h-1 w-8 shrink-0 cursor-grab touch-none rounded bg-[#D9D9D9] after:absolute after:-inset-x-10 after:-inset-y-6 after:content-[''] focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-grey-900"
        ></.button>

        <div data-grip class="mx-auto mt-4 flex w-full max-w-[640px] touch-none flex-col gap-0.5">
          <h2 class="flex flex-wrap items-baseline gap-x-2 text-[calc(16px+8px*var(--drawer-p))] leading-[calc(21px+10px*var(--drawer-p))] font-semibold text-grey-900">
            <span class="wrap-break-word">{@split.base_name || gettext("Your company")}</span>
            <span
              :if={@split.legal_form}
              class="text-[calc(16px-2px*var(--drawer-p))] font-[calc(600-200*var(--drawer-p))] text-[#737373]"
            >
              {@split.legal_form}
            </span>
          </h2>
          <%!-- Closed, how many stamps are collected; open, where the data comes from. --%>
          <div class="grid text-xs/[16px] text-[#737373]">
            <p class="col-start-1 row-start-1 truncate opacity-[calc(1-var(--drawer-p))]">
              {peek_meta(@collected, @stamps)}
            </p>
            <p :if={@register} class="col-start-1 row-start-1 opacity-(--drawer-p)">
              {gettext("Data from the register")}
            </p>
          </div>
        </div>

        <%!-- The data and the stamps: no height closed, their own height open, and the height of the
        finger in between. --%>
        <div
          id={@id <> "-details"}
          data-role="details"
          inert
          class="mx-auto h-[calc(var(--drawer-p)*var(--drawer-h,0px))] w-full max-w-[640px] overflow-hidden overscroll-contain"
        >
          <div data-role="details-content" class="flex flex-col gap-4 pt-4">
            <dl :if={@rows != []} class="flex w-full flex-col text-sm/[18px]">
              <div
                :for={row <- @rows}
                class="flex items-start justify-between gap-4 border-b border-grey-100 py-3 last:border-b-0"
              >
                <dt class="shrink-0 text-grey-600">{row.label}</dt>
                <dd class="grid min-w-0 justify-items-end text-right wrap-break-word text-grey-900">
                  <span :if={row.value}>{row.value}</span>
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
              class="flex w-full items-center gap-1.5 text-left text-sm text-[#737373]"
            >
              <span>{gettext("Something is wrong?")}</span>
              <span class="font-medium text-grey-700">{gettext("Fix the data")}</span>
            </.button>

            <div :if={@stamps != []} class="flex w-full flex-col gap-3 py-2">
              <div class="flex w-full items-start justify-between text-sm">
                <p class="font-semibold text-grey-900">{gettext("Stamps to collect")}</p>
                <p data-role="count" class="text-[#737373]">{@collected}/3</p>
              </div>
              <div class="flex w-full items-start justify-center gap-4">
                <.stamp_field :for={stamp <- @stamps} stamp={stamp} card={@card} faint={@faint} />
              </div>
            </div>
          </div>
        </div>

        <%!-- The step's own action stays at the bottom of the one panel, closed and open. --%>
        <div data-role="action" class="mx-auto mt-4 flex w-full max-w-[640px] flex-col">
          {render_slot(@action)}
        </div>
      </section>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".CardDrawer">
        // One panel, moved by one number: this.p, from 0 (closed) to 1 (open), kept in --drawer-p.
        // A finger on the handle or the name sets it as it moves (the panel's own transition is off
        // meanwhile); on letting go it settles on 1 or 0 with the transition on, past 30% of the way or
        // when thrown. LiveView renders the drawer closed, so the state is put back after every update.
        export default {
          mounted() {
            // Coming from the screen without a drawer (the first one), it slides in from the bottom.
            const arriving = document.documentElement.dataset.drawerSeen === "0";
            document.documentElement.dataset.drawerSeen = "1";
            if (arriving && !this.reduceMotion()) {
              this.el.animate(
                [{ transform: "translateY(100%)" }, { transform: "none" }],
                { duration: 250, easing: "cubic-bezier(0.23, 1, 0.32, 1)" }
              );
            }
            this.p = 0;
            this.open = false;
            this.drag = null;
            this.siblings = new Set();
            this.onKey = (event) => {
              if (this.open && event.key === "Escape") this.settle(0);
            };
            document.addEventListener("keydown", this.onKey);
            this.el.addEventListener("click", (event) => this.onClick(event));
            this.el.addEventListener("pointerdown", (event) => this.dragStart(event));
            this.el.addEventListener("pointermove", (event) => this.dragMove(event));
            this.el.addEventListener("pointerup", (event) => this.dragEnd(event));
            this.el.addEventListener("pointercancel", (event) => this.dragEnd(event, true));
            this.onResize = () => this.measure();
            window.addEventListener("resize", this.onResize);
            this.measure();
            this.apply();
          },
          updated() {
            this.measure();
            this.apply();
          },
          destroyed() {
            this.slideOut();
            document.removeEventListener("keydown", this.onKey);
            window.removeEventListener("resize", this.onResize);
            this.unlockScroll();
            this.inertPage(false);
          },
          // Going back to the screen without a drawer, a copy of it slides down and away.
          slideOut() {
            if (this.reduceMotion()) return;
            const ghost = this.el.cloneNode(true);
            ghost.removeAttribute("id");
            ghost.removeAttribute("phx-hook");
            ghost.querySelectorAll("[id]").forEach((node) => node.removeAttribute("id"));
            ghost.style.pointerEvents = "none";
            ghost.setAttribute("aria-hidden", "true");
            setTimeout(() => {
              if (document.documentElement.dataset.drawerSeen !== "0") return;
              document.body.appendChild(ghost);
              ghost
                .animate(
                  [{ transform: "none" }, { transform: "translateY(100%)" }],
                  { duration: 250, easing: "cubic-bezier(0.23, 1, 0.32, 1)", fill: "forwards" }
                )
                .finished.then(() => ghost.remove());
            }, 40);
          },
          panel() {
            return this.el.querySelector("[data-role='panel']");
          },
          details() {
            return this.el.querySelector("[data-role='details']");
          },
          // How tall the data can grow: its own height, or what is left under 88% of the screen.
          measure() {
            const details = this.details();
            const content = this.el.querySelector("[data-role='details-content']");
            const panel = this.panel();
            if (!details || !content || !panel) return;
            const rest = panel.offsetHeight - details.offsetHeight;
            const room = Math.max(120, window.innerHeight * 0.88 - rest);
            this.range = Math.min(content.scrollHeight, room);
            this.scrolls = content.scrollHeight > room;
            this.el.style.setProperty("--drawer-h", this.range + "px");
          },
          reduceMotion() {
            return window.matchMedia("(prefers-reduced-motion: reduce)").matches;
          },
          // Puts the state on the page: the number, what open means for the page behind and for focus.
          apply() {
            const el = this.el;
            const details = this.details();
            if (!details) return;
            el.style.setProperty("--drawer-p", String(this.p));
            details.inert = !this.open;
            details.style.overflowY = this.open && this.scrolls ? "auto" : "hidden";
            const overlay = el.querySelector("[data-role='overlay']");
            overlay.classList.toggle("pointer-events-none", !this.open);
            overlay.classList.toggle("pointer-events-auto", this.open);
            el.querySelectorAll("[data-role='toggle']").forEach((toggle) => {
              toggle.setAttribute("aria-expanded", String(this.open));
              toggle.setAttribute("aria-label", this.open ? el.dataset.closeLabel : el.dataset.openLabel);
            });
            if (this.open) {
              this.lockScroll();
              this.inertPage(true);
            } else if (!this.drag || !this.drag.moved) {
              this.unlockScroll();
              this.inertPage(false);
            }
          },
          settle(target) {
            this.transitionOn(!this.reduceMotion());
            this.open = target === 1;
            this.p = target;
            this.apply();
            const toggle = this.el.querySelector("[data-role='toggle']");
            if (toggle && !this.open && this.el.contains(document.activeElement)) toggle.focus({ preventScroll: true });
          },
          transitionOn(on) {
            const style = this.el.style;
            style.transition = on ? "--drawer-p 300ms cubic-bezier(0.23, 1, 0.32, 1)" : "none";
          },
          onClick(event) {
            if (this.justDragged) return;
            if (event.target.closest("[data-role='toggle']")) {
              this.settle(this.open ? 0 : 1);
              return;
            }
            if (event.target.closest("[data-role='overlay']")) {
              this.settle(0);
              return;
            }
            if (this.open && event.target.closest("[data-role='edit'], [data-role='action']")) this.settle(0);
          },
          dragStart(event) {
            const grip = event.target.closest("[data-grip]");
            if (!grip || (event.pointerType === "mouse" && event.button !== 0)) return;
            this.drag = {
              id: event.pointerId,
              grip,
              y0: event.clientY,
              p0: this.p,
              last: { y: event.clientY, t: performance.now() },
              speed: 0,
              moved: false,
            };
            if (grip.setPointerCapture) grip.setPointerCapture(event.pointerId);
          },
          dragMove(event) {
            const drag = this.drag;
            if (!drag || event.pointerId !== drag.id) return;
            const dy = event.clientY - drag.y0;
            if (!drag.moved) {
              if (Math.abs(dy) < 6) return;
              drag.moved = true;
              this.measure();
              this.transitionOn(false);
              this.lockScroll();
            }
            const now = performance.now();
            drag.speed = (event.clientY - drag.last.y) / Math.max(1, now - drag.last.t);
            drag.last = { y: event.clientY, t: now };
            this.p = Math.min(1, Math.max(0, drag.p0 - dy / Math.max(1, this.range)));
            this.el.style.setProperty("--drawer-p", String(this.p));
            const details = this.details();
            if (details) details.inert = false;
            event.preventDefault();
          },
          dragEnd(event, cancelled) {
            const drag = this.drag;
            if (!drag || event.pointerId !== drag.id) return;
            this.drag = null;
            if (!drag.moved) {
              // A tap on the handle is the button's own click; a tap on the name toggles here.
              if (!cancelled && !event.target.closest("button")) this.settle(this.open ? 0 : 1);
              return;
            }
            this.justDragged = true;
            setTimeout(() => (this.justDragged = false), 60);
            const thrownUp = drag.speed < -0.5;
            const thrownDown = drag.speed > 0.5;
            // Open it stays open only while more than 70% of it is left; closed it opens past 30%.
            const stays = this.p > (drag.p0 === 1 ? 0.7 : 0.3);
            this.settle(thrownUp || (!thrownDown && stays) ? 1 : 0);
          },
          // Everything beside the drawer is inert while it is open, so Tab stays in it.
          inertPage(inert) {
            const around = Array.from(this.el.parentElement?.children || []).filter((element) => element !== this.el);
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
          lockScroll() {
            if (this.scrollLocked) return;
            this.scrollLocked = true;
            this.savedOverflow = document.body.style.overflow;
            document.body.style.overflow = "hidden";
          },
          unlockScroll() {
            if (!this.scrollLocked) return;
            this.scrollLocked = false;
            document.body.style.overflow = this.savedOverflow;
          },        };
      </script>
    </div>
    """
  end

  attr :stamp, :map, required: true
  attr :faint, :boolean, default: false
  attr :card, :string, required: true, doc: "the drawer's own ink filter and ring"

  defp stamp_field(assigns) do
    ~H"""
    <div class="flex size-[94px] shrink-0 items-center justify-center">
      <div class="flex-none" style={"rotate: #{@stamp.rotate}deg"}>
        <div class="relative size-[88px]">
          <%= case {@stamp.kind, @stamp.state} do %>
            <% {:industry, :done} -> %>
              <.stamp
                faint={@faint}
                card={@card}
                text={@stamp.text}
                icon={@stamp.icon}
                rotate={@stamp.rotate}
              />
            <% {:industry, :preview} -> %>
              <.stamp
                faint={@faint}
                card={@card}
                text={@stamp.text}
                icon={@stamp.icon}
                rotate={@stamp.rotate}
                preview
              />
            <% {_kind, :done} -> %>
              <.done_stamp card={@card} label={@stamp.label} rotate={@stamp.rotate} faint={@faint} />
            <% {_kind, :preview} -> %>
              <.done_stamp
                faint={@faint}
                card={@card}
                label={@stamp.label}
                rotate={@stamp.rotate}
                preview
              />
            <% {_kind, _state} -> %>
              <%!-- The card's printed rings are drawn for a field twice this size, so the stroke is widened
              to stay one pixel once the drawing is scaled down. --%>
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
