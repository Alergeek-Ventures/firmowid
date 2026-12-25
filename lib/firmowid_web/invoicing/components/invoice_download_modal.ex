defmodule FirmowidWeb.Invoicing.Components.InvoiceDownloadModal do
  @moduledoc """
  The download button of an invoice page and the question it asks: whether the PDF includes the
  internal comment and, on an invoice for a company in another EU country, whether to download the
  PDF or the file for the client's accounting program (`Services.InvoiceUbl`).
  """
  use FirmowidWeb, :live_component

  import FirmowidWeb.DesignSystem.Components.Alert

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

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       include_internal_note: true,
       archive?: false,
       trigger_label: nil,
       e_invoice: nil,
       file: "pdf"
     )}
  end

  @impl true
  def render(assigns) do
    e_invoice? = assigns.e_invoice != nil and assigns.file == "xml"

    form =
      to_form(
        %{"file" => assigns.file, "include_internal_note" => assigns.include_internal_note},
        as: :download
      )

    assigns =
      assign(assigns,
        modal_id: "invoice-download-modal-#{assigns.id}",
        form: form,
        e_invoice?: e_invoice?,
        problem: if(e_invoice?, do: problem(assigns.e_invoice.check))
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
          <FirmowidWeb.DesignSystem.Components.FigmaIcon.figma_icon name="download" />
          <span>{@trigger_label}</span>
        <% else %>
          <Lucideicons.download />
          <span class="max-xl:sr-only">{@button_label}{if @archive?, do: " (ZIP)"}</span>
        <% end %>
      </FirmowidUI.Components.Button.button>

      <.modal id={@modal_id} size="large" on_cancel={hide_modal(@modal_id)}>
        <:header>
          <.modal_heading id={@modal_id} title={title(assigns)}>
            <%= if @e_invoice do %>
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
          <.radio_group :if={@e_invoice} field={@form[:file]} aria-label={gettext("File")}>
            <:radio value="pdf">PDF</:radio>
            <:radio value="xml">{gettext("E-invoice (XML)")}</:radio>
          </.radio_group>
          <.switch
            :if={not @e_invoice?}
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
        </.form>
        <.modal_footer>
          <FirmowidUI.Components.Button.button
            type="button"
            id={"download-btn-#{@id}"}
            variant="special"
            size="small"
            phx-hook="DownloadPdf"
            data-download-url={
              if(@e_invoice?,
                do: @e_invoice.path,
                else: Navigation.pdf_download_path(@download_path, @include_internal_note)
              )
            }
            data-modal-id={@modal_id}
            disabled={@problem != nil}
          >
            <span data-download-idle>{gettext("Download")}</span>
            <span data-download-loading class="hidden items-center gap-2">
              <Lucideicons.loader_circle class="size-4 animate-spin" />
              {if @e_invoice?, do: gettext("Preparing the file…"), else: gettext("Generating PDF…")}
            </span>
          </FirmowidUI.Components.Button.button>
        </.modal_footer>
      </.modal>
    </div>
    """
  end

  # The PDF's switch is not in the form while the XML is chosen, and keeps its value.
  @impl true
  def handle_event("change", %{"download" => params}, socket) do
    {:noreply,
     assign(socket,
       file: if(params["file"] == "xml", do: "xml", else: "pdf"),
       include_internal_note:
         case params do
           %{"include_internal_note" => value} -> value == "true"
           _without_switch -> socket.assigns.include_internal_note
         end
     )}
  end

  defp title(%{archive?: true}), do: gettext("Download invoices") <> " (ZIP)"
  defp title(%{e_invoice: nil}), do: gettext("Download PDF")
  defp title(_assigns), do: gettext("Download invoice")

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
