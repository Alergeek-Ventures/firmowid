import { forgetAdClick, rememberAdClick } from "./telemetry/ad_click";
import { consentAccepted, consentRejected } from "./telemetry/consent";
import { internalTraffic } from "./telemetry/internal";
import {
  acceptPosthog,
  bootPosthog,
  optOutPosthog
} from "./telemetry/posthog";
import {
  disableSentryReplay,
  enableSentryReplay,
  initSentry
} from "./telemetry/sentry";

export function initTelemetry() {
  initSentry();
  // The team-browser switch is ours, not PostHog's: honour ?internal=1 and ?internal=0
  // even when PostHog never boots.
  internalTraffic();

  if (consentRejected()) {
    return;
  }

  bootPosthog();

  if (consentAccepted()) {
    enableSentryReplay();
    rememberAdClick();
  }
}

export function acceptTelemetry() {
  enableSentryReplay();
  acceptPosthog();
  rememberAdClick();
}

export function optOutTelemetry() {
  disableSentryReplay();
  optOutPosthog();
  forgetAdClick();
}
