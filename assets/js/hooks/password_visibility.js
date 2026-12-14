export const PasswordVisibility = {
  mounted() {
    this.visible = false;
    this.form = this.el.closest("form");

    this.el.addEventListener("click", (event) => {
      if (!event.target.closest("[data-password-toggle]")) return;
      this.visible = !this.visible;
      this.apply();
    });

    // Password managers save the field as they see it when the form goes out, so it has
    // to be a password again by then, and the eye starts closed on the page that follows.
    this.form?.addEventListener("submit", () => {
      if (!this.visible) return;
      this.visible = false;
      this.apply();
    });

    this.apply();
  },

  updated() {
    // A LiveView patch renders the input back as type="password"; restore what the person chose.
    this.apply();
  },

  apply() {
    const input = this.el.querySelector("input");
    const button = this.el.querySelector("[data-password-toggle]");
    if (!input || !button) return;

    input.type = this.visible ? "text" : "password";
    button.setAttribute("aria-label", this.visible ? this.el.dataset.labelHide : this.el.dataset.labelShow);

    this.el.querySelector("[data-eye-open]")?.classList.toggle("hidden", this.visible);
    this.el.querySelector("[data-eye-off]")?.classList.toggle("hidden", !this.visible);
  },
};
