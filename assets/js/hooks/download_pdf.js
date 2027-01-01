// Phoenix's send_download percent-encodes a name with characters outside the
// unreserved set and repeats it as `filename*`, which is the one to decode.
const downloadFilename = (contentDisposition) => {
  const encoded = contentDisposition.match(/filename\*=utf-8''([^;]+)/i);
  if (encoded) return decodeURIComponent(encoded[1]);

  const plain = contentDisposition.match(/filename="?([^"]+)"?/);
  return plain ? plain[1] : "faktura.pdf";
};

export const DownloadPdf = {
  mounted() {
    this.el.addEventListener("click", (e) => {
      e.preventDefault();
      e.stopPropagation();
      const btn = this.el;
      const idle = btn.querySelector("[data-download-idle]");
      const loading = btn.querySelector("[data-download-loading]");
      const url = btn.dataset.downloadUrl;
      const modalId = btn.dataset.modalId;
      const successEvent = btn.dataset.downloadSuccessEvent;
      const target = btn.dataset.downloadTarget;
      const push = (event, payload) =>
        target ? this.pushEventTo(target, event, payload) : this.pushEvent(event, payload);

      if (idle) idle.classList.add("hidden");
      if (loading) {
        loading.classList.remove("hidden");
        loading.classList.add("inline-flex");
      }
      btn.disabled = true;

      fetch(url)
        .then((r) => {
          if (!r.ok) {
            throw Object.assign(new Error(`Download failed: ${r.status}`), { status: r.status });
          }
          // Once the session has expired, the request is redirected to the sign-in page, which
          // answers 200. Every download names its file in this header; a page does not have it.
          const contentDisposition = r.headers.get("content-disposition");
          if (!contentDisposition) throw new Error("Download failed: the response is not a file");

          const filename = downloadFilename(contentDisposition);
          return r.blob().then((blob) => ({ blob, filename }));
        })
        .then(({ blob, filename }) => {
          const a = document.createElement("a");
          a.href = URL.createObjectURL(blob);
          a.download = filename;
          document.body.appendChild(a);
          a.click();
          a.remove();
          URL.revokeObjectURL(a.href);

          const modal = document.getElementById(modalId);
          if (modal) {
            window.liveSocket.execJS(modal, modal.dataset.cancel);
          }

          if (successEvent) push(successEvent, {});
        })
        .catch(({ status }) => {
          push("pdf-download-error", { status });
        })
        .finally(() => {
          if (idle) idle.classList.remove("hidden");
          if (loading) {
            loading.classList.add("hidden");
            loading.classList.remove("inline-flex");
          }
          btn.disabled = false;
        });
    });
  },
};
