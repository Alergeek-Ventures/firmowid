import assert from "node:assert/strict";
import { test } from "node:test";

// The page's script tag, as the server writes it on a public page.
globalThis.document = {
  cookie: "cookie_consent=accepted",
  querySelector: () => ({ dataset: { publicMarketing: "true", currentUserId: "" } }),
};

const { sanitizePosthogEvent } = await import("../js/telemetry/posthog-privacy.js");

test("an event carries the surface of its own page, whatever another tab registered", () => {
  const event = sanitizePosthogEvent({
    uuid: "event-1",
    event: "landing_cta_clicked",
    timestamp: new Date(0),
    properties: { token: "phc_test", cta: "hero_trial", surface: "app", auth_state: "identified" },
  });

  assert.equal(event.properties.cta, "hero_trial");
  assert.equal(event.properties.surface, "landing");
  assert.equal(event.properties.auth_state, "anonymous");
});
