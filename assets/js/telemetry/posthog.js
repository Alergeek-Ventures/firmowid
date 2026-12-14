import posthog from "posthog-js";

import { consentAccepted } from "./consent";
import { internalTraffic } from "./internal";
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

// Every URL a recording stores goes through `maskCapturedNetworkRequestFn`: the page address
// in Meta, $pageview and $url_changed events and JSON-LD; it would also mask the network
// plugin's requests, which is not installed. The sanitizer drops the query and hash and redacts
// UUID/hex ids plus the segment after resetuj-haslo, potwierdz-email, zaloguj-kodem, faktura, logotypy and
// delegacje (except delegacje/dodaj); a URL it cannot
// read becomes just the page origin, so a recording never keeps a token or a full address.
function maskRecordingUrl(url) {
  return sanitizeTelemetryUrl(url, { output: "absolute" }) || window.location.origin;
}

function maskCapturedNetworkRequest(request) {
  return { ...request, name: maskRecordingUrl(request.name) };
}

// rrweb would otherwise mask every attribute value, which also removes the class names a replay
// needs to look like the page. Keep only what carries layout: class for CSS, `_cssText` for an
// inlined stylesheet, and the geometry attributes rrweb puts on a blocked element's placeholder
// (`rr_width`, `rr_height`, `rr_left`, `rr_top`, and their optional position/transform/display).
// Everything else, including any other rr_* value such as `rr_src` or `rr_dataURL`, keeps its
// length but loses its value — inline styles can hold a `url(data:…)` screenshot, so they are
// masked like every other value.
const RECORDING_LAYOUT_ATTRIBUTES = new Set([
  "class",
  "_cssText",
  "rr_width",
  "rr_height",
  "rr_left",
  "rr_top",
  "rr_position",
  "rr_transform",
  "rr_display",
]);

function maskRecordingAttribute(name, value) {
  if (typeof value !== "string" || value === "") return value;
  if (RECORDING_LAYOUT_ATTRIBUTES.has(name)) return value;
  return "*".repeat(value.length);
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
        "/static/": "/_x/6f93/"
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
    // Network performance entries carry addresses rrweb only partly masks; a recording does not
    // need them. This form turns network timing off in the recorder while leaving web vitals to
    // the project's remote setting, unlike `false`, which would also stop web vitals outside
    // recordings (see the installed posthog-js).
    capture_performance: { network_timing: false },
    // The SDK defaults to "fallback": it prefers /static/<version>/ and then retries the mutable
    // unversioned alias. `true` keeps only the versioned path, the files matching this SDK.
    strict_script_versioning: true,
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
    // One masking rule for every page, following the Sentry replay config: all text and inputs
    // masked, attributes limited to layout by maskAttributeFn, media and the telemetry script
    // blocked, no console, network headers, bodies or canvas. Client values win over the project's
    // remote config.
    session_recording: {
      maskAllInputs: true,
      maskTextSelector: "*",
      maskAttributeFn: maskRecordingAttribute,
      maskCapturedNetworkRequestFn: maskCapturedNetworkRequest,
      blockSelector: "img, svg, video, audio, canvas, iframe, object, embed, script[data-telemetry-config='true']",
      recordHeaders: false,
      recordBody: false,
      recordCrossOriginIframes: false,
      captureCanvas: { recordCanvas: false },
    },
    enable_recording_console_log: false,
    disable_surveys: true,
    // Support requests go through the server (see FirmowidWeb.Support.Components.Form).
    disable_conversations: true,
    advanced_disable_feature_flags: true,
  };
}

function registerInternalTraffic(instance = posthog) {
  if (internalTraffic()) {
    instance.register({ is_internal: true });
  } else {
    instance.unregister("is_internal");
  }
}

// Session recording follows the switch and the visitor's consent, and runs only where the server
// marks the page as recordable: a signed-in organization member inside the application, never a
// superuser or an impersonated session, and never the public, registration, sign-in, confirmation
// or admin pages (see FirmowidWeb.Infrastructure.Hooks.SessionRecording). A sign-out is a full
// page load, so the recording ends with the page. Team browsers marked with ?internal=1 never
// record.
function recordingAllowed() {
  return telemetryConfig.analyticsLocationAndRecordings &&
    telemetryConfig.sessionRecording &&
    consentAccepted() &&
    !telemetryConfig.publicMarketing &&
    Boolean(telemetryConfig.currentUserId) &&
    !internalTraffic();
}

function applyIdentifiedState(instance = posthog) {
  if (consentAccepted()) {
    instance.set_config({ persistence: "localStorage+cookie" });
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

  // Start without an override: the project's sampling, triggers and minimum duration still apply,
  // and init keeps `disable_session_recording`, so nothing stored can begin a recording on its own.
  if (recordingAllowed()) {
    instance.startSessionRecording();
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
  posthog.stopSessionRecording();
  posthog.reset();
  posthog.opt_out_capturing();
}

/**
 * The id of this session's recording, for a support request; empty when nothing records. The
 * server builds the link: `get_session_replay_url` would point at this site, PostHog's api_host.
 */
export function recordedSessionId() {
  if (!posthogInitialized || !posthog.sessionRecordingStarted()) return "";
  return posthog.get_session_id();
}

/**
 * Whether the help form can record this tab when the member asks it to. The click is the consent
 * (see the privacy policy), so it does not wait for the cookie banner, but it keeps every other
 * rule of `recordingAllowed`: only where the server marks the page recordable, never in the team's
 * browsers or after the member opted out of analytics.
 */
export function recordingOnRequestAvailable() {
  return posthogInitialized &&
    telemetryConfig.analyticsLocationAndRecordings &&
    telemetryConfig.sessionRecording &&
    !telemetryConfig.publicMarketing &&
    Boolean(telemetryConfig.currentUserId) &&
    !internalTraffic() &&
    !posthog.has_opted_out_capturing();
}

/**
 * Records this tab for a support request, past the project's sampling and triggers. Returns
 * whether this call started the recording: one that was already running is not the form's to stop.
 */
export function startRecordingOnRequest() {
  if (posthog.sessionRecordingStarted()) return false;
  posthog.startSessionRecording(true);
  return true;
}

export function stopRecordingOnRequest() {
  posthog.stopSessionRecording();
}

/** The id of the session a recording on request belongs to. */
export function currentSessionId() {
  return posthog.get_session_id();
}

export function resetPosthog() {
  posthog.reset();
  // reset() drops super properties; keep the page's surface and the team-browser marker.
  posthog.register(telemetryContextProperties());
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
