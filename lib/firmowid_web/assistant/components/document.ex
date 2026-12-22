defmodule FirmowidWeb.Assistant.Components.Document do
  @moduledoc """
  An existing invoice the assistant showed: a card in the conversation and its document in a
  panel beside it. Both take a document from `Presentation.documents/2`.
  """
  use FirmowidWeb, :html

  alias FirmowidUI.Components.Button
  alias FirmowidUI.Components.Link
  alias FirmowidWeb.Assistant.Components.Records
  alias FirmowidWeb.Assistant.Components.SidePanel
  alias Phoenix.LiveView.Rendered

  attr :id, :string, required: true, doc: "The tool call that showed the invoice."
  attr :document, :map, required: true
  attr :open?, :boolean, required: true, doc: "Whether the panel shows this document."

  @doc "Renders the card: what the invoice is, then the preview and the download of its document."
  @spec card(map()) :: Rendered.t()
  def card(assigns) do
    ~H"""
    <section
      id={"assistant-document-#{@id}"}
      class={[
        "flex flex-col gap-2 rounded-lg border px-4 pbs-2 pbe-3",
        if(@open?, do: "border-grey-400", else: "border-grey-200")
      ]}
      aria-label={title(@document)}
    >
      <Records.preview record={@document} />
      <p :if={@document.format == :none} class="text-sm text-grey-600">
        {gettext("This invoice has no document.")}
      </p>
      <div :if={@document.format != :none} class="flex items-center justify-end gap-2">
        <Button.button
          type="button"
          variant="outline"
          size="small"
          class="pointer-coarse:min-block-11"
          phx-click="invoice_open"
          phx-value-call={@id}
          aria-expanded={to_string(@open?)}
          aria-controls="assistant-invoice-panel"
        >
          <Lucideicons.panel_right class="size-4" aria-hidden="true" />
          {if @open?, do: gettext("Hide"), else: gettext("Preview")}
        </Button.button>
        <.download id={"assistant-download-#{@id}"} document={@document} />
      </div>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :document, :map, required: true
  attr :error, :string, default: nil, doc: "Why the last download failed."
  attr :class, :any, default: nil, doc: "Where the panel sits: beside the chat or over it."

  @doc "Renders the open document; pressing it opens the file in a new tab, where it can be zoomed."
  @spec panel(map()) :: Rendered.t()
  def panel(assigns) do
    ~H"""
    <SidePanel.side_panel title={title(@document)} class={@class}>
      <:actions><.download id={"assistant-panel-download-#{@id}"} document={@document} /></:actions>
      <p :if={@error} class="mbe-2 text-sm/5 text-brick-700" role="alert">{@error}</p>
      <Link.link
        kind="unstyled"
        redirect={@document.preview_url}
        target="_blank"
        rel="noopener"
        class="block"
        aria-label={gettext("Open invoice preview in a new tab")}
      >
        <img
          :if={@document.format == :image}
          src={@document.preview_url}
          alt=""
          class="mx-auto max-inline-full"
        />
        <div
          :if={@document.format == :pdf}
          id={"assistant-pdf-#{@id}"}
          data-pdf-url={@document.preview_url}
          phx-update="ignore"
          phx-hook="PDFViewer"
          class="overflow-hidden bg-white"
        >
          <p
            data-pdf-loading
            class="flex items-center justify-center gap-2 p-8 text-sm text-grey-600"
            role="status"
          >
            <Lucideicons.loader_circle class="size-4 motion-safe:animate-spin" aria-hidden="true" />
            {gettext("Loading document...")}
          </p>
          <p data-pdf-error class="p-8 text-center text-sm text-brick-700" role="alert" hidden>
            {gettext("Could not generate the PDF.")}
          </p>
        </div>
      </Link.link>
    </SidePanel.side_panel>
    """
  end

  attr :id, :string, required: true
  attr :document, :map, required: true

  # The server renders a PDF in a few seconds, so its button shows the wait; a photo is a file.
  defp download(%{document: %{format: :pdf}} = assigns) do
    ~H"""
    <Button.button
      id={@id}
      type="button"
      variant="outline"
      size="small"
      class="pointer-coarse:min-block-11"
      phx-hook="DownloadPdf"
      data-download-url={@document.download_url}
    >
      <span data-download-idle class="flex items-center gap-1.5">
        <Lucideicons.download class="size-4" aria-hidden="true" />{gettext("Download")}
      </span>
      <span data-download-loading class="hidden items-center gap-1.5">
        <Lucideicons.loader_circle class="size-4 motion-safe:animate-spin" aria-hidden="true" />{gettext(
          "Downloading…"
        )}
      </span>
    </Button.button>
    """
  end

  defp download(assigns) do
    ~H"""
    <Link.link
      id={@id}
      kind="button"
      variant="outline"
      size="small"
      class="pointer-coarse:min-block-11"
      redirect={@document.download_url}
      download
    >
      <Lucideicons.download class="size-4" aria-hidden="true" />{gettext("Download")}
    </Link.link>
    """
  end

  defp title(document), do: "#{document.kind} #{document.label}"
end
