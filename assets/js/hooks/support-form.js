import posthog from "posthog-js";

import { enableConversations } from "../telemetry/posthog";

export const SupportForm = {
  mounted() {
    this.handleEvent("support:submit", async ({ message, email }) => {
      // Start Conversations for the visitor's own support request when analytics consent is
      // pending. Without PostHog on the page (cookies rejected earlier) it stays unavailable.
      if (!posthog.conversations?.isAvailable()) {
        await enableConversations();
      }

      if (!posthog.conversations?.isAvailable()) {
        this.pushEventTo(this.el, "support_ticket_failed", { reason: "unavailable" });
        return;
      }

      try {
        const response = await posthog.conversations.sendMessage(message, { email }, true);

        if (!response) {
          this.pushEventTo(this.el, "support_ticket_failed", { reason: "failed" });
          return;
        }

        this.el.querySelector("textarea").value = "";
        this.pushEventTo(this.el, "support_ticket_sent", { ticket_id: response.ticket_id });
      } catch (error) {
        console.warn("PostHog Support ticket creation failed", error);
        this.pushEventTo(this.el, "support_ticket_failed", { reason: "failed" });
      }
    });
  },
};
