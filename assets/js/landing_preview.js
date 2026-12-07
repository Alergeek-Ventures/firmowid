// Telemetry for the static home page and the KSeF pricing page. Each has
// its own script and no LiveView, so this bundle carries PostHog alone.
//
// Before a choice in the cookie banner PostHog counts page views and autocaptured clicks
// anonymously, as on the other public pages: in memory only, without ad click ids, and without
// location while the server switch is off (see telemetry/posthog-privacy.js). Only the named
// calls to action and the cost calculator are reported after "accept". Whoever refused gets no
// telemetry script at all, including when the refusal came before this deferred script ran.

import { consentRejected } from "./telemetry/consent";
import {
  acceptPosthog,
  bootPosthog,
  installLandingCalculatorTracking,
  installLandingCtaTracking,
  optOutPosthog,
} from "./telemetry/posthog";

if (!consentRejected()) {
  bootPosthog();
  installLandingCtaTracking();
  installLandingCalculatorTracking();
}

// The static page's own banner announces the visitor's choice.
document.addEventListener("firmowid:consent", (event) => {
  if (event.detail === "accepted") acceptPosthog();
  if (event.detail === "rejected") optOutPosthog();
});
