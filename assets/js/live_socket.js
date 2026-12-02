// LiveView setup shared by app.js (the application) and landing.js (public pages).
// Each bundle passes only the hooks its pages render.

import "phoenix_html";
import { Socket } from "phoenix";
import { LiveSocket } from "phoenix_live_view";
import topbar from "topbar";

import { consentStatus } from "./telemetry/consent";
import { internalTraffic } from "./telemetry/internal";
import { sanitizeTelemetryUrl } from "./telemetry/privacy";

// The LiveView socket carries no referer or cookies, so it passes what the page view needs.
// The path is already sanitized here and sanitized again on the server.
function referrerPath() {
  if (!document.referrer) return null;

  try {
    if (new URL(document.referrer).origin !== window.location.origin) return null;
  } catch (_error) {
    return null;
  }

  return sanitizeTelemetryUrl(document.referrer, { output: "pathname" }) || null;
}

function connectParams(csrfToken) {
  const params = {
    _csrf_token: csrfToken,
    timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
    referrer_path: referrerPath(),
    consent: consentStatus(),
    is_internal: internalTraffic(),
  };

  // The parameters travel with the socket, so leave out the ones this page has no value for.
  return Object.fromEntries(
    Object.entries(params).filter(([, value]) => value !== null && value !== undefined && value !== ""),
  );
}

export function startLiveSocket(hooks) {
  const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content");

  const liveSocket = new LiveSocket("/live", Socket, {
    longPollFallbackMs: 2500,
    params: () => connectParams(csrfToken),
    hooks,
    dom: {
      // A loaded avatar stays shown when LiveView patches it (the mark is set in the root layout).
      onBeforeElUpdated(from, to) {
        if (from.hasAttribute("data-loaded") && from.getAttribute("src") === to.getAttribute("src")) {
          to.setAttribute("data-loaded", from.getAttribute("data-loaded"));
        }
      },
    },
  });

  // Show progress bar on live navigation and form submits
  topbar.config({ barColors: { 0: "#29d" }, shadowColor: "rgba(0, 0, 0, .3)" });
  window.addEventListener("phx:page-loading-start", (_info) => topbar.show(300));
  window.addEventListener("phx:page-loading-stop", (_info) => topbar.hide());

  window.addEventListener("phx:js-exec", ({ detail }) => {
    document.querySelectorAll(detail.to).forEach((el) => {
      liveSocket.execJS(el, el.getAttribute(detail.attr));
    });
  });

  // connect if there are any LiveViews on the page
  liveSocket.connect();

  // expose liveSocket on window for web console debug logs and latency simulation:
  // >> liveSocket.enableDebug()
  // >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
  // >> liveSocket.disableLatencySim()
  window.liveSocket = liveSocket;

  return liveSocket;
}
