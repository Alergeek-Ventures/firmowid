// The inbox's company calendar (FirmowidWeb.Inbox.Components.CompanyCalendar).
//
// A change of period made with a pointer or a finger moves the weeks towards where time goes: a
// copy of the old ones leaves while the new ones arrive, inside the frame, whose height glides.
// The keyboard and the browser's history change it at once. The hook also lights all the weeks of
// the entry under the mouse or the keyboard, turns a swipe over the grid into an arrow, and sends
// the arrows' steps to the server.

const EASE = "cubic-bezier(0.23, 1, 0.32, 1)";
const SHIFT = 24;
const OUT_MS = 150;
const IN_MS = 250;
const LABEL_MS = 150;
const EXIT_MS = 100;
const BLUR = "blur(2px)";
const SWIPE_MIN = 48;
const SCREEN_EDGE = 24;

const reducedMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;

// A copy that is only seen: no ids or hooks for LiveView to find, nothing to focus or press.
function ghostOf(element) {
  const ghost = element.cloneNode(true);
  [ghost, ...ghost.querySelectorAll("*")].forEach((node) => {
    node.removeAttribute("id");
    node.removeAttribute("phx-hook");
    node.removeAttribute("data-calendar-bar");
    node.removeAttribute("data-calendar-weeks");
  });
  ghost.setAttribute("aria-hidden", "true");
  ghost.inert = true;
  Object.assign(ghost.style, { position: "absolute", margin: "0", pointerEvents: "none" });
  return ghost;
}

