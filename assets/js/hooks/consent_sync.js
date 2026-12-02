/**
 * Keeps a mounted LiveView's record of the visitor's cookie-banner answer current.
 *
 * The banner in the root layout only writes the cookie and announces the answer on the
 * window (see assets/js/hooks/cookie_consent.js). This hook sits inside the LiveView and
 * forwards that answer, so a sign-up attempt is classified with the answer given just
 * before it instead of the one read when the page mounted.
 */
export const ConsentSync = {
  mounted() {
    this.onConsentChanged = (event) => {
      const consent = event.detail && event.detail.consent;
      if (consent === "accepted" || consent === "rejected") {
        this.pushEvent("consent_changed", { consent }, () => {});
      }
    };

    window.addEventListener("fw:consent-changed", this.onConsentChanged);
  },

  destroyed() {
    window.removeEventListener("fw:consent-changed", this.onConsentChanged);
  },
};
