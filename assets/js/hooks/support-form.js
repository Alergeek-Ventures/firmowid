import { lastEventId } from "@sentry/browser";
import { domToCanvas } from "modern-screenshot";

import {
  currentSessionId,
  recordedSessionId,
  recordingOnRequestAvailable,
  startRecordingOnRequest,
  stopRecordingOnRequest,
} from "../telemetry/posthog";
import { telemetryConfig } from "../telemetry/config";

// A recording on request outlives the form: the member may open other pages to show the
// problem, and the layout mounts the form again on each of them. The tab keeps it after a
// sign-out, so it belongs to the account that started it.
const RECORDING_KEY = "firmowid:support-recording";

function storedRecording() {
  let recording = null;
  try {
    recording = JSON.parse(sessionStorage.getItem(RECORDING_KEY));
  } catch (_error) {
    // An unreadable record is no recording.
  }
  if (recording?.userId === telemetryConfig.currentUserId) return recording;
  sessionStorage.removeItem(RECORDING_KEY);
  return null;
}

function storeRecording(recording) {
  if (recording) {
    sessionStorage.setItem(RECORDING_KEY, JSON.stringify({ ...recording, userId: telemetryConfig.currentUserId }));
  } else {
    sessionStorage.removeItem(RECORDING_KEY);
  }
}

// What the browser can tell the team about itself. The server lists only the keys it knows.
function browserContext() {
  const recording = storedRecording();

  return {
    user_agent: navigator.userAgent,
    viewport: `${window.innerWidth}×${window.innerHeight}`,
    screen: `${window.screen.width}×${window.screen.height} @${window.devicePixelRatio}x`,
    language: navigator.language,
    online: navigator.onLine,
    session_id: recording ? recording.sessionIds : recordedSessionId(),
    sentry_event_id: lastEventId(),
  };
}

const UNMASKED_INPUT_TYPES = new Set([
  "checkbox", "radio", "button", "submit", "reset", "hidden", "range", "color", "file", "image",
]);

function masked(text) {
  return "•".repeat(Math.min(text.length, 12));
}

// The screenshot shows the page as it is, except what the member typed or chose in a form
// field: passwords, account numbers and other values a page does not show as text.
function maskFormField(node) {
  if (node instanceof HTMLInputElement && !UNMASKED_INPUT_TYPES.has(node.type)) {
    const value = node.getAttribute("value");
    if (value) node.setAttribute("value", masked(value));
  } else if (node instanceof HTMLTextAreaElement) {
    node.textContent = masked(node.getAttribute("value") || node.textContent);
  } else if (node instanceof HTMLSelectElement) {
    for (const option of node.options) option.textContent = masked(option.textContent);
  }
}

