import { createLiveToastHook } from "live_toast";

// How long a toast stays, for the whole app: long enough to act on when it has an action or
// reports an error, short when it only confirms. A sender does not set a duration.
const CONFIRMATION_MS = 6000;
const ACTIONABLE_MS = 20000;

const base = createLiveToastHook(CONFIRMATION_MS);

const isToast = (el) => el.dataset.liveToastGroup !== "true";
const isConnectionNotice = (el) => el.dataset.liveToastConnection !== undefined;
const isFlash = (el) => el.dataset.component === "flash" && !isConnectionNotice(el);

function stayMs(el) {
  const actionable = el.dataset.kind === "error" || el.querySelector("[data-part=action]");
  return actionable ? ACTIONABLE_MS : CONFIRMATION_MS;
}

// LiveToast times its own toasts but keeps a Phoenix flash until it is closed. This closes a
// flash by the same rules: the time stops while it is hovered, focused or in a hidden tab.
function closeAfter(el, ms, close) {
  const mouse = window.matchMedia("(hover: hover) and (pointer: fine)");
  const events = ["mouseenter", "mouseleave", "focusin", "focusout"];
  let left = ms;
  let startedAt;
  let timer;

  const stop = () => {
    if (startedAt === undefined) return;
    clearTimeout(timer);
    left -= performance.now() - startedAt;
    startedAt = undefined;
  };
  const update = () => {
    stop();
    const held =
      document.hidden || el.matches(":focus-within") || (mouse.matches && el.matches(":hover"));
    if (held) return;
    startedAt = performance.now();
    timer = setTimeout(
      () => {
        release();
        close();
      },
      Math.max(left, 0),
    );
  };

  const release = () => {
    stop();
    events.forEach((name) => el.removeEventListener(name, update));
    document.removeEventListener("visibilitychange", update);
  };

  events.forEach((name) => el.addEventListener(name, update));
  document.addEventListener("visibilitychange", update);
  update();

  return release;
}

/**
 * @type {import("phoenix_live_view").ViewHook}
 */
export const LiveToast = {
  ...base,

  mounted() {
    if (isToast(this.el) && !this.el.dataset.duration) {
      this.el.dataset.duration = stayMs(this.el);
    }
    base.mounted.call(this);
    this.timeFlash();
  },

  updated() {
    base.updated.call(this);
    // A flash with another text takes the place of the first of its kind and gets its own time.
    if (this.flashText !== this.el.textContent) this.timeFlash();
  },

  destroyed() {
    this.cancelFlash?.();
    base.destroyed.call(this);
  },

  timeFlash() {
    if (!isFlash(this.el)) return;
    this.cancelFlash?.();
    this.flashText = this.el.textContent;
    // Runs what the close button does; a click would also close a modal or a menu open then.
    this.cancelFlash = closeAfter(this.el, stayMs(this.el), () => {
      const close = this.el.querySelector("[data-part=close]");
      if (close) this.js().exec(close.getAttribute("phx-click"));
    });
  },
};
