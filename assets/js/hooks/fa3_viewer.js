import { findErrorMessage, renderPdf, showErrorMessage } from "./pdf_viewer";

// The Ministry's stylesheet links Google Fonts, which would tell Google the visitor's
// IP address. The preview swaps those links for our stylesheet, which serves the same
// families from priv/static/fonts.
const FONT_STYLESHEET_URL = "/fonts/ksef-faktura.css";
const XHTML_NAMESPACE = "http://www.w3.org/1999/xhtml";

// The storage answers for a missing file with XML of its own, which the stylesheet would print.
async function fetchText(url) {
  const response = await fetch(url);
  if (!response.ok) throw new Error(`HTTP ${response.status}`);
  return response.text();
}

/**
 * Shows a KSeF FA(3) invoice XML with the Ministry of Finance stylesheet. Browsers are
 * dropping XSLT (Chrome removed XSLTProcessor), so without it the hook shows the PDF Firmowid
 * renders from the same XML on the server.
 */
export const FA3Viewer = {
  async mounted() {
    const errorMessage = findErrorMessage(this.el);

    try {
      await this.showInvoice();
    } catch (error) {
      console.error("Error showing the invoice XML:", error);
      showErrorMessage(this.el, errorMessage);
    }
  },

  async showInvoice() {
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
      fetchText(templateUrl),
      fetchText(fa3Url),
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
    const fa3Html = processor.transformToDocument(content);
    this.replaceGoogleFonts(fa3Html);
    return fa3Html;
  },

  replaceGoogleFonts(fa3Document) {
    for (const link of fa3Document.querySelectorAll('link[href^="https://fonts.googleapis.com/"]')) {
      link.remove();
    }

    const link = fa3Document.createElementNS(XHTML_NAMESPACE, "link");
    link.setAttribute("rel", "stylesheet");
    link.setAttribute("href", FONT_STYLESHEET_URL);
    fa3Document.getElementsByTagName("head")[0].append(link);
  },
};
