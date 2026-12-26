import { version as pdfjsVersion } from "pdfjs-dist/package.json";

const MAX_PAGE_PIXELS = 16_000_000;
const MAX_DOCUMENT_PIXELS = 64_000_000;

export const PDFViewer = {
  mounted() {
    this.loadPdf();
  },

  updated() {
    this.loadPdf();
  },

  async loadPdf() {
    if (this.loaded === true) {
      return;
    }

    const errorMessage = findErrorMessage(this.el);

    try {
      await renderPdf(this.el, this.el.getAttribute("data-pdf-url"));
      this.loaded = true;
    } catch (error) {
      console.error("Error rendering PDF:", error);
      showErrorMessage(this.el, errorMessage);
    }
  },
};

/** Shows the viewer's message in place of a photo that did not load. */
export const PhotoViewer = {
  mounted() {
    const photo = this.el.querySelector("img");
    const showError = () => showErrorMessage(this.el, findErrorMessage(this.el));

    // The photo may have failed before the hook mounted.
    if (photo.complete && photo.naturalWidth === 0) showError();
    else photo.addEventListener("error", showError, { once: true });
  },
};

/** The hidden message the server renders in the viewer. Find it before rendering, which clears the viewer. */
export function findErrorMessage(container) {
  return container.querySelector("[data-pdf-error]");
}

/** Shows only the message from `findErrorMessage`, in place of the document. */
export function showErrorMessage(container, errorMessage) {
  if (errorMessage) {
    errorMessage.hidden = false;
    container.replaceChildren(errorMessage);
  }
}

/** Renders every page of the PDF at `pdfPath` as canvases filling `container`'s width. */
export async function renderPdf(container, pdfPath) {
  // The `esbuild pdfjs` profile serves PDF.js separately, so only the viewer downloads it.
  // The version query stops browsers from reusing a module or worker cached from another release.
  const pdfjsLib = await import(`/assets/pdfjs/pdf.min.mjs?v=${pdfjsVersion}`);
  pdfjsLib.GlobalWorkerOptions.workerSrc = `/assets/pdfjs/pdf.worker.min.mjs?v=${pdfjsVersion}`;

  const pdfDocument = await pdfjsLib.getDocument({ url: pdfPath, wasmUrl: "/assets/pdfjs/" }).promise;

  const renderPage = (pageNum) => {
    return pdfDocument.getPage(pageNum).then((pdfPage) => {
      const baseViewport = pdfPage.getViewport({ scale: 1 });
      const pixelBudget = Math.min(MAX_PAGE_PIXELS, MAX_DOCUMENT_PIXELS / pdfDocument.numPages);
      const renderScale = Math.min(2, Math.sqrt(pixelBudget / (baseViewport.width * baseViewport.height)));
      let viewport = pdfPage.getViewport({ scale: renderScale });
      const aspectRatio = viewport.width / viewport.height;

      const canvas = document.createElement("canvas");
      canvas.width = viewport.width;
      canvas.height = viewport.height;
      canvas.style.width = `${container.clientWidth}px`;
      canvas.style.height = `${container.clientWidth / aspectRatio}px`;
      container.appendChild(canvas);

      const ctx = canvas.getContext("2d");

      return pdfPage.render({
        canvasContext: ctx,
        viewport: viewport,
      }).promise;
    });
  };

  container.innerHTML = "";
  for (let pageNum = 1; pageNum <= pdfDocument.numPages; pageNum++) {
    await renderPage(pageNum);
  }
}
