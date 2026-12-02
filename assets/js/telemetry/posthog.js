import posthog from "posthog-js";

import { consentAccepted } from "./consent";
import {
  telemetryConfig,
  telemetryContextProperties,
  telemetryUserProperties,
} from "./config";
import {
  LANDING_CALCULATOR_EVENT,
  landingCalculatorEvent,
  landingCtaProperties,
} from "./landing-events.js";
import { sanitizePosthogEvent } from "./posthog-privacy.js";
import { sanitizeTelemetryUrl } from "./privacy.js";

function currentTelemetryUrl() {
  return sanitizeTelemetryUrl(window.location.href, { output: "absolute" }) || window.location.origin;
}

function posthogOptions() {
  return {
    api_host: window.location.origin,
    rewriteRequestPath: (url) => {
      const paths = {
        "/i/v0/e/": "/_x/19a4/",
        "/e/": "/_x/27bf/",
        "/s/": "/_x/3d81/",
        "/flags/": "/_x/4c6e/",
        "/array/": "/_x/5ab2/",
        "/static/": "/_x/6f93/",
        "/api/conversations/v1/": "/_x/7c2e/"
      };

      const entry = Object.entries(paths).find(([original]) => url.pathname.startsWith(original));

      if (entry) {
        url.pathname = entry[1] + url.pathname.slice(entry[0].length);
      }

      return url;
    },
    defaults: "2026-01-30",
    loaded: applyIdentifiedState,
    capture_pageview: "history_change",
    // Autocapture stays enabled; future data-ph-capture-attribute-* properties require privacy review.
    autocapture: { capture_copied_text: false },
    mask_all_text: true,
    mask_all_element_attributes: true,
    disable_capture_url_hashes: true,
    get_current_url: currentTelemetryUrl,
    capture_exceptions: false,
    before_send: sanitizePosthogEvent,
    persistence: consentAccepted() ? "localStorage+cookie" : "memory",
    person_profiles: "identified_only",
    disable_session_recording: true,
    disable_surveys: true,
    disable_conversations: !consentAccepted(),
    advanced_disable_feature_flags: true,
  };
}

const INTERNAL_TRAFFIC_KEY = "fw_internal";

// Team members mark their browser with ?internal=1 (and clear it with ?internal=0)
// so their own visits can be filtered out of dashboards via is_internal.
function internalTraffic() {
  try {
    const flag = new URLSearchParams(window.location.search).get("internal");
    if (flag === "1") window.localStorage.setItem(INTERNAL_TRAFFIC_KEY, "1");
    if (flag === "0") window.localStorage.removeItem(INTERNAL_TRAFFIC_KEY);
    return window.localStorage.getItem(INTERNAL_TRAFFIC_KEY) === "1";
  } catch (_error) {
    return false;
  }
}

function registerInternalTraffic(instance = posthog) {
  if (internalTraffic()) {
    instance.register({ is_internal: true });
  } else {
    instance.unregister("is_internal");
  }
}

// Conversations stay off until the visitor accepts analytics, and PostHog hands its remote
// config to each extension only once. Keep that result so a late start can replay it.
let conversationsRemoteConfig;

function rememberConversationsRemoteConfig(instance = posthog) {
  const conversations = instance.conversations;
  if (!conversations) return;

  const onRemoteConfig = conversations.onRemoteConfig.bind(conversations);
  conversations.onRemoteConfig = (result) => {
    conversationsRemoteConfig = result;
    return onRemoteConfig(result);
  };
}

function startConversations(instance = posthog) {
  instance.set_config({ disable_conversations: false });

  if (conversationsRemoteConfig) {
    instance.conversations.onRemoteConfig(conversationsRemoteConfig);
  }
}

/**
 * Start Conversations when it never loaded and wait until it can send. The support form
 * calls it for the visitor's own help request, including before they accept analytics.
 */
export async function enableConversations() {
  const conversations = posthogInitialized && posthog.conversations;
  if (!conversations) return false;

  startConversations();

  for (let attempt = 0; attempt < 100 && !conversations.isAvailable(); attempt++) {
    await new Promise((resolve) => setTimeout(resolve, 50));
  }

  return conversations.isAvailable();
}

