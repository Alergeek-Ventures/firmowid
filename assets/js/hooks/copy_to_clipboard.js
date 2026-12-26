export const CopyToClipboard = {
  mounted() {
    this.handleEvent("copy-to-clipboard", ({ text }) => {
      navigator.clipboard.writeText(text).catch((error) => {
        console.error("Failed to copy to clipboard", error);
      });
    });

    // Elements with data-copy-text, or data-copy-event for a text the server writes on demand,
    // copy on click, inside the user gesture, and swap [data-copy-label] for [data-copy-done]
    // only after the write succeeds.
    // Each click resets the status, so a failed attempt never shows an earlier success.
    if (this.el.dataset.copyText || this.el.dataset.copyEvent) {
      this.el.addEventListener("click", () => {
        this.showCopied(false);
        const copied = this.el.dataset.copyText;

        // Start from a resolved promise so a missing Clipboard API (old browser, plain HTTP)
        // lands in the catch below instead of throwing out of the click handler.
        Promise.resolve()
          .then(() => this.copy())
          .then(() => {
            this.copied = copied;
            this.showCopied(true);
          })
          .catch((error) => {
            console.error("Failed to copy to clipboard", error);
          });
      });
    }
  },

  // Another value in the same place has not been copied yet.
  updated() {
    if (this.el.dataset.copyText !== this.copied) this.showCopied(false);
  },

  copy() {
    const { copyText, copyEvent, copyId } = this.el.dataset;
    if (copyText) return navigator.clipboard.writeText(copyText);

    // Safari writes to the clipboard only while it handles the click, so it gets a promise of the
    // text: https://webkit.org/blog/10855/async-clipboard-api/
    const text = this.pushEvent(copyEvent, { id: copyId }).then(({ text }) => {
      if (!text) throw new Error("The server had nothing to copy");
      return new Blob([text], { type: "text/plain" });
    });

    return navigator.clipboard.write([new ClipboardItem({ "text/plain": text })]);
  },

  // Through LiveView, so that a later update of the page keeps the status.
  // The labels are looked up each time: LiveView may have patched them since mount.
  showCopied(copied) {
    const label = this.el.querySelector("[data-copy-label]");
    const done = this.el.querySelector("[data-copy-done]");

    if (label) this.js()[copied ? "addClass" : "removeClass"](label, "hidden");
    if (done) this.js()[copied ? "removeClass" : "addClass"](done, "hidden");
  },
};
