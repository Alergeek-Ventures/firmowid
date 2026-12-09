defmodule FirmowidWeb.Invoicing.Components.InvoiceDownloadModal do
  @moduledoc false
  use FirmowidWeb, :live_component

  alias FirmowidWeb.Invoicing.Utilities.Navigation

  attr :download_path, :string, required: true
  attr :button_label, :string, required: true
  attr :archive?, :boolean, default: false
  attr :trigger_variant, :string, default: "tertiary"
  attr :trigger_size, :string, default: "small"

  attr :trigger_label, :string,
    default: nil,
    doc: "a short label always shown on the trigger instead of `button_label`"

  @impl true
  def mount(socket) do
    {:ok, assign(socket, include_internal_note: true, archive?: false, trigger_label: nil)}
  end

  @impl true
  def render(assigns) do
    modal_id = "invoice-download-modal-#{assigns.id}"

    switch_form =
      to_form(%{"include_internal_note" => assigns.include_internal_note}, as: :download)

    assigns = assign(assigns, modal_id: modal_id, switch_form: switch_form)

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

      <.modal id={@modal_id} on_cancel={hide_modal(@modal_id)}>
        <:header>
          <h3 class="text-lg font-semibold">
            {if @archive?, do: gettext("Download invoices"), else: gettext("Download PDF")}{if @archive?,
              do: " (ZIP)"}
          </h3>
          <p class="mt-2 text-sm text-grey-700">
            {gettext("Choose whether to include the page with the internal comment.")}
          </p>
        </:header>
        <div class="flex flex-col gap-6 p-1">
          <.form
            for={@switch_form}
            id={"#{@modal_id}-note-filter-form"}
            phx-change="toggle-note-filter"
            phx-target={@myself}
          >
            <.switch
              field={@switch_form[:include_internal_note]}
              label={gettext("Include internal comment")}
            />
          </.form>

          <div class="flex justify-end gap-3">
            <FirmowidUI.Components.Button.button
              type="button"
              id={"download-btn-#{@id}"}
              phx-hook="DownloadPdf"
              data-download-url={Navigation.pdf_download_path(@download_path, @include_internal_note)}
              data-modal-id={@modal_id}
            >
              <span data-download-idle>{gettext("Download")}</span>
              <span data-download-loading class="hidden items-center gap-2">
                <Lucideicons.loader_circle class="size-4 animate-spin" /> {gettext("Generating PDF…")}
              </span>
            </FirmowidUI.Components.Button.button>
          </div>
        </div>
      </.modal>
    </div>
    """
  end

  @impl true
  def handle_event("toggle-note-filter", %{"download" => %{"include_internal_note" => value}}, socket) do
    {:noreply, assign(socket, include_internal_note: value == "true")}
  end
end
