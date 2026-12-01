/**
 * Brings a session the time tracker just added, moved to another day or split off into
 * view (`session-jump`), and offers the way back to the top of the list when it had to
 * scroll there. The way back hides once used or when the list's top is in view again.
 * @type {import("phoenix_live_view").ViewHook}
 */
export const SessionJump = {
  mounted() {
    this.handleEvent("session-jump", ({ id }) => this.jump(id));

    this.el.querySelector("[data-back]").addEventListener("click", () => {
      window.scrollTo({ top: 0, behavior: this.behavior() });
      this.hide();
    });

    this.onScroll = () => {
      if (this.shown && !this.jumping && window.scrollY < 80) this.hide();
    };
    window.addEventListener("scroll", this.onScroll, { passive: true });
  },

  destroyed() {
    window.removeEventListener("scroll", this.onScroll);
  },

  jump(id) {
    const input = document.querySelector(
      `input[name="sessions_form[ids][]"][value="${CSS.escape(id)}"]`,
    );
    const row = input?.closest("form");
    if (!row) return;

    // A row already on screen is only lit up; the page does not move under the user.
    const rect = row.getBoundingClientRect();
    const covered = this.el.getBoundingClientRect().height + 32;
    if (rect.top >= 0 && rect.bottom <= window.innerHeight - covered) return;

    // While the page glides there, passing the list's top does not hide the way back.
    this.jumping = true;
    const settle = () => {
      this.jumping = false;
      if (window.scrollY < 80) this.hide();
    };
    if ("onscrollend" in window) {
      window.addEventListener("scrollend", settle, { once: true });
    } else {
      setTimeout(settle, 800);
    }

    row.scrollIntoView({ block: "center", behavior: this.behavior() });
    this.show();
  },

  show() {
    this.shown = true;
    this.js().show(this.el, { display: "flex" });
  },

  hide() {
    this.shown = false;
    this.js().hide(this.el);
  },

  behavior() {
    return window.matchMedia("(prefers-reduced-motion: reduce)").matches
      ? "auto"
      : "smooth";
  },
};
