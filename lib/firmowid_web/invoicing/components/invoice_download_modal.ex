defmodule FirmowidWeb.Invoicing.Components.InvoiceDownloadModal do
  @moduledoc """
  The download button of an invoice page and the question it asks: which file, and whether the PDF
  includes the internal comment. Beside the PDF it offers:

    * on an invoice with a KSeF number, the document KSeF holds,
    * on a sales invoice with one, also its UPO (the official confirmation that KSeF accepted it),
    * on an invoice for a company in another EU country, the file for the client's accounting
      program (`Services.InvoiceUbl`).
  """
  use FirmowidWeb, :live_component

  import FirmowidWeb.DesignSystem.Components.Alert

  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  attr :download_path, :string, required: true
  attr :button_label, :string, required: true
  attr :archive?, :boolean, default: false
  attr :trigger_variant, :string, default: "tertiary"
  attr :trigger_size, :string, default: "small"

  attr :trigger_label, :string,
    default: nil,
    doc: "a short label always shown on the trigger instead of `button_label`"

  attr :e_invoice, :map,
    default: nil,
    doc:
      "the e-invoice file offered beside the PDF: its `path`, `check` (the result of `InvoiceUbl.check/2`), `ksef_code?` (whether the PDF has a KSeF code) and `delivery_country`, a name, when the file states one"

  attr :ksef_documents, :list,
    default: [],
    doc: "the documents of the invoice KSeF holds, from `ksef_documents/1`; the first one is chosen"

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       include_internal_note: true,
       archive?: false,
       trigger_label: nil,
       e_invoice: nil,
       ksef_documents: [],
       ksef_document_id: nil,
       file: "pdf",
       failed_status: nil
     )}
  end

  @impl true
  def render(assigns) do
    e_invoice? = assigns.e_invoice != nil and assigns.file == "xml"

    ksef_document =
      if assigns.file in ["ksef", "upo"],
        do:
          Enum.find(assigns.ksef_documents, &(&1.id == assigns.ksef_document_id)) ||
            List.first(assigns.ksef_documents)

    upo? = ksef_document != nil and assigns.file == "upo"

    form =
      to_form(
        %{
          "file" => assigns.file,
          "ksef_document" => ksef_document && ksef_document.id,
          "include_internal_note" => assigns.include_internal_note
        },
        as: :download
      )

    assigns =
      assign(assigns,
        modal_id: "invoice-download-modal-#{assigns.id}",
        form: form,
        choice?: assigns.e_invoice != nil or assigns.ksef_documents != [],
        ksef_document: ksef_document,
        e_invoice?: e_invoice?,
        upo?: upo?,
        problem: if(e_invoice?, do: problem(assigns.e_invoice.check)),
        without_upo?: upo? and ksef_document.upo == :sent_elsewhere
      )

    ~H"""
    <div>
      <FirmowidUI.Components.Button.button
        type="button"
        variant={@trigger_variant}
        size={@trigger_size}
        phx-click={show_modal(@modal_id)}
      >
        <%= if @trigger_label do %>
          <FirmowidUI.Components.FigmaIcon.figma_icon name="download" />
          <span>{@trigger_label}</span>
        <% else %>
          <Lucideicons.download />
          <span class="max-xl:sr-only">{@button_label}{if @archive?, do: " (ZIP)"}</span>
        <% end %>
      </FirmowidUI.Components.Button.button>

      <.modal id={@modal_id} size="large" on_cancel={hide_modal(@modal_id)}>
        <:header>
          <.modal_heading id={@modal_id} title={title(assigns)}>
            <%= if @choice? do %>
              {gettext("Choose the file to download.")}
            <% else %>
              {gettext("Choose whether to include the page with the internal comment.")}
            <% end %>
          </.modal_heading>
        </:header>
        <.form
          for={@form}
          id={"#{@modal_id}-form"}
          class="flex flex-col gap-6"
          phx-change="change"
          phx-target={@myself}
        >
          <.radio_group :if={@choice?} field={@form[:file]} aria-label={gettext("File")}>
            <:radio value="pdf">PDF{if @archive?, do: " (ZIP)"}</:radio>
            <:radio :if={@ksef_documents != []} value="ksef">{gettext("XML from KSeF")}</:radio>
            <:radio :if={Enum.any?(@ksef_documents, & &1.upo)} value="upo">UPO</:radio>
            <:radio :if={@e_invoice} value="xml">
              {gettext("E-invoice for an EU client (XML)")}
            </:radio>
          </.radio_group>
          <.radio_group
            :if={@ksef_document && length(@ksef_documents) > 1}
            field={@form[:ksef_document]}
            aria-label={gettext("Document")}
          >
            <:radio :for={document <- @ksef_documents} value={document.id}>{document.number}</:radio>
          </.radio_group>
          <p :if={@ksef_document && not @without_upo?} class="text-sm text-grey-900">
            <%= if @upo? do %>
              {gettext("The official confirmation (XML) that KSeF accepted the invoice.")}
            <% else %>
              {gettext(
                "The original document, exactly as it is in KSeF, for example for your accounting office."
              )}
            <% end %>
          </p>
          <.alert
            :if={@without_upo?}
            id={"#{@modal_id}-without-upo"}
            title={gettext("Firmowid cannot download the UPO of this invoice")}
          >
            {gettext(
              "The invoice was sent with another program. You can download its UPO in the KSeF Taxpayer Application."
            )}
          </.alert>
          <.switch
            :if={not @e_invoice? and is_nil(@ksef_document)}
            field={@form[:include_internal_note]}
            label={gettext("Include internal comment")}
          />
          <.alert
            :if={@problem}
            id={"#{@modal_id}-problem"}
            title={gettext("This invoice has no e-invoice file")}
          >
            {@problem}
          </.alert>
          <div
            :if={@e_invoice? and is_nil(@problem)}
            class="flex flex-col gap-2 text-sm text-grey-900"
          >
            <p>
              {gettext(
                "A file for your client's accounting program, in the European standard EN 16931. Send it together with the PDF."
              )}
              <%= if @e_invoice.ksef_code? do %>
                {gettext("The PDF has the KSeF code your client can check the invoice with.")}
              <% end %>
            </p>
            <p :if={@e_invoice.delivery_country}>
              {gettext(
                "The file states %{country}, from the buyer's address, as the country the goods were delivered to.",
                country: @e_invoice.delivery_country
              )}
            </p>
          </div>
          <.alert
            :if={@failed_status}
            id={"#{@modal_id}-failure"}
            tone="danger"
            title={gettext("Could not download the file.")}
          >
            {failure_text(@failed_status, @file)}
          </.alert>
        </.form>
        <.modal_footer>
          <FirmowidUI.Components.Button.button
            type="button"
            id={"download-btn-#{@id}"}
            variant="special"
            size="small"
            phx-hook="DownloadPdf"
            data-download-url={
              cond do
                @without_upo? -> nil
                @upo? -> @ksef_document.upo
                @ksef_document -> @ksef_document.path
                @e_invoice? -> @e_invoice.path
                true -> Navigation.pdf_download_path(@download_path, @include_internal_note)
              end
            }
            data-download-success-event="downloaded"
            data-download-target={@myself}
            data-modal-id={@modal_id}
            disabled={@problem != nil or @without_upo?}
          >
            <span data-download-idle>{gettext("Download")}</span>
            <span data-download-loading class="hidden items-center gap-2">
              <Lucideicons.loader_circle class="size-4 animate-spin" />
              {if @e_invoice? || @ksef_document,
                do: gettext("Preparing the file…"),
                else: gettext("Generating PDF…")}
            </span>
          </FirmowidUI.Components.Button.button>
        </.modal_footer>
      </.modal>
    </div>
    """
  end

  # The PDF's switch is not in the form while an XML is chosen, and keeps its value.
  @impl true
  def handle_event("change", %{"download" => params}, socket) do
    {:noreply,
     assign(socket,
       file: if(params["file"] in ["xml", "ksef", "upo"], do: params["file"], else: "pdf"),
       ksef_document_id: params["ksef_document"] || socket.assigns.ksef_document_id,
       failed_status: nil,
       include_internal_note:
         case params do
           %{"include_internal_note" => value} -> value == "true"
           _without_switch -> socket.assigns.include_internal_note
         end
     )}
  end

  def handle_event("downloaded", _params, socket), do: {:noreply, assign(socket, :failed_status, nil)}

  # Only the downloads from KSeF have statuses worded for the user. The hook sends none when the
  # request itself failed, for example without a network.
  def handle_event("pdf-download-error", params, socket) do
    status = if socket.assigns.file in ["ksef", "upo"], do: params["status"]
    {:noreply, assign(socket, :failed_status, status || :other)}
  end

  @doc """
  Returns those of an invoice and its corrections that have a KSeF number, in the given order.

  `upo` is the path the UPO is downloaded from, `:sent_elsewhere` when only the program that sent the
  invoice can ask for it, and `nil` on a cost, whose UPO belongs to the seller.
  """
  @spec ksef_documents([SalesInvoice.t() | CostInvoice.t()]) :: [
          %{
            id: Ash.UUID.t(),
            number: String.t(),
            path: String.t(),
            upo: String.t() | :sent_elsewhere | nil
          }
        ]
  def ksef_documents(invoices) do
    for %{ksef_number: ksef_number} = invoice when is_binary(ksef_number) <- invoices do
      %{
        id: invoice.id,
        number: number(invoice),
        path: Navigation.ksef_xml_path(invoice),
        upo: upo(invoice)
      }
    end
  end

  defp upo(%CostInvoice{}), do: nil
  defp upo(%SalesInvoice{ksef_session_reference_number: nil}), do: :sent_elsewhere
  defp upo(%SalesInvoice{} = invoice), do: Navigation.sales_invoice_upo_path(invoice)

  defp number(%SalesInvoice{invoice_number: number}), do: number
  defp number(%CostInvoice{invoice_identifier: number}), do: number

  defp title(%{archive?: true, choice?: false}), do: gettext("Download invoices") <> " (ZIP)"
  defp title(%{archive?: true}), do: gettext("Download invoices")
  defp title(%{choice?: false}), do: gettext("Download PDF")
  defp title(_assigns), do: gettext("Download invoice")

  # The statuses `Controllers.KsefXml` answers with.
  defp failure_text(409, _file),
    do: gettext("Your company has no working connection to KSeF. An administrator can connect it in the settings.")

  defp failure_text(403, "upo"),
    do: gettext("Your company's connection to KSeF has no permission to issue invoices, which the UPO requires.")

  defp failure_text(403, _file), do: gettext("Your company's connection to KSeF has no permission to view invoices.")

  defp failure_text(429, _file), do: gettext("The hourly limit of downloads from KSeF is used up. Try again in an hour.")

  defp failure_text(503, _file), do: gettext("KSeF is not available right now. Try again in a few minutes.")

  defp failure_text(502, _file), do: gettext("KSeF did not give us this document. Try again later.")

  defp failure_text(_status, _file), do: gettext("Try again in a moment.")

  defp problem(:ok), do: nil
  defp problem({:error, reason}), do: problem_text(reason)

  defp problem_text(:draft), do: gettext("Issue the invoice first.")

  defp problem_text(:kind),
    do: gettext("Only an ordinary invoice has one, not a correction, an advance or a settlement invoice.")

  defp problem_text(:corrected),
    do: gettext("The invoice has a correction, and the file would show the amounts from before it.")

  defp problem_text(:buyer_country), do: gettext("Files for buyers in Greece are not available yet.")

  defp problem_text(:buyer_vat_number), do: gettext("The buyer's EU VAT number is missing or has a wrong format.")

  defp problem_text(:third_parties), do: gettext("The invoice has a third party.")

  defp problem_text(:paid), do: gettext("The invoice is marked as already paid or settles other amounts.")

  defp problem_text(:vat_rate),
    do: gettext("The file is only for invoices without Polish VAT: services with reverse charge or goods at 0% (WDT).")

  defp problem_text(:reverse_charge), do: gettext("The invoice is not marked as reverse charge.")
  defp problem_text(:discount), do: gettext("An item has a discount or a negative price.")

  defp problem_text({:unit, unit}),
    do: gettext("The unit “%{unit}” is not supported. The file takes hours and pieces.", unit: unit)

  defp problem_text(:incomplete),
    do: gettext("The invoice lacks a due date or a sale date, or the name or address of the seller or the buyer.")
end
