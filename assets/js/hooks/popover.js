import { computePosition, autoUpdate, flip, offset, shift, size } from "@floating-ui/dom";

// Distance kept between a popover and the viewport edges.
const VIEWPORT_PADDING = 16;

// The app sidebar is fixed over the page's left edge from 768px up, so a popover must stay
// right of it, as it does the other edges.
const leftPadding = () => {
  const sidebar = document.getElementById("app-sidebar");
  const edge =
    sidebar && window.matchMedia("(min-width: 768px)").matches
      ? sidebar.getBoundingClientRect().right
      : 0;
  return Math.max(VIEWPORT_PADDING, edge + VIEWPORT_PADDING);
};

export default {
  mounted() {
    // The events bubble, so a popover nested in this one (the session form's menu)
    // must not show or hide this one: only its own events count.
    this.el.addEventListener("showPopover", (event) => {
      if (event.target === this.el) this.showPopover();
    });
    this.el.addEventListener("hidePopover", (event) => {
      if (event.target !== this.el) return;
      this.hidePopover();
      this.returnFocus();
    });
    // Marks the popover while it is displayed, for styles elsewhere that depend on it. A
    // `:has()` on the style attribute instead restyles the page on every style change in it.
    this.el.addEventListener("phx:show-start", (event) => {
      if (event.target === this.el) this.js().setAttribute(this.el, "data-popover-open", "");
    });
    this.el.addEventListener("phx:hide-end", (event) => {
      if (event.target !== this.el) return;
      this.js().removeAttribute(this.el, "data-popover-open");
      // Reopened while it was still fading out, it ends up hidden: give the page its clicks back.
      if (this.cleanUp) this.hidePopover();
    });
    // A click that came before this hook mounted showed the popover without positioning or
    // marking it. Checked again after the hide transition: one already closing would otherwise
    // keep the page without pointer events.
    const visible = () => getComputedStyle(this.el).display !== "none";
    if (visible()) {
      this.revealTimer = setTimeout(() => {
        if (!this.el.isConnected || this.cleanUp || !visible()) return;
        this.js().setAttribute(this.el, "data-popover-open", "");
        this.showPopover();
      }, 150);
    }

    // Choosing a menu item closes the menu. Deferred so LiveView first handles the
    // item's own phx-click; focus returns to the trigger unless something else
    // (for example a modal opened by the item) has taken it.
    this.el.addEventListener("click", (event) => {
      // Only this popover's own items: a menu nested inside (such as the session
      // menu in the session form) closes itself and leaves this one open.
      const item = event.target.closest('[role="menuitem"]');
      if (!item || item.closest('[role="dialog"]') !== this.el) return;

      setTimeout(() => {
        // Hidden through LiveView's own JS, so a later patch of the menu keeps it hidden.
        this.js().hide(this.el);
        this.hidePopover();

        const active = document.activeElement;
        if (!active || active === document.body || this.el.contains(active)) {
          document.getElementById(this.el.dataset.reference)?.focus();
        }
      });
    });
  },

  // The focus-trap sentinels around the popover (see `popover/1`) are tab stops only
  // while it is open; closed, they would be empty stops in the page's tab order.
  setSentinels(tabindex) {
    for (const sentinel of [this.el.previousElementSibling, this.el.nextElementSibling]) {
      if (sentinel?.getAttribute("aria-hidden") === "true") {
        this.js().setAttribute(sentinel, "tabindex", tabindex);
      }
    }
  },

  // A popover closed while the focus is still inside it hands the focus back to its
  // trigger, so it does not fall to the page.
  returnFocus() {
    if (this.el.contains(document.activeElement)) {
      document.getElementById(this.el.dataset.reference)?.focus();
    }
  },

  showPopover() {
    const reference = document.getElementById(this.el.dataset.reference);
    if (!reference) {
      console.warn(
        `Popover: reference element with id "${this.el.dataset.reference}" not found`
      );
      return;
    }

    this.setSentinels("0");

    document.body.style.pointerEvents = "none";
    // Sticky, so a live update does not reset the trigger's open look.
    if (reference.hasAttribute("aria-expanded")) {
      this.js().setAttribute(reference, "aria-expanded", "true");
    }

    this.cleanUp = autoUpdate(reference, this.el, () => {
      // LiveView displays the popover a frame later. Hidden, it has no offset parent, so its
      // position would be the page's instead of the row's, and focusing it there would scroll
      // the page away. autoUpdate calls again once the popover gets its size.
      if (this.el.getClientRects().length === 0) return;

      computePosition(reference, this.el, {
        placement: this.el.dataset.placement,
        strategy: this.el.dataset.strategy || "absolute",
        middleware: [
          // Gap between the trigger and the popover (`data-offset`, in px).
          offset(Number(this.el.dataset.offset || 0)),
          flip({ padding: VIEWPORT_PADDING }),
          // Slides a popover wider than the room beside its trigger back into the viewport.
          shift({
            padding: {
              top: VIEWPORT_PADDING,
              right: VIEWPORT_PADDING,
              bottom: VIEWPORT_PADDING,
              left: leftPadding(),
            },
          }),
          // Exposes the room left in the viewport, so long content can scroll within it.
          size({
            padding: VIEWPORT_PADDING,
            apply: ({ availableHeight, elements }) => {
              elements.floating.style.setProperty(
                "--popover-available-height",
                `${availableHeight}px`
              );
            },
          }),
        ],
      }).then(({ x, y }) => {
        Object.assign(this.el.style, {
          position: this.el.dataset.strategy || "absolute",
          top: `${y}px`,
          left: `${x}px`,
        });
      });
    });
  },

  hidePopover() {
    // Closed before the check in `mounted`: it must not show again.
    clearTimeout(this.revealTimer);
    this.setSentinels("-1");
    document.body.style.pointerEvents = null;
    const reference = document.getElementById(this.el.dataset.reference);
    if (reference?.hasAttribute("aria-expanded")) {
      this.js().setAttribute(reference, "aria-expanded", "false");
    }
    this.cleanUp?.();
    this.cleanUp = null;
  },

  updated() {
    const isVisible = this.cleanUp != null;
    if (isVisible) {
      this.hidePopover();
      this.showPopover();
    }
  },

  destroyed() {
    this.hidePopover();
    this.el.removeEventListener("showPopover", this.showPopover.bind(this));
    this.el.removeEventListener("hidePopover", this.hidePopover.bind(this));
  },
};
