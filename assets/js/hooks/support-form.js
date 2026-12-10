import { lastEventId } from "@sentry/browser";

import { recordedSessionId } from "../telemetry/posthog";

// What the browser can tell the team about itself. The server lists only the keys it knows.
function browserContext() {
  return {
    user_agent: navigator.userAgent,
    viewport: `${window.innerWidth}×${window.innerHeight}`,
    screen: `${window.screen.width}×${window.screen.height} @${window.devicePixelRatio}x`,
    language: navigator.language,
    online: navigator.onLine,
    session_id: recordedSessionId(),
    sentry_event_id: lastEventId(),
  };
}

export const SupportForm = {
  mounted() {
    // The form element hears the submit before LiveView's document listener reads the form.
    this.el.addEventListener("submit", () => {
      this.el.querySelector("input[name='support[browser]']").value = JSON.stringify(browserContext());
    });
  },
};