export const CompanyCalendar = {
  mounted() {
    // Changes asked for by a pointer and not yet shown.
    this.pending = 0;
    this.running = new Set();
    this.ghosts = new Set();
    this.listeners = [];

    this.listen(this.el, "pointerdown", (event) => {
      this.end();
      this.startSwipe(event);
    });
    this.listen(this.el, "pointerup", (event) => this.endSwipe(event));
    this.listen(this.el, "pointercancel", () => (this.swipe = null));
    this.listen(this.el, "click", (event) => {
      const control = event.target.closest("#calendar-previous, #calendar-next, #calendar-today");
      if (!control || control.hasAttribute("aria-disabled")) return;
      // A click from the keyboard counts no taps.
      if (event.detail > 0) this.pending++;
      const step = control.dataset.step;
      if (step) this.js().push(this.el.querySelector("#calendar-step"), "calendar_step", { value: { step } });
    });
    this.listen(this.el, "keydown", () => (this.pending = 0));
    this.listen(window, "popstate", () => (this.pending = 0));

    this.listen(this.el, "pointerover", (event) => {
      if (event.pointerType !== "mouse") return;
      this.hovered = event.target.closest("[data-calendar-bar]")?.dataset.entry;
      this.light();
    });
    this.listen(this.el, "pointerleave", () => {
      this.hovered = null;
      this.light();
    });
    this.listen(this.el, "focusin", (event) => {
      const bar = event.target.closest("[data-calendar-bar]");
      this.focused = bar?.matches(":focus-visible") ? bar.dataset.entry : null;
      this.light();
    });
    this.listen(this.el, "focusout", () => {
      this.focused = null;
      this.light();
    });
  },

  beforeUpdate() {
    this.before = null;
    if (!this.pending) return;

    const { frame, weeks, title, today } = this.parts();
    const origin = this.el.getBoundingClientRect();
    const place = (element) => {
      if (!element) return null;
      const box = element.getBoundingClientRect();
      const { width, height } = box;
      return { ghost: ghostOf(element), left: box.left - origin.left, top: box.top - origin.top, width, height };
    };

    this.before = {
      period: this.el.dataset.period,
      // The height as it is on screen, also halfway through a glide.
      height: frame.getBoundingClientRect().height,
      weeks: { ghost: ghostOf(weeks), left: 0, top: weeks.offsetTop, width: weeks.offsetWidth },
      title: place(title),
      today: place(today),
    };
  },

  updated() {
    this.light();

    const before = this.before;
    this.before = null;
    if (!before || before.period === this.el.dataset.period) return;

    this.pending = Math.max(0, this.pending - 1);
    this.end();
    this.play(before, this.el.dataset.period > before.period ? 1 : -1);
  },

  destroyed() {
    this.end();
    this.listeners.forEach((remove) => remove());
  },

  play(before, direction) {
    const still = reducedMotion();
    const { frame, weeks, title, today } = this.parts();
    const shift = (by) => (still ? "none" : `translateX(${by}px)`);
    const height = frame.getBoundingClientRect().height;

    this.leave(frame, before.weeks, [{ opacity: 1, transform: "none" }, { opacity: 0, transform: shift(-SHIFT * direction) }], OUT_MS);
    this.animate(weeks, [{ opacity: 0, transform: shift(SHIFT * direction) }, { opacity: 1, transform: "none" }], IN_MS);
    if (!still && Math.abs(height - before.height) > 0.5) {
      this.animate(frame, [{ height: `${before.height}px` }, { height: `${height}px` }], IN_MS);
    }

    // Text and button do not dissolve through one another: what would leave across the other,
    // the long range of the weeks ahead under "Dzisiaj", goes at once.
    const origin = this.el.getBoundingClientRect();
    const covers = (old, element) => {
      if (!old || !element) return false;
      const box = element.getBoundingClientRect();
      const left = box.left - origin.left;
      const top = box.top - origin.top;
      return old.left < left + box.width && left < old.left + old.width && old.top < top + box.height && top < old.top + old.height;
    };

    if (!covers(before.title, today)) this.leave(this.el, before.title, [{ opacity: 1 }, { opacity: 0 }], LABEL_MS);
    this.animate(title, [{ opacity: 0, filter: still ? "none" : BLUR }, { opacity: 1, filter: still ? "none" : "blur(0)" }], LABEL_MS);

    if (today && !before.today) {
      this.animate(today, [{ opacity: 0, scale: still ? 1 : 0.95 }, { opacity: 1, scale: 1 }], LABEL_MS);
    } else if (!today && before.today && !covers(before.today, title)) {
      this.leave(this.el, before.today, [{ opacity: 1 }, { opacity: 0 }], EXIT_MS);
    }
  },

  parts() {
    return {
      frame: this.el.querySelector("[data-calendar-frame]"),
      weeks: this.el.querySelector("[data-calendar-weeks]"),
      title: this.el.querySelector("#calendar-title h2"),
      today: this.el.querySelector("#calendar-today"),
    };
  },

  animate(element, frames, duration, options = {}) {
    const animation = element.animate(frames, { duration, easing: EASE, fill: "backwards", ...options });
    this.running.add(animation);
    animation.addEventListener("finish", () => this.running.delete(animation));
    return animation;
  },

  // Plays a copy of what was there out of the page and drops it.
  leave(parent, { ghost, left, top, width }, frames, duration) {
    Object.assign(ghost.style, { left: `${left}px`, top: `${top}px`, width: `${width}px` });
    parent.appendChild(ghost);
    this.ghosts.add(ghost);
    this.animate(ghost, frames, duration, { fill: "both" }).addEventListener("finish", () => {
      this.ghosts.delete(ghost);
      ghost.remove();
    });
  },

  // Jumps to the end of whatever is moving.
  end() {
    this.running.forEach((animation) => animation.cancel());
    this.running.clear();
    this.ghosts.forEach((ghost) => ghost.remove());
    this.ghosts.clear();
  },

  light() {
    this.el.querySelectorAll("[data-calendar-bar]").forEach((bar) => {
      bar.toggleAttribute("data-lit", bar.dataset.entry === this.hovered || bar.dataset.entry === this.focused);
    });
  },

  startSwipe(event) {
    const { clientX: x, clientY: y, pointerType, isPrimary } = event;
    this.swipe = null;
    if (pointerType !== "touch" || !isPrimary) return;
    if (!event.target.closest("[data-calendar-frame]")) return;
    // The system's "back" gesture starts at the screen's edges.
    if (x < SCREEN_EDGE || x > window.innerWidth - SCREEN_EDGE) return;
    this.swipe = { x, y, id: event.pointerId };
  },

  endSwipe(event) {
    const swipe = this.swipe;
    this.swipe = null;
    if (!swipe || swipe.id !== event.pointerId) return;

    const dx = event.clientX - swipe.x;
    const dy = event.clientY - swipe.y;
    if (Math.abs(dx) < SWIPE_MIN || Math.abs(dx) < 2 * Math.abs(dy)) return;

    const arrow = this.el.querySelector(dx < 0 ? "#calendar-next" : "#calendar-previous");
    if (arrow.hasAttribute("aria-disabled")) return;
    this.pending++;
    // A click made here carries no taps, so it is not counted twice.
    arrow.click();
  },

  listen(target, type, handler) {
    target.addEventListener(type, handler);
    this.listeners.push(() => target.removeEventListener(type, handler));
  },
};
