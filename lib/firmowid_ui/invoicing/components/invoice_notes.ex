defmodule FirmowidUI.Invoicing.Components.InvoiceNotes do
  @moduledoc "Invoice note and internal comment fields shared by browser and MCP reviews."
  use FirmowidUI, :html

  attr :invoice_note, :string, default: nil
  attr :internal_note, :string, default: nil

  attr :pro_forma?, :boolean,
    default: false,
    doc: "Whether the notes are of a pro forma, which never goes to KSeF."

  attr :ksef?, :boolean,
    default: true,
    doc: "Whether the invoice goes to KSeF, which shows the note too."

  attr :class, :any,
    default: nil,
    doc: "Layout and text size of the fields, such as a compact two-column grid."

  @doc "Renders both fields in one form that sends `update_notes` on change."
  @spec invoice_notes(map()) :: Phoenix.LiveView.Rendered.t()
  def invoice_notes(assigns) do
    ~H"""
    <form id="invoice-notes-form" phx-change="update_notes" class={["grid gap-3", @class]}>
      <label class="grid gap-2 text-sm text-grey-600">
        {if @pro_forma?, do: gettext("Note on the pro forma"), else: gettext("Note on the invoice")}
        <textarea
          id="invoice-note"
          name="invoice_note"
          rows="3"
          placeholder={
            cond do
              @pro_forma? -> gettext("Visible on the pro forma")
              @ksef? -> gettext("Visible on the invoice and in KSeF (invoice footer)")
              true -> gettext("Visible on the invoice (invoice footer)")
            end
          }
          class="resize-none rounded-lg border border-grey-200 px-3 py-2 text-sm text-grey-700 inline-full placeholder:text-grey-400 focus:border-transparent focus:ring-2 focus:ring-teal-500"
        >{@invoice_note || ""}</textarea>
      </label>
      <label class="grid gap-2 text-sm text-grey-600">
        {gettext("Comment")}
        <textarea
          id="internal-note"
          name="internal_note"
          rows="3"
          placeholder={
            if @pro_forma?,
              do: gettext("Internal note, not shown on the pro forma (only in Firmowid)"),
              else: gettext("Internal note, not shown on the invoice (only in Firmowid)")
          }
          class="resize-none rounded-lg border border-grey-200 px-3 py-2 text-sm text-grey-700 inline-full placeholder:text-grey-400 focus:border-transparent focus:ring-2 focus:ring-teal-500"
        >{@internal_note || ""}</textarea>
      </label>
    </form>
    """
  end
end
