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

// While a view transition runs, the browser gives every click to the document instead of what is
// under the pointer. A press ends the transition, and its click goes on to where it was aimed.
function aimClick(event) {
  if (event.target !== document.documentElement) return;
  const { clientX, clientY, ctrlKey, metaKey, shiftKey } = event;
  event.stopPropagation();
  document
    .elementFromPoint(clientX, clientY)
    ?.dispatchEvent(
      new MouseEvent("click", { bubbles: true, cancelable: true, ctrlKey, metaKey, shiftKey }),
    );
}

function keepClicks(transition) {
  const press = () => {
    transition.skipTransition();
    window.addEventListener("click", aimClick, { capture: true, once: true });
  };

  window.addEventListener("pointerdown", press, { capture: true, once: true });
  const over = () => window.removeEventListener("pointerdown", press, { capture: true });
  transition.finished.then(over, over);
}

// Lets a view cross-fade into what replaces it: pushed with `dispatch: :before`, the "cross-fade"
// event makes the patch it came with a view transition (its duration is in app.css). The browser
// runs that patch a frame later, and LiveView needs patches applied in the order they came, so one
// that arrives in between waits for it.
function crossFadingPatches() {
  let fade = false;
  let fading = null;

  window.addEventListener("phx:cross-fade", () => (fade = true));

  return (start) => {
    if (fade && document.startViewTransition) {
      const transition = document.startViewTransition(start);
      // Rejects when the transition is skipped, as in a hidden tab; the patch runs all the same.
      transition.ready.catch(() => {});
      const patched = transition.updateCallbackDone;
      const done = () => {
        if (fading === patched) fading = null;
      };
      fading = patched;
      patched.then(done, done);
      keepClicks(transition);
    } else if (fading) {
      fading.then(start, start);
    } else {
      start();
    }

    fade = false;
  };
}

export function startLiveSocket(hooks) {
  const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content");

  const liveSocket = new LiveSocket("/live", Socket, {
    longPollFallbackMs: 2500,
    params: () => connectParams(csrfToken),
    hooks,
    dom: {
      onDocumentPatch: crossFadingPatches(),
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

  // A patch link clicked after the socket connects but before the main view joins would make
  // LiveView push the patch to a channel that cannot take it yet; it then reloads the current
  // page instead of opening the link. Until the view joins, keep LiveView's link handler out
  // and let the browser follow the href, as it does before the socket connects. Only clicks
  // LiveView would take over are stopped (its window click listener in live_socket.ts, which
  // connect() binds after this one); a new tab or a download goes on as before.
  window.addEventListener("click", (event) => {
    const main = liveSocket.main;
    if (!main || main.isConnected() || !liveSocket.isConnected()) return;
    if (event.ctrlKey || event.shiftKey || event.metaKey || event.button === 1) return;
    if (!(event.target instanceof Element)) return;

    const link = event.target.closest('[data-phx-link="patch"]');
    if (!link || link.hasAttribute("download")) return;

    const target = link.getAttribute("target") || "";
    if (target.toLowerCase() === "_blank" || (target !== "" && !target.startsWith("_"))) return;

    event.stopImmediatePropagation();
  });

  // A form marked data-submit-once posts only once. Its sign-in renews the session and with it
  // the CSRF token, so posting the same page again while the next one loads (Enter after the code
  // sent itself, a double click) fails with an invalid token although the first post signed in.
  // LiveView guards only the forms it submits itself. A page restored from the back-forward cache
  // starts afresh: LiveView reloads it.
  const submittedForms = new WeakSet();
  window.addEventListener(
    "submit",
    (event) => {
      const form = event.target;
      if (!(form instanceof HTMLFormElement) || !form.hasAttribute("data-submit-once")) return;

      if (submittedForms.has(form)) event.preventDefault();
      else submittedForms.add(form);
    },
    true,
  );

  // connect if there are any LiveViews on the page
  liveSocket.connect();

  // expose liveSocket on window for web console debug logs and latency simulation:
  // >> liveSocket.enableDebug()
  // >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
  // >> liveSocket.disableLatencySim()
  window.liveSocket = liveSocket;

  return liveSocket;
}
