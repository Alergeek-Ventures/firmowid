// Telemetry for the static home page and the KSeF pricing page. Each has
// its own script and no LiveView, so this bundle carries PostHog alone.
//
// Before a choice in the cookie banner PostHog counts page views anonymously, as on the
// other public pages: in memory only, without geolocation or ad click ids (see
// telemetry/posthog-privacy.js). Clicks on the calls to action and the cost calculator
// are reported only after "accept". Whoever refused gets no telemetry script at all.

import {
  acceptPosthog,
  bootPosthog,
  installLandingCalculatorTracking,
  installLandingCtaTracking,
  optOutPosthog,
} from "./telemetry/posthog";

bootPosthog();
installLandingCtaTracking();
installLandingCalculatorTracking();

// The static page's own banner announces the visitor's choice.
document.addEventListener("firmowid:consent", (event) => {
  if (event.detail === "accepted") acceptPosthog();
  if (event.detail === "rejected") optOutPosthog();
});
