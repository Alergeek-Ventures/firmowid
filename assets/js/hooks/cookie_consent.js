import {
  acceptConsent,
  consentStatus,
  rejectConsent
} from "../telemetry/consent";
import { acceptTelemetry, optOutTelemetry } from "../telemetry";

// The banner lives in the root layout, outside every LiveView, so it cannot push to one. It
// announces the answer on the window and a hook inside the LiveView passes it on (see
// assets/js/hooks/consent_sync.js).
function announce(consent) {
  window.dispatchEvent(new CustomEvent("fw:consent-changed", { detail: { consent } }));
}

// Marks the stored answer on its button when the banner opens again from the settings link.
function markAnswer(banner, consent) {
  banner
    .querySelector("#cookie-consent-accept")
    .setAttribute("aria-pressed", String(consent === "accepted"));
  banner
    .querySelector("#cookie-consent-reject")
    .setAttribute("aria-pressed", String(consent === "rejected"));
}

/**
 * CookieConsent Hook
 *
 * Shows the cookie consent banner if no preference has been stored yet.
 * On accept/reject, sets a `cookie_consent` cookie (max-age: 1 year)
 * readable by the server for analytics gating.
 *
 * Any element marked `data-cookie-settings` (the "Cookie settings" link in the footer) opens
 * the banner again with the current answer marked, so the visitor can change it either way.
 * The privacy policy promises this link.
 *
 * Values: "accepted" | "rejected"
 *
 * It also publishes the height the banner covers on `:root` as
 * `--cookie-banner-h`, so a page can keep its content clear of the banner. Reserve that
 * room inside the page's `min-h-screen`, never on top of it: the banner then lies over empty
 * background, and the page grows only when content would be covered. The variable is `0px`
 * while the banner is hidden.
 *
 * @type {import("phoenix_live_view").ViewHook}
 */
export const CookieConsent = {
  mounted() {
    this.measure = () => {
      const hidden = this.el.classList.contains("hidden");
      const height = hidden ? 0 : Math.round(this.el.offsetHeight);

      document.documentElement.style.setProperty(
        "--cookie-banner-h",
        height + "px"
      );
    };

    // The banner wraps its text differently at every width, so follow its height.
    this.observer = new ResizeObserver(() => this.measure());
    this.observer.observe(this.el);

    const existing = consentStatus();

    if (!existing) {
      this.el.classList.remove("hidden");
    }

    this.measure();

    this.onSettingsClick = (event) => {
      if (!event.target.closest("[data-cookie-settings]")) return;

      event.preventDefault();
      markAnswer(this.el, consentStatus());
      this.el.classList.remove("hidden");
      this.measure();
      this.el.querySelector("#cookie-consent-accept").focus();
    };

    document.addEventListener("click", this.onSettingsClick);

    this.el
      .querySelector("#cookie-consent-accept")
      .addEventListener("click", () => {
        acceptConsent();
        announce("accepted");
        acceptTelemetry();
        this.el.classList.add("hidden");
        this.measure();
      });

    this.el
      .querySelector("#cookie-consent-reject")
      .addEventListener("click", () => {
        rejectConsent();
        announce("rejected");
        optOutTelemetry();
        this.el.classList.add("hidden");
        this.measure();
      });
  },

  destroyed() {
    this.observer.disconnect();
    document.documentElement.style.removeProperty("--cookie-banner-h");
    document.removeEventListener("click", this.onSettingsClick);
  },
};
