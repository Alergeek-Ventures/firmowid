defmodule FirmowidWeb.Invoicing.Components.InvoiceDetails do
  @moduledoc """
  Stateless function components for invoice detail views.

  Contains the invoice preview, the internal note form and metadata rows shared by
  the invoice and transaction pages, as well as sales-specific components like
  `sales_invoice_metadata/1`. The single invoice page itself is built from
  `FirmowidWeb.Invoicing.Components.InvoicePage`.
  """

  use FirmowidWeb, :html

  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Invoicing.SalesInvoice

  @typedoc "What the panel shows of the invoice's documents: none, all of them or the one with the id."
  @type shown_documents :: nil | :all | Ash.UUID.t()

  @doc """
  The panel's state after the documents changed: a document that is not among them, such as a
  correction rejected by KSeF, gives way to the details.
  """
  @spec keep_shown_documents(shown_documents(), [struct()]) :: shown_documents()
  def keep_shown_documents(:all, _documents), do: :all
  def keep_shown_documents(id, documents), do: if(Enum.any?(documents, &(&1.id == id)), do: id)

  @doc "The panel's state after its button: from the details to every document, and back."
  @spec toggle_documents(shown_documents()) :: shown_documents()
  def toggle_documents(nil), do: :all
  def toggle_documents(_shown), do: nil

  @doc "The documents the panel shows in the given state."
  @spec shown_documents([struct()], shown_documents()) :: [struct()]
  def shown_documents(documents, :all), do: documents
  def shown_documents(documents, id), do: Enum.filter(documents, &(&1.id == id))

  slot :subpreview do
    attr :invoice_number_label, :string, required: true
  end

  def invoice_preview(assigns) do
    ~H"""
    <div
      role="group"
      aria-label={gettext("Invoice preview")}
      class="flex w-full flex-col gap-4"
    >
      <%= case @subpreview do %>
        <% [main] -> %>
          <.invoice_preview_border>
            {render_slot(main)}
          </.invoice_preview_border>
        <% [main | subpreviews] -> %>
          <div class="flex w-full flex-col-reverse gap-4 xl:flex-row">
            <div class="flex w-full min-w-0 shrink-2 flex-col gap-4">
              <.invoice_subpreview
                :for={subpreview <- subpreviews}
                label={subpreview.invoice_number_label}
              >
                {render_slot(subpreview)}
              </.invoice_subpreview>
            </div>

            <.invoice_subpreview label={main.invoice_number_label}>
              {render_slot(main)}
            </.invoice_subpreview>
          </div>
      <% end %>
    </div>
    """
  end

  slot :inner_block, required: false

  defp invoice_preview_border(assigns) do
    ~H"""
    <div class="transition-duration-300 w-full overflow-hidden rounded border-2 border-grey-200 transition-opacity hover:opacity-50">
      {render_slot(@inner_block)}
    </div>
    """
  end

  attr :label, :string, required: true
  slot :inner_block, required: false

  defp invoice_subpreview(assigns) do
    ~H"""
    <div class="flex w-full min-w-0 flex-col gap-2">
      <p class="ml-1 text-sm/tight font-medium text-grey-700">
        {@label}
      </p>
      <.invoice_preview_border>
        {render_slot(@inner_block)}
      </.invoice_preview_border>
    </div>
    """
  end

  attr :is_cost_invoice, :boolean
  attr :amount, :any, required: true

  attr :lang, :atom,
    default: nil,
    doc: "document language of the public share page; nil follows the interface locale"

  attr :paid, :boolean, default: false, doc: "paid when issued, so nothing is due"
  attr :refund, :boolean, default: false, doc: "a sales correction that owes the buyer its amount"

  def invoice_amount(assigns) do
    assigns = assign(assigns, :is_refund, assigns.refund or refund?(assigns))

    ~H"""
    <div class="flex flex-col items-end justify-between gap-2 pl-1">
      <label class="text-sm/snug text-grey-700" for="total-amount">
        {invoice_amount_label(@lang, @is_refund, @paid)}
      </label>
      <p
        id="total-amount"
        class={[
          "rounded bg-[#DEDEDE4C] px-4 py-2 text-lg/tight",
          @is_cost_invoice && "text-rust-700",
          !@is_cost_invoice && "text-teal-700"
        ]}
      >
        {@amount}
      </p>
    </div>
    """
  end

  defp invoice_amount_label(:en, _is_refund, true), do: "Paid"
  defp invoice_amount_label(:pl, _is_refund, true), do: "Zapłacono"

  defp invoice_amount_label(nil, _is_refund, true), do: pgettext("invoice amount", "Paid")

  defp invoice_amount_label(lang, is_refund, false) do
    case {lang, is_refund} do
      {:en, true} -> "Total to refund"
      {:en, false} -> "Total to pay"
      {:pl, true} -> "Razem do zwrotu"
      {:pl, false} -> "Razem do zapłaty"
      {nil, true} -> gettext("Total to refund")
      {nil, false} -> gettext("Total to pay")
    end
  end

  defp refund?(%{is_cost_invoice: true, amount: amount}) do
    Decimal.gt?(Money.to_decimal(amount), 0)
  end

  defp refund?(_assigns), do: false

  attr :internal_note, :string, default: nil
  attr :can_write, :boolean, default: false
  attr :target, :any, default: nil

  attr :accent, :string,
    values: [nil, "rust", "teal"],
    default: nil,
    doc: """
    set inside a titled invoice panel: the panel title names the field, and the field
    takes the design-system Text area look; focus is a grey-700 border
    """

  attr :outlined, :boolean,
    default: false,
    doc: "keeps a `teal-700` border at rest (the description of an income on the transaction page)"

  @doc "Renders an autosaving company-only comment, read-only without write permission."
  @spec internal_note_form(map()) :: Phoenix.LiveView.Rendered.t()
  def internal_note_form(assigns) do
    ~H"""
    <.form
      id="internal-note-form"
      for={%{}}
      phx-target={@target}
      phx-change="save_internal_note"
      class={[if(@accent, do: "-mt-1 flex flex-col", else: "flex flex-col gap-2 py-2")]}
    >
      <label
        for="internal-note-input"
        class={[if(@accent, do: "sr-only", else: "text-sm/snug text-grey-700")]}
      >
        {gettext("Comment")}
      </label>
      <textarea
        id="internal-note-input"
        name="internal_note"
        rows={if(@accent, do: "2", else: "3")}
        maxlength="10000"
        readonly={not @can_write}
        phx-debounce="300"
        class={note_input_styles(@accent, @outlined)}
      >{@internal_note || ""}</textarea>
    </.form>
    """
  end

  defp note_input_styles(nil, _outlined),
    do:
      "w-full resize-y rounded-lg border border-grey-200 px-3 py-2 text-sm text-grey-700 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-teal-500"

  # The page's panel field: the border goes grey-700 on focus (DESIGN.md, Focus), no ring.
  defp note_input_styles(_accent, outlined) do
    [
      "field-sizing-content min-h-16 w-full resize-y rounded-sm border bg-white px-3 py-2 text-base/[1.35] text-black outline-none focus:ring-0 read-only:bg-grey-50 read-only:text-grey-700",
      if(outlined,
        do: "border-teal-700 hover:not-focus:border-teal-800",
        else: "border-grey-200 hover:not-focus:border-grey-400"
      ),
      "focus:border-grey-700"
    ]
  end

  attr :internal_notes, :list, required: true

  def invoice_notes(assigns) do
    ~H"""
    <div class="flex flex-col gap-2 py-2 pl-1">
      <label class="pb-1 text-sm/snug text-nowrap text-grey-700">
        Komentarze
      </label>
      <ol class="list-inside list-disc">
        <%= for note <- @internal_notes do %>
          <li
            id={"internal_note-#{note}"}
            class="leading-snug"
          >
            {note}
          </li>
        <% end %>
      </ol>
    </div>
    """
  end

  slot :inner_block, required: false

  def invoice_metadata(assigns) do
    ~H"""
    <div class="grid grid-cols-[min-content_1fr] items-center gap-x-2 gap-y-1 py-6">
      {render_slot(@inner_block)}
    </div>
    """
  end

  attr :invoice, SalesInvoice, required: true
  attr :lang, :atom, default: :pl

  def sales_invoice_metadata(assigns) do
    paid? = SalesInvoice.states_payment?(assigns.invoice)
    # An advance invoice's sale date is its payment date; other paid documents show both.
    advance? = assigns.invoice.ksef_invoice_kind == :advance
    # A correction standing on its own with a negative amount asks the buyer for no payment.
    refund? =
      SalesInvoice.standalone_correction?(assigns.invoice) and
        Money.negative?(assigns.invoice.amount_due)

    labels =
      if assigns.lang == :en do
        %{
          invoice_number: "Invoice number",
          ksef_id: "KSeF ID",
          buyer: "Buyer",
          issue_date: "Issue date",
          sale_date: if(advance?, do: "Payment date", else: "Sale date"),
          due_date: "Payment deadline",
          payment_date: "Payment date"
        }
      else
        %{
          invoice_number: "Numer faktury",
          ksef_id: "Identyfikator KSeF",
          buyer: "Kupujący",
          issue_date: "Data wystawienia",
          sale_date: if(advance?, do: "Data zapłaty", else: "Data sprzedaży"),
          due_date: "Termin płatności",
          payment_date: "Data zapłaty"
        }
      end

    assigns = assign(assigns, labels: labels, paid?: paid?, advance?: advance?, refund?: refund?)

    ~H"""
    <div class="flex flex-col gap-4">
      <div class="grid grid-cols-[145px_1fr] gap-2">
        <.invoice_metadata_piece
          label={@labels.invoice_number}
          value={@invoice.invoice_number}
          piece_id="inv-id"
        />
        <.invoice_metadata_piece
          :if={@invoice.ksef_number != nil}
          label={@labels.ksef_id}
          value={@invoice.ksef_number}
          piece_id="ksef-id"
        />
        <.invoice_metadata_piece
          label={@labels.buyer}
          value={@invoice.buyer_display_name_label}
          piece_id="buyer"
          multiline
        />
        <.invoice_metadata_piece
          label={@labels.issue_date}
          value={@invoice.issue_date}
          piece_id="issue-date"
        />
        <.invoice_metadata_piece
          label={@labels.sale_date}
          value={@invoice.sale_date}
          piece_id="sale-date"
        />
        <.invoice_metadata_piece
          :if={not @paid? and not @refund?}
          label={@labels.due_date}
          value={@invoice.due_date}
          piece_id="due-date"
        />
        <.invoice_metadata_piece
          :if={@paid? and not @advance?}
          label={@labels.payment_date}
          value={@invoice.payment_date}
          piece_id="payment-date"
        />
      </div>

      <.invoice_amount
        is_cost_invoice={false}
        lang={@lang}
        paid={@paid?}
        refund={@refund?}
        amount={@invoice.amount_due}
      />
    </div>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true
  attr :piece_id, :string, default: nil
  attr :multiline, :boolean, default: false

  def invoice_metadata_piece(assigns) do
    ~H"""
    <div class="col-span-2 grid grid-cols-subgrid rounded px-1 py-0.5 odd:bg-grey-200/30">
      <label
        for={@piece_id}
        class={[
          "text-sm/snug text-nowrap text-grey-700",
          !@multiline && "self-center"
        ]}
      >
        {@label}
      </label>
      <p
        id={@piece_id}
        class={["leading-snug max-md:wrap-anywhere", @multiline && "mb-8"]}
      >
        {@value}
      </p>
    </div>
    """
  end

  attr :id, :string, default: "invoice-preview-scaler"
  attr :class, :any, default: nil
  slot :inner_block, required: true

  def scalable_invoice_preview(assigns) do
    ~H"""
    <div
      id={@id}
      class={["w-full origin-top-left", @class]}
      phx-hook=".AutoHeightScaler"
    >
      <div class="origin-top-left" data-scaler-inner>
        {render_slot(@inner_block)}
      </div>
    </div>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".AutoHeightScaler">
      export default {
        mounted() {
          this.inner = this.el.querySelector("[data-scaler-inner]");

          this.recompute = () => {
            const containerWidth = this.el.getBoundingClientRect().width;
            const contentWidth = this.inner.scrollWidth;

            const scale = containerWidth / contentWidth;

            this.inner.style.transform = `scale(${scale})`;
            this.el.style.height = `${this.inner.scrollHeight * scale}px`;
          };

          this.containerObserver = new ResizeObserver(this.recompute);
          this.contentObserver = new ResizeObserver(this.recompute);
          this.containerObserver.observe(this.el);
          this.contentObserver.observe(this.inner);

          this.recompute();
        },
        destroyed() {
          this.containerObserver?.disconnect();
          this.contentObserver?.disconnect();
        }
      };
    </script>
    """
  end
end