export const SupportForm = {
  mounted() {
    this.modal = document.getElementById("support-modal");
    // A window that only takes files has no screenshot or recording, so it must not
    // resume or end the recording the general window keeps.
    const filesOnly = this.el.hasAttribute("data-files-only");

    // The form element hears the submit before LiveView's document listener reads the form.
    this.el.addEventListener("submit", (event) => {
      if (!(event.target instanceof HTMLFormElement)) return;
      event.target.querySelector("input[name='support[browser]']").value = JSON.stringify(browserContext());
    });

    this.el.addEventListener("click", (event) => {
      const action = event.target.closest("[data-support-action]")?.dataset.supportAction;
      if (action === "screenshot") this.takeScreenshot();
      if (action === "record") this.startRecording();
      if (action === "finish-recording") this.finishRecording();
      if (action === "discard-recording") this.discardRecording();
    });

    if (filesOnly) return;

    // The member may send from a page opened while the tab recorded, without clicking Done.
    this.handleEvent("support:sent", () => {
      const recording = storedRecording();
      if (recording?.state === "running" && recording.startedHere) stopRecordingOnRequest();
      storeRecording(null);
    });

    this.resumeRecording();
    this.init();
  },

  // A reconnected LiveView mounts the form on the server again.
  reconnected() {
    if (!this.el.hasAttribute("data-files-only")) this.init();
  },

  init() {
    this.pushEventTo(this.el, "support_init", {
      recording_available: recordingOnRequestAvailable(),
      recording: storedRecording()?.state || null,
    });
  },

  // A page loaded from scratch stops the recorder; a recording the member has not finished
  // starts again, in a new session when PostHog has no cookie to keep the old one. Where it
  // cannot start again, what it recorded so far goes with the message.
  resumeRecording() {
    const recording = storedRecording();
    if (recording?.state !== "running") return;

    if (recordingOnRequestAvailable()) {
      const startedHere = startRecordingOnRequest() || recording.startedHere;
      const sessionIds = [...new Set([...recording.sessionIds, currentSessionId()])];
      storeRecording({ ...recording, startedHere, sessionIds });
    } else {
      storeRecording({ ...recording, state: "done" });
    }
  },

  showModal() {
    this.liveSocket.execJS(this.modal, this.modal.getAttribute("phx-show"));
  },

  hideModal() {
    this.liveSocket.execJS(this.modal, this.modal.getAttribute("phx-remove"));
  },

  async takeScreenshot() {
    this.pushEventTo(this.el, "support_screenshot", { state: "taking" });
    try {
      // The picture is the part of the page the member sees: the page is drawn moved up by the
      // scroll, so only the window's height of it is drawn.
      const { scrollX, scrollY } = window;
      // The window without its scroll bars.
      const { clientWidth, clientHeight } = document.documentElement;
      const scale = Math.min(window.devicePixelRatio, 2);
      const view = await domToCanvas(document.body, {
        // Frames are other documents: the picture leaves them out, as rrweb does in recordings.
        filter: (node) => !(node instanceof Element && node.matches("#support-modal, [data-support-bar], iframe")),
        onCloneEachNode: (node) => {
          maskFormField(node);
          if (!(node instanceof HTMLElement)) return;
          // A copied subgrid hangs Chrome while it draws the picture; its children placed in the
          // parent grid directly look nearly the same.
          if (node.style.gridTemplateColumns.startsWith("subgrid") || node.style.gridTemplateRows.startsWith("subgrid")) {
            node.style.display = "contents";
          }
        },
        width: clientWidth,
        height: clientHeight,
        // The open dialog sets the body to the window's height; the page below it shows too.
        style: { height: "auto", overflow: "visible", margin: `${-scrollY}px 0 0 ${-scrollX}px` },
        backgroundColor: getComputedStyle(document.documentElement).backgroundColor,
        scale,
      });
      const blob = await new Promise((resolve) => view.toBlob(resolve, "image/png"));
      if (!blob) throw new Error("The screenshot is too large to draw");
      const file = new File([blob], "zrzut-ekranu.png", { type: "image/png" });
      this.uploadTo(this.el, "attachments", [file]);
      this.pushEventTo(this.el, "support_screenshot", { state: "taken" });
    } catch (_error) {
      this.pushEventTo(this.el, "support_screenshot", { state: "failed" });
    }
  },

  startRecording() {
    const message = this.el.querySelector("textarea[name='support[message]']")?.value || "";
    const startedHere = startRecordingOnRequest();
    storeRecording({ state: "running", startedHere, sessionIds: [currentSessionId()], message });
    this.pushEventTo(this.el, "support_recording", { state: "running" });
    this.hideModal();
  },

  // The tab may have opened other pages while it recorded, each with a new, empty form; the
  // message the member had begun comes back with the dialog.
  finishRecording() {
    const recording = storedRecording();
    if (recording?.startedHere) stopRecordingOnRequest();
    storeRecording({ ...recording, state: "done" });
    this.pushEventTo(this.el, "support_recording", { state: "done" });
    this.showModal();

    const textarea = this.el.querySelector("textarea[name='support[message]']");
    if (textarea && !textarea.value && recording?.message) {
      textarea.value = recording.message;
      textarea.dispatchEvent(new Event("input", { bubbles: true }));
    }
  },

  discardRecording() {
    const recording = storedRecording();
    if (recording?.state === "running" && recording.startedHere) stopRecordingOnRequest();
    storeRecording(null);
    this.pushEventTo(this.el, "support_recording", { state: null });
  },
};
