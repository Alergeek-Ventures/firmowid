export const AssistantChat = {
  mounted() {
    this.storageKey = this.el.dataset.storageKey;
    // The full page shares the tab's conversation with the panel, but leaving it keeps the panel closed.
    this.page = "page" in this.el.dataset;
    if (this.page) sessionStorage.setItem(`${this.storageKey}:open`, "false");
    this.conversationId = this.el.dataset.conversationId;
    this.followingLatest = true;
    this.messageList = this.el.querySelector("#assistant-messages");
    this.input = this.el.querySelector("#assistant-input");
    this.newMessages = this.el.querySelector("#assistant-new-messages");
    this.send = this.el.querySelector("#assistant-send");
    this.input.value = sessionStorage.getItem(this.draftKey(this.conversationId)) || "";
    this.syncSend();

    this.storeDraft = () => {
      sessionStorage.setItem(this.draftKey(this.conversationId), this.input.value);
      this.syncSend();
    };
    this.onRestart = () => this.pushEvent("new_conversation", { path: window.location.pathname });
    this.onScroll = () => {
      const distanceFromBottom = this.messageList.scrollHeight - this.messageList.scrollTop - this.messageList.clientHeight;
      this.followingLatest = distanceFromBottom < 48;
      if (this.followingLatest) this.newMessages.hidden = true;
    };
    this.scrollToLatest = () => {
      this.followingLatest = true;
      this.followLatest();
      this.newMessages.hidden = true;
    };
    // Opening something in the conversation must not move what was clicked. LiveView applies the
    // toggled classes over the next frames, so their resizes are not followed; then the position
    // tells whether the reader is still at the latest message.
    this.onHoldScroll = (event) => {
      if (!event.target.closest("[data-holds-scroll]")) return;
      this.holdScroll = true;
      requestAnimationFrame(() =>
        requestAnimationFrame(() =>
          requestAnimationFrame(() => {
            this.holdScroll = false;
            this.onScroll();
          }),
        ),
      );
    };
    this.onKey = (event) => {
      if (event.key === "Escape" && !this.page && this.el.dataset.open === "true") {
        event.preventDefault();
        event.stopPropagation();
        this.pushEvent("close", {});
      }
      if (
        event.target === this.input &&
        event.key === "Enter" &&
        !event.shiftKey &&
        !event.isComposing &&
        matchMedia("(pointer: fine)").matches
      ) {
        event.preventDefault();
        if (!this.send.disabled) this.input.form.requestSubmit();
      }
    };
    this.updateViewportInset = () => {
      const viewport = window.visualViewport;
      const keyboard = viewport ? Math.max(0, window.innerHeight - viewport.height - viewport.offsetTop) : 0;
      const consent = document.getElementById("cookie-consent-banner");
      this.el.style.setProperty("--assistant-bottom-obstruction", `${Math.max(keyboard, consent?.offsetHeight || 0)}px`);
    };

    this.input.addEventListener("input", this.storeDraft);
    this.messageList.addEventListener("scroll", this.onScroll, { passive: true });
    this.el.addEventListener("keydown", this.onKey);
    this.el.addEventListener("click", this.onHoldScroll);
    this.el.addEventListener("assistant-restart", this.onRestart);
    this.newMessages.addEventListener("click", this.scrollToLatest);
    // The last focused element, also after it is disabled or removed.
    this.onFocus = (event) => (this.focused = event.target);
    this.el.addEventListener("focusin", this.onFocus);
    window.visualViewport?.addEventListener("resize", this.updateViewportInset);
    this.contentObserver = new ResizeObserver(() => {
      if (!this.holdScroll) this.followLatest();
    });
    this.contentObserver.observe(this.el.querySelector("#assistant-content"));
    this.consentObserver = new ResizeObserver(this.updateViewportInset);
    // The input ignores server updates, so its placeholder follows the form's data attributes.
    this.panelObserver = new ResizeObserver(() => this.syncPlaceholder());
    this.panelObserver.observe(this.el.querySelector("#assistant-panel"));
    const consent = document.getElementById("cookie-consent-banner");
    if (consent) this.consentObserver.observe(consent);

    this.handleEvent("assistant-token", ({ text }) => {
      const target = this.el.querySelector("#assistant-live-text");
      if (target) target.append(document.createTextNode(text));
      this.followLatest();
    });
    this.handleEvent("assistant-reset-stream", () => {
      const target = this.el.querySelector("#assistant-live-text");
      if (target) target.textContent = "";
      this.followLatest();
    });
    this.handleEvent("assistant-clear-draft", () => {
      this.syncConversation();
      this.input.value = "";
      sessionStorage.removeItem(this.draftKey(this.conversationId));
      this.syncSend();
    });
    // A question a page asked that was refused: it waits in the field, unless the person has a draft there.
    this.handleEvent("assistant-draft", ({ text }) => {
      this.syncConversation();
      if (this.input.value.trim() !== "") return;
      this.input.value = text;
      this.storeDraft();
    });
    this.handleEvent("assistant-sent", ({ conversation_id, source_id }) => {
      this.syncConversation();
      sessionStorage.removeItem(this.draftKey(source_id));
      sessionStorage.removeItem(this.draftKey(conversation_id));
      this.input.value = "";
      this.syncSend();
      this.scrollToLatest();
      this.input.focus({ preventScroll: true });
    });
    this.handleEvent("assistant-focus", ({ open }) => {
      requestAnimationFrame(() => {
        let target = this.input;
        if (!open) target = this.el.querySelector("#assistant-launcher");
        else if (this.el.dataset.historyOpen === "true") target = this.el.querySelector("#assistant-history-toggle");
        target.focus({ preventScroll: true });
      });
    });
    this.updateViewportInset();
    this.pushEvent("restore", {
      open: sessionStorage.getItem(`${this.storageKey}:open`) === "true",
      conversation_id: sessionStorage.getItem(`${this.storageKey}:conversation`),
    });
  },
  updated() {
    this.syncConversation();
    this.syncPlaceholder();
    this.syncSend();
    if (!this.page) sessionStorage.setItem(`${this.storageKey}:open`, this.el.dataset.open);
    sessionStorage.setItem(`${this.storageKey}:conversation`, this.conversationId);
    this.followLatest();
    this.keepPlanFocus();
  },
  // A plan that can no longer be approved loses its confirm button: focus moves to reject.
  keepPlanFocus() {
    if (!this.focused?.matches("[data-plan-approve]") || this.focused.isConnected) return;
    if (document.activeElement !== document.body) return;
    this.el.querySelector("[data-plan-reject]")?.focus({ preventScroll: true });
  },
  draftKey(id) {
    return `${this.storageKey}:${id}:draft`;
  },
  syncConversation() {
    const nextId = this.el.dataset.conversationId;
    if (nextId === this.conversationId) return;
    this.storeDraft();
    this.conversationId = nextId;
    this.input.value = sessionStorage.getItem(this.draftKey(nextId)) || "";
    this.syncSend();
    this.followingLatest = true;
    this.newMessages.hidden = true;
    const liveText = this.el.querySelector("#assistant-live-text");
    if (liveText) liveText.textContent = "";
  },
  // Sending needs text or a file, and an idle assistant with every file sent (`data-busy`);
  // both data attributes come from the server.
  syncSend() {
    const empty = this.input.value.trim() === "" && this.send.dataset.files !== "true";
    this.send.disabled = this.send.dataset.busy === "true" || empty;
  },
  syncPlaceholder() {
    const { placeholder, placeholderCompact } = this.input.form.dataset;
    // Narrower than the panel's 40rem container breakpoint.
    const compact = this.el.querySelector("#assistant-panel").offsetWidth < 640;
    this.input.placeholder = compact ? placeholderCompact : placeholder;
  },
  followLatest() {
    if (this.el.dataset.historyOpen === "true") {
      this.newMessages.hidden = true;
      return;
    }
    if (this.followingLatest) this.messageList.scrollTop = this.messageList.scrollHeight;
    else if (this.el.dataset.open === "true") this.newMessages.hidden = false;
  },
  destroyed() {
    this.input.removeEventListener("input", this.storeDraft);
    this.messageList.removeEventListener("scroll", this.onScroll);
    this.el.removeEventListener("keydown", this.onKey);
    this.el.removeEventListener("click", this.onHoldScroll);
    this.el.removeEventListener("assistant-restart", this.onRestart);
    this.newMessages.removeEventListener("click", this.scrollToLatest);
    this.el.removeEventListener("focusin", this.onFocus);
    window.visualViewport?.removeEventListener("resize", this.updateViewportInset);
    this.contentObserver.disconnect();
    this.consentObserver.disconnect();
    this.panelObserver.disconnect();
  },
};