function applyIdentifiedState(instance = posthog) {
  if (consentAccepted()) {
    instance.set_config({ persistence: "localStorage+cookie" });
    startConversations(instance);
  }

  const previousUserId = instance.get_property("$user_id");
  if (previousUserId && previousUserId !== telemetryConfig.currentUserId) {
    instance.reset();
  }

  const previousOrganizationId = instance.getGroups().organization;
  if (previousOrganizationId && previousOrganizationId !== telemetryConfig.currentOrganizationId) {
    instance.resetGroups();
  }

  instance.register(telemetryContextProperties());
  registerInternalTraffic(instance);

  if (!consentAccepted()) {
    return;
  }

  if (telemetryConfig.currentUserId) {
    instance.identify(telemetryConfig.currentUserId, telemetryUserProperties);
  }

  if (telemetryConfig.currentOrganizationId) {
    if (telemetryConfig.currentOrganizationPlan) {
      instance.group("organization", telemetryConfig.currentOrganizationId, {
        plan: telemetryConfig.currentOrganizationPlan
      });
    } else {
      instance.group("organization", telemetryConfig.currentOrganizationId);
    }
  }

  // Opt-in may capture the initial pageview immediately, so identify and group first.
  // The stored opt-in survives page loads; repeating it would send $opt_in on every page.
  if (!instance.has_opted_in_capturing()) {
    instance.opt_in_capturing();
  }
}

function telemetryResetForm(element) {
  if (!(element instanceof HTMLFormElement)) {
    return null;
  }

  return element.dataset.posthogResetOnSubmit === "true" ? element : null;
}

let landingCtaTrackingInstalled = false;

/** Install the delegated, semantic landing CTA tracker once. */
export function installLandingCtaTracking() {
  if (landingCtaTrackingInstalled) return;
  landingCtaTrackingInstalled = true;

  document.addEventListener("click", (event) => {
    if (!telemetryConfig.posthogEnabled || !telemetryConfig.posthogApiKey ||
      !consentAccepted() || !(event.target instanceof Element)) return;
    const element = event.target.closest("[data-landing-cta]");
    if (!element || !element.closest('[data-landing-page="true"]')) return;
    const properties = landingCtaProperties(element.dataset);
    if (properties) {
      try {
        posthog.capture("landing_cta_clicked", properties);
      } catch (_error) {
        // Analytics must never interfere with the CTA's navigation.
      }
    }
  });
}

let landingCalculatorTrackingInstalled = false;

/** Report the cost calculator's steps and result, which the page announces as DOM events. */
export function installLandingCalculatorTracking() {
  if (landingCalculatorTrackingInstalled) return;
  landingCalculatorTrackingInstalled = true;

  document.addEventListener(LANDING_CALCULATOR_EVENT, (event) => {
    if (!telemetryConfig.posthogEnabled || !telemetryConfig.posthogApiKey || !consentAccepted()) return;
    const calculatorEvent = landingCalculatorEvent(event.detail);
    if (calculatorEvent) {
      try {
        posthog.capture(calculatorEvent.name, calculatorEvent.properties);
      } catch (_error) {
        // Analytics must never interfere with the calculator.
      }
    }
  });
}

let posthogInitialized = false;

export function bootPosthog() {
  if (!telemetryConfig.posthogEnabled || !telemetryConfig.posthogApiKey) {
    return;
  }

  rememberConversationsRemoteConfig();
  posthog.init(telemetryConfig.posthogApiKey, posthogOptions());
  posthogInitialized = true;
}

export function acceptPosthog() {
  if (!telemetryConfig.posthogEnabled || !telemetryConfig.posthogApiKey) {
    return;
  }

  if (posthogInitialized) {
    applyIdentifiedState();
  } else {
    bootPosthog();
  }
}

export function optOutPosthog() {
  if (!posthogInitialized) return;
  // reset() replays the remote config, which would start Conversations again and store its id.
  posthog.set_config({ disable_conversations: true });
  posthog.reset();
  posthog.opt_out_capturing();
}

function resetPosthog() {
  posthog.reset();
  // reset() drops super properties; keep the team-browser marker after logout.
  registerInternalTraffic();
}

export function installPosthogLogoutReset() {
  document.addEventListener(
    "submit",
    (event) => {
      if (telemetryResetForm(event.target)) {
        resetPosthog();
      }
    },
    true,
  );
}
