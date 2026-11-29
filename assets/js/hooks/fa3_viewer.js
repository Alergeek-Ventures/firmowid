import { renderPdf } from "./pdf_viewer";

/**
 * Shows a KSeF FA(3) invoice XML with the Ministry of Finance stylesheet. Browsers are
 * dropping XSLT (Chrome removed XSLTProcessor), so without it the hook shows the PDF Firmowid
 * renders from the same XML on the server.
 */
export const FA3Viewer = {
  async mounted() {
    if (typeof XSLTProcessor === "undefined") {
      // The preview scales an 800px-wide document, like the stylesheet's page below.
      this.el.style.width = "800px";
      this.el.classList.add("bg-white");
      await renderPdf(this.el, this.el.dataset.pdfUrl);
      return;
    }

    const templateUrl = "/templates/kseffaktura_fa(3).xsl";
    const fa3Url = this.el.dataset.fa3Url;

    const [template, fa3Content] = await Promise.all([
      fetch(templateUrl).then((response) => response.text()),
      fetch(fa3Url).then((response) => response.text()),
    ]);

    const fa3Html = this.transformDocument(template, fa3Content);
    fa3Html.body.style.userSelect = "none";
    fa3Html.body.style.margin = "0";
    fa3Html.body.style.padding = "32px";
    const srcDoc = this.serializeDocument(fa3Html);

    const iframe = document.createElement("iframe");
    iframe.className = "w-[800px] h-full";
    iframe.srcdoc = srcDoc;
    this.el.replaceChildren(iframe);

    iframe.addEventListener(
      "load",
      () => {
        this.el.style.height = `${iframe.contentDocument.body.scrollHeight + 32}px`;
      },
      { once: true },
    );
  },

  serializeDocument(document) {
    return new XMLSerializer().serializeToString(document);
  },

  transformDocument(template, content) {
    const parser = new DOMParser();
    template = parser.parseFromString(template, "application/xml");
    content = parser.parseFromString(content, "application/xml");

    const processor = new XSLTProcessor();
    processor.importStylesheet(template);
    return processor.transformToDocument(content);
  },
};
