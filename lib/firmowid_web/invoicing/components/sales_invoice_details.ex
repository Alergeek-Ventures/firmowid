defmodule FirmowidWeb.Invoicing.Components.SalesInvoiceDetails do
  @moduledoc false
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.FigmaIcon
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.Menu
  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [attach_access_hook: 2]

  alias Firmowid.Analysis
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.EuVatReview
  alias Firmowid.Invoicing.MarginScheme
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CorrectionReason
  alias Firmowid.Invoicing.Services.InvoiceUbl
  alias Firmowid.Ksef
  alias Firmowid.Ksef.SubmissionInfo
  alias Firmowid.LocalDate
  alias FirmowidUI.Components.Inputs
  alias FirmowidUI.Components.Link
  alias FirmowidWeb.Assistant.Utilities.Navigation, as: AssistantNavigation
  alias FirmowidWeb.Invoicing.Components.InvoiceDetails
  alias FirmowidWeb.Invoicing.Components.InvoiceDownloadModal
  alias FirmowidWeb.Invoicing.Components.InvoicePage
  alias FirmowidWeb.Invoicing.Components.InvoiceTimeline
  alias FirmowidWeb.Invoicing.Components.Recurrence
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  @impl true
  def mount(socket) do
    {:ok, socket |> attach_access_hook(:scope) |> assign(show_timeline: false)}
  end

  @impl true
  def update(assigns, socket) do
    alias Firmowid.Invoicing.Services.SalesInvoiceChain
    # Fetch submission info when invoice is assigned
    submission_info =
      if assigns[:invoice] do
        SubmissionInfo.for_invoice(assigns.invoice)
      else
        %SubmissionInfo{status: :not_submitted}
      end

    # Annotate the loaded corrections directly: loading them again through a calculation
    # re-fetches them and loses the attribute selection.
    invoice =
      assigns.invoice
      |> Ash.load!(
        [
          :net_value,
          :vat_value,
          :gross_value,
          :amount,
          :effective_sale_date,
          :effective_due_date,
          :internal_note,
          :is_draft,
          :is_paid_on_issue,
          :is_paid_advance_correction,
          :is_settled_by_advances,
          :payment_date,
          :reconciliation_status,
          :is_correctable,
          :is_cancellable,
          :is_cancelled,
          :is_corrected,
          :effective_amount,
          :effective_amount_due,
          :pro_forma,
          given_correction_shares: [:sales_invoice],
          sales_invoice_items: [:net_value, :vat_value, :gross_value],
          collective_correction_shares: [correction: [:invoice_number, :issue_date]],
          corrections: [
            :net_value,
            :vat_value,
            :gross_value,
            :amount,
            :internal_note,
            :email_deliveries,
            sales_invoice_items: [:net_value, :vat_value, :gross_value]
          ]
        ],
        scope: assigns.scope
      )
      |> then(fn inv -> %{inv | corrections: SalesInvoiceChain.annotate(inv)} end)

    latest_invoice_snapshot =
      assigns.invoice
      |> Ash.load!([:amount, :effective_snapshot], scope: assigns.scope)
      |> Map.get(:effective_snapshot)
      |> Ash.load!(
        [
          :net_value,
          :vat_value,
          :gross_value,
          :amount,
          :amount_due,
          :sale_date,
          :due_date,
          :invoice_type,
          :buyer_display_name_label,
          :buyer_type,
          :buyer_id,
          :buyer_pesel,
          :buyer_country,
          :counterparty_id,
          sales_invoice_items: [:net_value, :vat_value, :gross_value]
        ],
        scope: assigns.scope
      )

    cancelled? = invoice.is_cancelled

    description =
      latest_invoice_snapshot.sales_invoice_items
      |> List.first(%{})
      |> Map.get(:name, "")

    # A correction is edited from the chain's last document. It waits, as PrepareCorrection
    # does, for KSeF to number every correction before it, then for the invoice itself.
    last_document = List.last(invoice.corrections, invoice)
    blocking_document = SalesInvoiceChain.correction_awaiting_ksef(invoice) || invoice

    blocking_submission =
      if blocking_document == invoice,
        do: submission_info,
        else: SubmissionInfo.for_invoice(blocking_document)

    correction_unavailable? =
      SubmissionInfo.edit_unavailable?(blocking_document, blocking_submission)

    internal_notes =
      invoice.corrections
      |> Enum.map(& &1.internal_note)
      |> Enum.reject(&is_nil/1)

    documents = Enum.reverse([invoice | invoice.corrections])

    socket =
      socket
      |> assign(assigns)
      |> assign_new(:shown_documents, fn -> assigns[:open_document] end)
      |> update(:shown_documents, &InvoiceDetails.keep_shown_documents(&1, documents))
      |> assign_new(:cancel_view, fn -> cancel_view(assigns[:open_cancel_action]) end)
      |> assign(
        invoice: invoice,
        submission_info: submission_info,
        party_display_name: latest_invoice_snapshot.buyer_display_name_label,
        description: description,
        latest_invoice_snapshot: latest_invoice_snapshot,
        last_document: last_document,
        blocking_document: blocking_document,
        blocking_submission: blocking_submission,
        correction_unavailable?: correction_unavailable?,
        buyer_vat_number_rejected?: not cancelled? and EuVatReview.number_rejected?(latest_invoice_snapshot),
        # Only issued invoices that are not cancelled need action on their buyer number;
        # a draft (no number yet) with a broken number is stopped when it is issued.
        buyer_vat_problem:
          if(invoice.invoice_number && not cancelled?,
            do: buyer_vat_problem(latest_invoice_snapshot, assigns.scope)
          ),
        invoices_for_preview: documents,
        internal_notes: internal_notes,
        e_invoice: e_invoice(invoice, assigns.scope),
        cancelled?: cancelled?,
        show_timeline_button: show_timeline_button?(submission_info)
      )
      |> assign(permissions(invoice, correction_unavailable?, assigns))
      |> assign_payment_state()
      |> assign_category()

    {:ok, socket}
  end

  # The sales invoicing role edits drafts but issues no corrections, and deletes only an
  # unnumbered draft, which the destroy policy decides for the invoice itself.
  defp permissions(invoice, correction_unavailable?, %{current_user: user, scope: scope}) do
    can_write_invoicing? = Ash.can?({SalesInvoice, :revise}, user)
    can_correct? = Ash.can?({SalesInvoice, :correct}, user)

    %{
      can_write_invoicing?: can_write_invoicing?,
      # A draft is edited; an issued invoice only through a correction.
      can_edit?: can_write_invoicing? and (invoice.is_draft or (invoice.is_correctable and can_correct?)),
      # Cancelling issues a correction, which waits like any other until KSeF numbers the last one.
      can_cancel?:
        invoice.is_cancellable and not correction_unavailable? and
          Ash.can?({SalesInvoice, :cancel}, user),
      can_delete?: invoice.is_deletable and Ash.can?({invoice, :destroy}, scope)
    }
  end

  # The download window offers the e-invoice file only on an invoice for a company in another EU
  # country, with the reason when this one has none.
  defp e_invoice(invoice, scope) do
    if InvoiceUbl.eu_company?(invoice) do
      %{
        path: Navigation.sales_invoice_e_invoice_path(invoice),
        check: InvoiceUbl.check(invoice, scope: scope, lazy?: true),
        ksef_code?: InvoiceUbl.ksef_code?(invoice),
        delivery_country:
          if(InvoiceUbl.goods?(invoice),
            do: invoice |> InvoiceUbl.delivery_country() |> CountryCodes.country_name()
          )
      }
    end
  end

  # The analysis category shows in the summary only to a member who sees payment matching.
  defp assign_category(socket) do
    %{invoice: invoice, scope: scope} = socket.assigns

    # A collective correction counts through the invoices it corrects, so it has no category.
    category =
      if socket.assigns.matching_visible? and not SalesInvoice.collective_correction?(invoice),
        do: Analysis.invoice_category(invoice, scope)

    assign(socket, category: category)
  end

  attr :invoice, SalesInvoice, required: true
  attr :preview_url, :string, required: true
  attr :preview_type, :atom, required: true
  attr :potential_transactions, :list, default: []

  attr :matching_visible?, :boolean,
    required: true,
    doc: "whether the member sees the invoice's payment matching, which the invoice's own fields do not tell"

  attr :bank_connected?, :boolean,
    required: true,
    doc: "without a bank the invoice is marked as paid instead of skipped"

  attr :show_vat_for_sales_invoice, :boolean, default: true
  attr :firmowid_branding, :boolean, required: true
  attr :current_user, :map, required: true
  attr :return_to, :string, default: nil

  attr :open_cancel_action, :atom,
    default: nil,
    values: [nil, :cancel_and_reissue],
    doc: "the cancelling question the invoice page opens with, set by the edit page's own action"

  attr :scope, :map, required: true

  @impl true
  def render(assigns) do
    ~H"""
    <div id="invoice-show" class="flex flex-col">
      <InvoicePage.band
        accent="teal"
        number={@invoice.invoice_number}
        title={@party_display_name}
        return_to={@return_to}
        summary_key={to_string(@payment_state)}
      >
        <:actions>
          <InvoicePage.ksef_history_button
            :if={@show_timeline_button}
            failed={SubmissionInfo.failed?(@submission_info)}
            phx-click="show_timeline"
            phx-target={@myself}
          />
          <.live_component
            module={InvoiceDownloadModal}
            id={"sales-download-#{@invoice.id}"}
            download_path={Navigation.sales_invoice_pdf_path(@invoice)}
            e_invoice={@e_invoice}
            trigger_variant="ghost"
            trigger_size="big"
            trigger_label={gettext("Download")}
            button_label={gettext("Download")}
          />
          <%!-- Figma "Menu / Faktura sprzedażowa": KSeF and the short items first, then the correction, then the cancelling items. --%>
          <.menu
            id="invoice-actions"
            label={gettext("More actions")}
            panel_class="w-70"
            trigger_class="size-9 text-grey-900 [&>svg]:size-5"
          >
            <%= if @invoice.ksef_number && @invoice.ksef_invoice_checksum do %>
              <.menu_item href={Ksef.invoice_url!(@invoice)}>
                <span>{gettext("Show in")} <InvoicePage.ksef_wordmark /></span>
              </.menu_item>
            <% end %>
            <.menu_item
              :if={
                @can_write_invoicing? and @payment_state != :collective_correction and
                  is_nil(@latest_invoice_snapshot.margin_scheme)
              }
              navigate={
                Navigation.sales_invoice_creator_path(%{skopiuj: @latest_invoice_snapshot.id})
              }
            >
              {gettext("Issue a similar invoice")}
            </.menu_item>
            <%!-- Only a writer can create the link; anyone can copy an existing one. --%>
            <.menu_item
              :if={share_link_visible?(@invoice, @can_write_invoicing?)}
              id="share-link-menu-item"
              phx-click={
                JS.push_focus(to: "#invoice-actions-trigger") |> show_modal("share-link-modal")
              }
            >
              {gettext("Client link…")}
            </.menu_item>
            <.menu_separator :if={
              menu_has_short_items?(@invoice, @can_write_invoicing?) and
                (@can_edit? or @can_cancel? or @can_delete?)
            } />
            <%= if @can_edit? do %>
              <%= if @correction_unavailable? do %>
                <.menu_item
                  id="edit-invoice-button"
                  disabled
                  title={
                    SubmissionInfo.edit_unavailable_reason(@blocking_document, @blocking_submission)
                  }
                  class="disabled:cursor-not-allowed disabled:text-grey-400"
                >
                  {edit_label(@invoice)}
                </.menu_item>
              <% else %>
                <.menu_item
                  id="edit-invoice-link"
                  navigate={Navigation.sales_invoice_edit_path(@last_document, @return_to)}
                >
                  {edit_label(@invoice)}
                </.menu_item>
              <% end %>
            <% end %>
            <%!-- The modal also offers cancelling and issuing a new invoice with a copy. --%>
            <.menu_item
              :if={@can_cancel?}
              id="cancel-invoice-button"
              tone="danger"
              phx-click={
                JS.push_focus(to: "#invoice-actions-trigger")
                |> JS.push("open_cancel_modal", value: %{mode: "cancel"}, target: @myself)
              }
            >
              {gettext("Cancel invoice…")}
            </.menu_item>
            <.menu_item
              :if={@can_delete?}
              tone="danger"
              description={gettext("The invoice disappears for good, this cannot be undone.")}
              phx-click={
                JS.push_focus(to: "#invoice-actions-trigger") |> show_modal("delete-invoice-modal")
              }
            >
              {gettext("Delete")}
            </.menu_item>
          </.menu>
        </:actions>
        <:summary>
          <InvoicePage.summary_item label={amount_label(@payment_state, @bank_connected?)} first>
            <InvoicePage.summary_amount
              accent="teal"
              amount={
                cond do
                  @paid_on_issue? -> @invoice.effective_amount
                  @payment_state == :partly_paid -> @invoice.outstanding_amount
                  true -> @invoice.effective_amount_due
                end
              }
            />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item :if={@paid_on_issue?} label={gettext("Payment date")}>
            <InvoicePage.summary_value id="payment-date" value={@invoice.payment_date} />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item :if={@has_payment_term?} label={gettext("Payment due date")}>
            <InvoicePage.summary_value
              id="due-date"
              value={@invoice.effective_due_date}
              note={
                if(@open?,
                  do: InvoicePage.days_note(@invoice.effective_due_date, LocalDate.today())
                )
              }
            />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item :if={@category} label={gettext("Category")}>
            <InvoicePage.category_value resolution={@category} />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item
            :if={@matching_visible? and @payment_state != :collective_correction}
            label={gettext("Project")}
          >
            <.live_component
              module={FirmowidWeb.Analysis.Components.EntryCategories}
              id="invoice-categories"
              entry={@invoice}
              scope={@scope}
            />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item label={gettext("Status")}>
            <div>
              <InvoicePage.status_badge tone={elem(@status, 0)}>
                <InvoicePage.paid_ring :if={@payment_state == :partly_paid} invoice={@invoice} />
                {elem(@status, 1)}
              </InvoicePage.status_badge>
            </div>
          </InvoicePage.summary_item>
        </:summary>
        <:notice>
          <InvoicePage.notice
            :if={SubmissionInfo.failed?(@submission_info)}
            id="invoice-ksef-failed-alert"
          >
            <%= if SubmissionInfo.awaiting_ksef?(@invoice) do %>
              {gettext(
                "KSeF did not accept the invoice. Send it again: the codes already handed to the buyer keep working."
              )}
            <% else %>
              {gettext(
                "KSeF did not accept the invoice. Check the buyer's details and VAT number, then send the invoice again."
              )}
            <% end %>
            <:action :if={@can_write_invoicing? and SubmissionInfo.awaiting_ksef?(@invoice)}>
              <.notice_action phx-click="resend_to_ksef" phx-target={@myself} icon="send">
                {gettext("Send again")}
              </.notice_action>
            </:action>
          </InvoicePage.notice>
          <InvoicePage.notice :if={@buyer_vat_problem} id="invoice-buyer-vat-alert">
            {buyer_vat_problem_text(@buyer_vat_problem, @latest_invoice_snapshot)}
          </InvoicePage.notice>
        </:notice>
      </InvoicePage.band>

      <.modal
        :if={@can_delete?}
        id="delete-invoice-modal"
        size="large"
        on_cancel={hide_modal("delete-invoice-modal")}
      >
        <:header>
          <.modal_heading
            id="delete-invoice-modal"
            title={
              if(@invoice.invoice_number,
                do: gettext("Delete invoice %{number}?", number: @invoice.invoice_number),
                else: gettext("Delete the invoice?")
              )
            }
          >
            {gettext("The invoice disappears for good, this cannot be undone.")}
          </.modal_heading>
        </:header>
        <.modal_footer>
          <.button
            type="button"
            variant="outline"
            size="small"
            phx-click={hide_modal("delete-invoice-modal")}
          >
            {gettext("Back")}
          </.button>
          <.button
            phx-click={JS.exec("data-cancel", to: "#delete-invoice-modal") |> JS.push("delete")}
            variant="destructive"
            size="small"
            phx-disable-with={gettext("Deleting...")}
          >
            {gettext("Delete")}
          </.button>
        </.modal_footer>
      </.modal>

      <.modal
        :if={@can_cancel?}
        id="cancel-invoice-modal"
        size="large"
        show={@cancel_view.open?}
        on_cancel={hide_modal("cancel-invoice-modal")}
      >
        <:header>
          <.modal_heading
            id="cancel-invoice-modal"
            title={gettext("Cancel invoice %{number}?", number: @invoice.invoice_number)}
          />
        </:header>
        <.form
          for={%{}}
          id="cancel-invoice-form"
          phx-submit={JS.exec("data-cancel", to: "#cancel-invoice-modal") |> JS.push("cancel")}
        >
          <fieldset class="space-y-3" aria-label={gettext("Cancel invoice")}>
            <label
              :for={
                {mode, label, description} <- [
                  {:cancel, gettext("Just cancel"),
                   gettext("We will issue a correction that zeroes all the items.")},
                  {:cancel_and_new, gettext("Cancel and issue a new one"),
                   gettext(
                     "Then we will open a copy of the invoice, to fix e.g. the buyer's tax number."
                   )}
                ]
              }
              class="flex cursor-pointer items-start gap-3"
            >
              <input
                type="radio"
                id={"cancel-mode-#{mode}"}
                name="mode"
                value={mode}
                checked={@cancel_view.mode == mode}
                phx-click="set_cancel_mode"
                phx-value-mode={mode}
                phx-target={@myself}
                class="mbs-0.5 size-4 shrink-0 border border-grey-700 text-grey-900 focus:ring-0 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-(--focus-ring)"
              />
              <span class="text-sm">
                <span class="block font-medium text-grey-900">{label}</span>
                <span class="block text-grey-700">{description}</span>
              </span>
            </label>
          </fieldset>
          <%!-- Left alone by patches, so choosing an option keeps a reason being typed. --%>
          <div id="cancel-invoice-reason-field" class="mt-4" phx-update="ignore">
            <.input
              id="cancel-invoice-correction-reason"
              name="correction_reason"
              type="textarea"
              input_class="min-h-20"
              label={gettext("Correction reason")}
              value={CorrectionReason.cancellation(@latest_invoice_snapshot.invoice_type)}
              maxlength="256"
            />
          </div>
          <div
            :if={@buyer_vat_number_rejected?}
            id="cancel-invoice-eu-vat-confirmation"
            class="mt-4 space-y-3 rounded-lg bg-rust-200 p-3 text-sm text-rust-700"
            phx-update="ignore"
          >
            <p>
              {gettext(
                "The buyer VAT number %{number} does not match the %{country} format. The cancellation repeats it to identify this invoice. Then issue a new invoice with the right number.",
                number: @latest_invoice_snapshot.buyer_id,
                country:
                  CountryCodes.country_name(
                    CountryCodes.normalize(@latest_invoice_snapshot.buyer_country)
                  )
              )}
            </p>
            <label class="flex items-start gap-2 font-medium">
              <input
                type="checkbox"
                name="confirm_corrected_buyer_vat_id"
                value="true"
                required
                class="mbs-0.5 size-4 rounded border-grey-300 text-teal-600 focus:ring-teal-500"
              />
              <span>{gettext("I confirm the cancellation repeats the number of this invoice.")}</span>
            </label>
          </div>
          <.modal_footer>
            <.button
              type="button"
              variant="outline"
              size="small"
              phx-click={hide_modal("cancel-invoice-modal")}
            >
              {gettext("Back")}
            </.button>
            <.button
              type="submit"
              variant="destructive"
              size="small"
              phx-disable-with={gettext("Cancelling...")}
            >
              {if(@cancel_view.mode == :cancel_and_new,
                do: gettext("Cancel and issue a new one"),
                else: gettext("Cancel invoice")
              )}
            </.button>
          </.modal_footer>
        </.form>
      </.modal>

      <.modal
        :if={share_link_visible?(@invoice, @can_write_invoicing?)}
        id="share-link-modal"
        size="large"
        on_cancel={hide_modal("share-link-modal")}
      >
        <:header>
          <.modal_heading id="share-link-modal" title={gettext("Client link")}>
            {gettext(
              "Anyone with this link can see the invoice and download the PDF without logging in. The same link goes into the email with the invoice."
            )}
          </.modal_heading>
        </:header>
        <div :if={@invoice.share_token} class="flex items-center gap-3">
          <input
            id="share-link-url"
            type="text"
            readonly
            value={share_url(@invoice)}
            aria-label={gettext("Client link")}
            class="h-7.5 min-w-0 flex-1 rounded-sm border border-grey-200 bg-grey-50 px-3 py-0 text-sm text-grey-900"
          />
          <.button
            id="share-invoice-button"
            type="button"
            variant="tertiary"
            size="small"
            phx-hook="CopyToClipboard"
            phx-click="create_share_link"
          >
            {gettext("Copy")}
          </.button>
        </div>
        <p :if={@can_write_invoicing? && @invoice.share_token} class="mt-3 text-sm text-grey-600">
          <span id="share-link-turn-off-question">
            {gettext("Did the link reach the wrong person?")}
          </span>
          <.button
            id="share-link-turn-off"
            aria-describedby="share-link-turn-off-question"
            type="button"
            variant="link"
            accent="teal"
            size="small"
            class="inline-block! h-auto! p-0! align-baseline"
            phx-click={
              hide_modal("share-link-modal")
              |> JS.push_focus(to: "#invoice-actions-trigger")
              |> show_modal("revoke-share-link-modal")
            }
          >
            {gettext("Turn it off")}
          </.button>
        </p>
        <.modal_footer :if={@can_write_invoicing? && !@invoice.share_token}>
          <.button
            type="button"
            variant="outline"
            size="small"
            phx-click={hide_modal("share-link-modal")}
          >
            {gettext("Close")}
          </.button>
          <.button
            id="share-invoice-button"
            type="button"
            variant="special"
            size="small"
            phx-hook="CopyToClipboard"
            phx-click="create_share_link"
          >
            {gettext("Create link")}
          </.button>
        </.modal_footer>
      </.modal>

      <.modal
        :if={@can_write_invoicing? && @invoice.share_token}
        id="revoke-share-link-modal"
        size="large"
        on_cancel={hide_modal("revoke-share-link-modal")}
      >
        <:header>
          <.modal_heading id="revoke-share-link-modal" title={gettext("Turn off the client link?")}>
            {gettext(
              "The current link will stop working, including in emails already sent to the buyer. A new link is created the next time you create a link, email the invoice or send a payment reminder."
            )}
            <%!-- Corrections have no link of their own: they open under this invoice's link. --%>
            <span :if={@invoice.corrections != []}>
              {gettext(
                "The current link also opens this invoice's corrections, so it will stop working for them too."
              )}
            </span>
          </.modal_heading>
        </:header>
        <.modal_footer>
          <.button
            type="button"
            variant="outline"
            size="small"
            phx-click={hide_modal("revoke-share-link-modal")}
          >
            {gettext("Back")}
          </.button>
          <.button
            id="revoke-share-link-confirm"
            type="button"
            variant="destructive"
            size="small"
            phx-click={
              JS.exec("data-cancel", to: "#revoke-share-link-modal")
              |> JS.push("revoke_share_link")
            }
          >
            {gettext("Turn off link")}
          </.button>
        </.modal_footer>
      </.modal>

      <InvoicePage.columns phone_flow={@payment_state == :partly_paid}>
        <:left>
          <section
            :if={@show_timeline}
            class="rounded-sm bg-white p-6"
            phx-mounted={InvoicePage.reveal()}
          >
            <InvoiceTimeline.invoice_timeline
              invoice={@invoice}
              invoice_type={:sales}
              submission_info={@submission_info}
            />
          </section>

          <InvoicePage.panel
            :if={!@show_timeline}
            id="invoice-details"
            data-motion-follow
            title={panel_title(@invoice, @shown_documents)}
            motion_key={if(@shown_documents, do: "document", else: "details")}
          >
            <:action>
              <.button
                type="button"
                variant="link"
                accent="teal"
                size="small"
                phx-click="toggle_document"
                phx-target={@myself}
              >
                <.figma_icon name="invoice_full" class="size-4" />
                {if @shown_documents, do: gettext("Show details"), else: gettext("Show invoice")}
              </.button>
            </:action>
            <%= if @shown_documents do %>
              <InvoiceDetails.invoice_preview>
                <:subpreview
                  :for={
                    invoice <- InvoiceDetails.shown_documents(@invoices_for_preview, @shown_documents)
                  }
                  invoice_number_label={invoice.invoice_number}
                >
                  <Phoenix.Component.link href={Navigation.sales_invoice_pdf_path(invoice)} download>
                    <InvoiceDetails.scalable_invoice_preview
                      id={"preview-#{invoice.id}"}
                      class="max-w-full min-w-0"
                    >
                      <FirmowidUI.Invoicing.Components.SalesInvoice.sales_invoice
                        sales_invoice={invoice}
                        logo_url={assigns[:logo_url]}
                        show_vat={@show_vat_for_sales_invoice}
                        reference_invoice={invoice.reference_invoice}
                        firmowid_branding={@firmowid_branding}
                      />
                    </InvoiceDetails.scalable_invoice_preview>
                  </Phoenix.Component.link>
                </:subpreview>
              </InvoiceDetails.invoice_preview>
            <% else %>
              <div class="flex flex-col">
                <InvoicePage.detail_row
                  :if={is_nil(@invoice.invoice_number)}
                  label={gettext("Invoice status")}
                  value={gettext("Draft")}
                  piece_id="invoice-status"
                />
                <InvoicePage.detail_row
                  label={gettext("Buyer")}
                  value={@latest_invoice_snapshot.buyer_display_name_label}
                  note={buyer_id_note(@latest_invoice_snapshot)}
                  piece_id="buyer"
                />
                <InvoicePage.detail_row
                  :if={!is_nil(@invoice.invoice_number)}
                  label={gettext("Invoice number")}
                  value={@invoice.invoice_number}
                  piece_id="inv-id"
                />
                <InvoicePage.detail_row :if={@invoice.pro_forma} label={gettext("Pro forma")}>
                  <FirmowidUI.Components.Link.link
                    id="show-pro-forma"
                    kind="unstyled"
                    navigate={Navigation.pro_forma_show_path(@invoice.pro_forma)}
                    class="self-start text-sm text-grey-900 underline hover:text-teal-700"
                  >
                    {@invoice.pro_forma.number}
                  </FirmowidUI.Components.Link.link>
                </InvoicePage.detail_row>
                <InvoicePage.detail_row
                  :if={@invoice.ksef_number != nil}
                  label={gettext("KSeF number")}
                  value={@invoice.ksef_number}
                  piece_id="ksef-id"
                  mono
                />
                <InvoicePage.detail_row :if={@invoice.ksef_exemption} label={gettext("KSeF")}>
                  <.badge id="outside-ksef-badge" tone="sales" class="self-start">
                    {gettext("Issued outside KSeF")}
                  </.badge>
                </InvoicePage.detail_row>
                <InvoicePage.detail_row
                  :if={SubmissionInfo.awaiting_ksef?(@invoice)}
                  label={gettext("KSeF")}
                  value={
                    gettext("Issued offline, to send by %{date}",
                      date:
                        Firmowid.Cldr.Date.to_string!(Ksef.offline_deadline(@invoice.issue_date),
                          format: :long
                        )
                    )
                  }
                  piece_id="ksef-offline"
                />
                <InvoicePage.detail_row
                  label={gettext("Issue date")}
                  value={@invoice.issue_date}
                  piece_id="issue-date"
                />
                <InvoicePage.detail_row
                  label={
                    if @invoice.ksef_invoice_kind == :advance,
                      do: gettext("Payment date"),
                      else: gettext("Sale date")
                  }
                  value={@invoice.effective_sale_date}
                  piece_id="sale-date"
                />
                <InvoicePage.detail_row
                  :if={@latest_invoice_snapshot.margin_scheme}
                  label={gettext("VAT procedure")}
                  value={MarginScheme.label(@latest_invoice_snapshot.margin_scheme)}
                  piece_id="margin-scheme"
                />
                <InvoicePage.detail_row
                  :if={MarginScheme.whole?(@latest_invoice_snapshot)}
                  label={gettext("Gross")}
                  value={@latest_invoice_snapshot.amount}
                  piece_id="gross-value"
                />
                <InvoicePage.detail_row
                  :if={not MarginScheme.whole?(@latest_invoice_snapshot)}
                  label={gettext("Net")}
                  value={
                    Money.new(
                      @latest_invoice_snapshot.amount.currency,
                      @latest_invoice_snapshot.net_value
                    )
                  }
                  piece_id="net-value"
                />
                <InvoicePage.detail_row
                  :if={not MarginScheme.whole?(@latest_invoice_snapshot)}
                  label={gettext("VAT")}
                  value={
                    Money.new(
                      @latest_invoice_snapshot.amount.currency,
                      @latest_invoice_snapshot.vat_value
                    )
                  }
                  piece_id="vat-value"
                />
                <InvoicePage.detail_row
                  :for={share <- @invoice.collective_correction_shares}
                  label={gettext("Collective correction")}
                  value={Money.new(@invoice.effective_amount.currency, share.gross)}
                  note={
                    gettext(
                      "Part of correction %{number} of %{date}. KSeF states it for several invoices together, so we split it in proportion to their amounts.",
                      number: share.correction.invoice_number,
                      date: Firmowid.Cldr.Date.to_string!(share.correction.issue_date, format: :long)
                    )
                  }
                  piece_id={"collective-correction-#{share.id}"}
                />
                <InvoicePage.detail_row
                  :for={share <- @invoice.given_correction_shares}
                  label={gettext("Invoice %{number}", number: share.sales_invoice.invoice_number)}
                  value={Money.new(@invoice.amount.currency, share.gross)}
                  piece_id={"corrected-invoice-#{share.id}"}
                />
                <InvoicePage.detail_row
                  :if={@invoice.payment_method != nil}
                  label={gettext("Payment method")}
                  value={InvoicePage.payment_method_label(@invoice.payment_method)}
                  note={
                    if(@has_payment_term?,
                      do:
                        InvoicePage.payment_term_note(
                          @invoice.issue_date,
                          @invoice.effective_due_date
                        )
                    )
                  }
                  piece_id="payment-method"
                />
                <InvoicePage.detail_row
                  :if={@invoice.seller_account_number not in [nil, ""]}
                  label={gettext("Account")}
                  value={@invoice.seller_account_number}
                  piece_id="account-number"
                  mono
                />
                <InvoicePage.detail_row
                  :if={@latest_invoice_snapshot.sales_invoice_items != []}
                  label={gettext("Items")}
                  value={hd(@latest_invoice_snapshot.sales_invoice_items).name}
                  note={
                    ngettext(
                      "%{count} line item",
                      "%{count} line items",
                      length(@latest_invoice_snapshot.sales_invoice_items)
                    )
                  }
                  piece_id="items"
                />
              </div>
            <% end %>
          </InvoicePage.panel>
        </:left>
        <:right>
          <.payment_panel
            :if={@matching_visible? and @payment_state not in [:refund, :collective_correction]}
            invoice={@invoice}
            state={@payment_state}
            potential_transactions={@potential_transactions}
            can_write={@can_write_invoicing?}
            bank_connected?={@bank_connected?}
            assistant?={AssistantNavigation.available?(@current_user.member.organization)}
            return_to={@return_to}
          />

          <InvoicePage.panel
            :if={cycle = @invoice.expected_invoice && @invoice.expected_invoice.recurring_invoice}
            id="invoice-cycle"
            title={gettext("Cycle")}
          >
            <:action>
              <Link.link
                id="cycle-settings"
                kind="button"
                variant="outline"
                size="small"
                navigate={Navigation.recurring_invoice_path(cycle.id)}
              >
                {gettext("Cycle settings")}
              </Link.link>
            </:action>
            <InvoicePage.panel_text>
              {if(cycle.paused_on, do: gettext("Paused"), else: Recurrence.summary(cycle))}
            </InvoicePage.panel_text>
          </InvoicePage.panel>

          <InvoicePage.panel id="invoice-description" title={gettext("Internal description")}>
            <InvoiceDetails.internal_note_form
              internal_note={@invoice.internal_note}
              can_write={@can_write_invoicing?}
              target={@myself}
              accent="teal"
            />
            <InvoiceDetails.invoice_notes
              :if={@internal_notes != []}
              internal_notes={@internal_notes}
            />
          </InvoicePage.panel>
        </:right>
      </InvoicePage.columns>
    </div>
    """
  end

  attr :icon, :string, required: true
  attr :rest, :global
  slot :inner_block, required: true

  defp notice_action(assigns) do
    ~H"""
    <.button
      type="button"
      variant="unstyled"
      class="inline-flex shrink-0 cursor-pointer items-center gap-1 text-sm/4.5 font-medium text-brick-700 hover:text-brick-800"
      {@rest}
    >
      {render_slot(@inner_block)}
      <.figma_icon name={@icon} class="size-4" />
    </.button>
    """
  end

  attr :invoice, SalesInvoice, required: true
  attr :state, :atom, required: true
  attr :potential_transactions, :list, required: true
  attr :can_write, :boolean, required: true
  attr :bank_connected?, :boolean, required: true
  attr :assistant?, :boolean, required: true
  attr :return_to, :string, required: true

  # A draft made from a pro forma that a transfer has already paid.
  defp payment_panel(%{state: :draft, invoice: %{transactions: [_ | _]}} = assigns) do
    ~H"""
    <InvoicePage.panel
      id="invoice-payment"
      align="start"
      data-state="draft-matched"
      title={gettext("Matched incoming payment")}
    >
      <InvoicePage.panel_text>
        {gettext("The payment is already here. Once you issue the invoice, it will be settled.")}
      </InvoicePage.panel_text>
      <.matched_transfers invoice={@invoice} potential_transactions={@potential_transactions} />
    </InvoicePage.panel>
    """
  end

  defp payment_panel(%{state: state} = assigns)
       when state in [:draft, :cancelled, :submitting, :ksef_failed, :awaiting_ksef] do
    ~H"""
    <InvoicePage.panel
      id="invoice-payment"
      align="start"
      data-state={@state}
      title={gettext("Payment")}
    >
      <:action :if={@state not in [:draft, :cancelled]}>
        <.payment_details invoice={@invoice} />
      </:action>
      <InvoicePage.panel_text>{waiting_text(@state)}</InvoicePage.panel_text>
    </InvoicePage.panel>
    """
  end

  defp payment_panel(%{state: :paid_on_issue} = assigns) do
    ~H"""
    <InvoicePage.panel
      id="invoice-payment"
      align="start"
      data-state={@state}
      title={gettext("Payment")}
    >
      <InvoicePage.panel_text>
        {gettext("The invoice was paid when issued, so there are no bank payments to match.")}
      </InvoicePage.panel_text>
      <div class="flex flex-col">
        <InvoicePage.detail_row
          :if={@invoice.ksef_invoice_kind != :advance}
          label={gettext("Payment date")}
          value={@invoice.payment_date}
        />
        <InvoicePage.detail_row label={gettext("Amount")} value={@invoice.effective_amount} />
      </div>
    </InvoicePage.panel>
    """
  end

  defp payment_panel(%{state: :settled_by_advances} = assigns) do
    ~H"""
    <InvoicePage.panel
      id="invoice-payment"
      align="start"
      data-state={@state}
      title={gettext("Payment")}
    >
      <InvoicePage.panel_text>
        {gettext("The advances covered the full amount, so nothing is left to pay.")}
      </InvoicePage.panel_text>
    </InvoicePage.panel>
    """
  end

  defp payment_panel(%{state: :skipped} = assigns) do
    ~H"""
    <InvoicePage.panel
      id="invoice-payment"
      align="start"
      data-state={@state}
      title={InvoicePage.skipped_title(@bank_connected?)}
    >
      <:action>
        <InvoicePage.skipped_status
          can_write={@can_write}
          bank_connected?={@bank_connected?}
          overdue?={overdue?(@invoice)}
        />
      </:action>
      <InvoicePage.panel_text>{InvoicePage.skipped_text(@bank_connected?)}</InvoicePage.panel_text>
    </InvoicePage.panel>
    """
  end

  defp payment_panel(%{state: :matched} = assigns) do
    ~H"""
    <InvoicePage.panel
      id="invoice-payment"
      align="start"
      data-state={@state}
      title={gettext("Matched incoming payment")}
    >
      <:action>
        <.payment_details invoice={@invoice} />
      </:action>
      <InvoicePage.panel_text>
        {if match?([_], @invoice.transactions),
          do: gettext("This invoice is settled. Below is the payment that paid it."),
          else: gettext("This invoice is settled. Below are the payments that paid it.")}
      </InvoicePage.panel_text>
      <.matched_transfers invoice={@invoice} potential_transactions={@potential_transactions} />
    </InvoicePage.panel>
    """
  end

  defp payment_panel(%{state: :partly_paid} = assigns) do
    %{invoice: invoice, potential_transactions: candidates} = assigns
    linked = MapSet.new(invoice.transactions, & &1.id)

    assigns =
      assign(assigns,
        paid: Money.sub!(invoice.effective_amount_due, invoice.outstanding_amount),
        others: Enum.reject(candidates, fn {transaction, _score} -> transaction.id in linked end)
      )

    ~H"""
    <InvoicePage.panel
      id="invoice-payment"
      align="start"
      data-state={@state}
      title={gettext("Payment")}
      class="max-lg:order-first"
    >
      <:action>
        <.payment_details invoice={@invoice} amount={@invoice.outstanding_amount} />
      </:action>
      <InvoicePage.paid_share
        id="invoice-paid-share"
        name={gettext("Amount received")}
        paid={@paid}
        total={@invoice.effective_amount_due}
        note={
          @invoice.effective_due_date && gettext("due %{date}", date: @invoice.effective_due_date)
        }
        remark={gettext("%{amount} left", amount: @invoice.outstanding_amount)}
        flat
      />
      <.payments invoice={@invoice} return_to={@return_to} can_write={@can_write} />
      <InvoicePage.panel_text :if={@others != []}>
        {gettext("These payments may be the rest. Choose the right one and Firmowid will add it.")}
      </InvoicePage.panel_text>
      <InvoicePage.proposals
        :if={@others != []}
        invoice={@invoice}
        accent="teal"
        potential_transactions={@others}
        name_field={:debtor_name}
      />
      <InvoicePage.more_options :if={@assistant? or @can_write} id="more-options">
        <InvoicePage.other_options
          folded
          invoice={@invoice}
          is_cost_invoice={false}
          bank_connected?={@bank_connected?}
          assistant?={@assistant?}
          question={
            gettext(
              "Find the payment of the rest of this invoice, also among transactions the proposals do not show."
            )
          }
          can_write={@can_write}
        />
      </InvoicePage.more_options>
    </InvoicePage.panel>
    """
  end

  defp payment_panel(assigns) do
    ~H"""
    <InvoicePage.panel
      id="invoice-payment"
      align="start"
      data-state={@state}
      title={if(@bank_connected?, do: gettext("Match incoming payment"), else: gettext("Payment"))}
    >
      <:action><.payment_details invoice={@invoice} /></:action>
      <InvoicePage.panel_text>
        <%= cond do %>
          <% not @bank_connected? and @potential_transactions == [] -> %>
            {InvoicePage.no_bank_text()}
          <% @state == :overdue -> %>
            {ngettext(
              "%{count} day has passed since the due date. Check whether the payment went to another company account, or match the right transaction.",
              "%{count} days have passed since the due date. Check whether the payment went to another company account, or match the right transaction.",
              Date.diff(LocalDate.today(), @invoice.effective_due_date)
            )}
          <% @potential_transactions == [] -> %>
            {gettext(
              "We found no payments matching this invoice. You can search older transactions or skip searching."
            )}
          <% true -> %>
            {gettext(
              "These payments may settle this invoice. Choose the right one and Firmowid will mark it as paid."
            )}
        <% end %>
      </InvoicePage.panel_text>
      <InvoicePage.proposals
        :if={@potential_transactions != []}
        invoice={@invoice}
        accent="teal"
        potential_transactions={@potential_transactions}
        name_field={:debtor_name}
      />
      <InvoicePage.other_options
        invoice={@invoice}
        is_cost_invoice={false}
        overdue?={@state == :overdue}
        bank_connected?={@bank_connected?}
        assistant?={@assistant?}
        question={
          gettext(
            "Find the payment for this invoice, also among transactions the proposals do not show."
          )
        }
        can_write={@can_write}
      />
    </InvoicePage.panel>
    """
  end

  attr :invoice, SalesInvoice, required: true
  attr :amount, :any, default: nil, doc: "what is left to pay, when it is not the whole amount"

  defp payment_details(assigns) do
    ~H"""
    <.live_component
      id="bank-transfer-modal"
      module={FirmowidWeb.Invoicing.Components.BankTransferModal}
      invoice={@invoice}
      amount={@amount || @invoice.effective_amount_due}
    />
    """
  end

  # The client link item is for an issued invoice. Only a writer can create the link;
  # anyone can see an existing one.
  # The public page does not open a collective correction, so it gets no link.
  defp share_link_visible?(invoice, can_write_invoicing?) do
    not is_nil(invoice.invoice_number) and not SalesInvoice.collective_correction?(invoice) and
      (can_write_invoicing? or not is_nil(invoice.share_token))
  end

  defp share_url(%{share_token: token}), do: FirmowidWeb.Core.Endpoint.url() <> "/faktura/" <> token

  # Whether the first group of the actions menu (Show in KSeF, Issue a similar invoice,
  # Client link) has an item, so a separator belongs before the group that follows.
  defp menu_has_short_items?(invoice, can_write_invoicing?) do
    can_write_invoicing? or not is_nil(invoice.ksef_number && invoice.ksef_invoice_checksum) or
      not is_nil(invoice.invoice_number && invoice.share_token)
  end

  attr :invoice, SalesInvoice, required: true
  attr :potential_transactions, :list, required: true

  defp matched_transfers(assigns) do
    assigns =
      assign(
        assigns,
        :parts,
        Map.new(assigns.invoice.transactions_join_assoc, &{&1.transaction_id, &1.amount})
      )

    ~H"""
    <div class="flex flex-col gap-2">
      <InvoicePage.transfer_card
        :for={transaction <- @invoice.transactions}
        id={"matched-transaction-#{transaction.id}"}
        accent="teal"
        transaction={transaction}
        part={@parts[transaction.id]}
        name={transaction.debtor_name}
        score={InvoicePage.score_of(@potential_transactions, transaction)}
      >
        <:action>
          <.disconnect_button transaction_id={transaction.id} />
        </:action>
      </InvoicePage.transfer_card>
    </div>
    """
  end

  attr :invoice, SalesInvoice, required: true
  attr :return_to, :string, required: true
  attr :can_write, :boolean, required: true

  # What came of an invoice still waiting for the rest.
  defp payments(assigns) do
    parts = Map.new(assigns.invoice.transactions_join_assoc, &{&1.transaction_id, &1.amount})

    assigns =
      assign(assigns,
        payments: Enum.map(assigns.invoice.transactions, &{&1, parts[&1.id] || &1.amount}),
        return_to: Navigation.sales_invoice_show_path(assigns.invoice, assigns.return_to)
      )

    ~H"""
    <div id="invoice-payments" class="flex flex-col">
      <div
        :for={{transaction, part} <- @payments}
        id={"matched-transaction-#{transaction.id}"}
        class="flex items-center justify-between gap-4 border-t border-grey-200 py-3 last:pb-0"
      >
        <div class="flex min-w-0 flex-col gap-1">
          <Link.link
            kind="unstyled"
            navigate={Navigation.transaction_show_path(transaction, @return_to)}
            class="text-base text-grey-900 tabular-nums hover:underline"
          >
            {part}
          </Link.link>
          <p class="text-sm text-grey-600">
            {transaction.booking_date}
            <%= if !Money.equal?(part, transaction.amount) do %>
              · {gettext("from a payment of %{amount}", amount: transaction.amount)}
            <% end %>
          </p>
        </div>
        <.disconnect_button :if={@can_write} transaction_id={transaction.id} />
      </div>
    </div>
    """
  end

  attr :transaction_id, :string, required: true

  defp disconnect_button(assigns) do
    ~H"""
    <.button
      type="button"
      variant="link"
      accent="teal"
      size="small"
      class="px-1.75"
      phx-click="disconnect"
      phx-value-transaction_id={@transaction_id}
      aria-label={gettext("Undo matching")}
      title={gettext("Undo matching")}
    >
      <.figma_icon name="return" class="size-4" />
    </.button>
    """
  end

  defp waiting_text(:draft),
    do:
      gettext(
        "This invoice is still a draft. Once you issue it, Firmowid will start looking for payments that may settle it."
      )

  defp waiting_text(:cancelled),
    do: gettext("The invoice was cancelled with a correction. There are no payments to match.")

  defp waiting_text(:submitting),
    do:
      gettext(
        "The invoice is on its way to KSeF. Once KSeF accepts it, Firmowid will start looking for payments that may settle it."
      )

  defp waiting_text(:ksef_failed),
    do:
      gettext(
        "KSeF has not accepted the invoice yet. Once you send it again and KSeF accepts it, Firmowid will start looking for payments that may settle it."
      )

  defp waiting_text(:awaiting_ksef),
    do:
      gettext(
        "The invoice is waiting to be sent to KSeF. Once KSeF accepts it, Firmowid will start looking for payments that may settle it."
      )

  # Where the invoice stands for payment; the first matching state wins: first how it
  # is settled, then where it is on its way to KSeF and the buyer.
  # Without matching, `skip_invoicing` and the transactions are forbidden fields, which
  # a condition would take for true: such a member only sees whether it is still open.
  defp payment_state(invoice, submission_info, cancelled?, matching_visible?),
    do: settled_state(invoice, cancelled?, matching_visible?) || open_state(invoice, submission_info)

  defp settled_state(%{is_draft: true}, _cancelled?, _matching_visible?), do: :draft
  defp settled_state(_invoice, true, _matching_visible?), do: :cancelled

  defp settled_state(invoice, _cancelled?, matching_visible?) do
    cond do
      SalesInvoice.states_payment?(invoice) ->
        :paid_on_issue

      matching_visible? and invoice.skip_invoicing ->
        :skipped

      matching_visible? and invoice.transactions != [] ->
        if Money.positive?(invoice.outstanding_amount), do: :partly_paid, else: :matched

      invoice.is_settled_by_advances ->
        :settled_by_advances

      true ->
        nil
    end
  end

  defp open_state(invoice, submission_info) do
    cond do
      SubmissionInfo.submitting?(submission_info) -> :submitting
      SubmissionInfo.failed?(submission_info) -> :ksef_failed
      SubmissionInfo.awaiting_ksef?(invoice) -> :awaiting_ksef
      overdue?(invoice) -> :overdue
      true -> :open
    end
  end

  # A Polish NIP gets its label; a foreign identifier (EU VAT, EIN) already says what it is.
  defp buyer_id_note(%{buyer_id: nil}), do: nil

  defp buyer_id_note(%{buyer_id: id, buyer_country: country}) when country in [nil, "PL"],
    do: gettext("NIP %{nip}", nip: id)

  defp buyer_id_note(%{buyer_id: id}), do: id

  defp overdue?(invoice),
    do: invoice.effective_due_date != nil and Date.before?(invoice.effective_due_date, LocalDate.today())

  defp status(:skipped, bank_connected?), do: InvoicePage.skipped_badge(bank_connected?)
  defp status(state, _bank_connected?), do: status(state)

  defp status(:draft), do: {"neutral", gettext("Draft")}
  defp status(:cancelled), do: {"neutral", gettext("Cancelled")}
  defp status(:paid_on_issue), do: {"success", pgettext("invoice status", "Paid")}
  defp status(:matched), do: {"success", pgettext("invoice status", "Paid")}
  defp status(:partly_paid), do: {"partial", pgettext("invoice status", "Partly paid")}
  defp status(:settled_by_advances), do: {"success", gettext("Paid by advances")}
  defp status(:submitting), do: {"neutral", gettext("Sending to KSeF")}
  defp status(:ksef_failed), do: {"danger", gettext("Sending failed")}
  defp status(:awaiting_ksef), do: {"neutral", gettext("Awaiting KSeF")}
  defp status(:overdue), do: {"danger", gettext("Overdue")}
  defp status(:open), do: {"neutral", gettext("Awaiting incoming payment")}
  defp status(:refund), do: {"neutral", gettext("Correction")}
  defp status(:collective_correction), do: {"neutral", gettext("Collective correction")}

  defp amount_label(state, _bank_connected?) when state in [:paid_on_issue, :matched],
    do: pgettext("invoice amount", "Paid")

  defp amount_label(:skipped, false = _bank_connected?), do: pgettext("invoice amount", "Paid")
  defp amount_label(:refund, _bank_connected?), do: gettext("Total to refund")
  defp amount_label(:collective_correction, _bank_connected?), do: gettext("Amount")
  defp amount_label(_state, _bank_connected?), do: gettext("To receive")

  defp edit_label(%{is_draft: true}), do: gettext("Edit invoice")
  defp edit_label(_invoice), do: gettext("Issue correction invoice")

  defp buyer_vat_problem(snapshot, scope) do
    counterparty =
      if EuVatReview.applies?(snapshot) and snapshot.counterparty_id do
        Invoicing.get_counterparty!(snapshot.counterparty_id,
          scope: scope,
          not_found_error?: false
        )
      end

    EuVatReview.issued_problem(snapshot, counterparty)
  end

  defp buyer_vat_problem_text(:invalid, snapshot),
    do:
      gettext(
        "The buyer's EU VAT number %{number} does not match the %{country} format. If it is wrong, fix the counterparty, cancel this invoice and issue a new one.",
        number: snapshot.buyer_id,
        country: CountryCodes.country_name(CountryCodes.normalize(snapshot.buyer_country))
      )

  defp buyer_vat_problem_text({:inactive, checked_at}, snapshot),
    do:
      gettext("VIES did not confirm the buyer's EU VAT number %{number} on %{date}. Check it with the buyer.",
        number: snapshot.buyer_id,
        date: Calendar.strftime(checked_at, "%d.%m.%Y")
      )

  @impl true
  def handle_event("show_timeline", _params, socket) do
    {:noreply, assign(socket, show_timeline: true)}
  end

  def handle_event("hide_timeline", _params, socket) do
    {:noreply, assign(socket, show_timeline: false)}
  end

  def handle_event("toggle_document", _params, socket) do
    {:noreply, update(socket, :shown_documents, &InvoiceDetails.toggle_documents/1)}
  end

  def handle_event("open_cancel_modal", %{"mode" => "cancel_and_new"}, socket),
    do: open_cancel_modal(socket, :cancel_and_new)

  def handle_event("open_cancel_modal", %{"mode" => "cancel"}, socket), do: open_cancel_modal(socket, :cancel)

  def handle_event("set_cancel_mode", %{"mode" => "cancel_and_new"}, socket),
    do: {:noreply, assign(socket, :cancel_view, %{socket.assigns.cancel_view | mode: :cancel_and_new})}

  def handle_event("set_cancel_mode", %{"mode" => "cancel"}, socket),
    do: {:noreply, assign(socket, :cancel_view, %{socket.assigns.cancel_view | mode: :cancel})}

  def handle_event("save_internal_note", %{"internal_note" => note}, socket) do
    updated_invoice =
      SalesInvoice.update_internal_note!(socket.assigns.invoice, note, scope: socket.assigns.scope)

    invoice = %{socket.assigns.invoice | internal_note: updated_invoice.internal_note}

    {:noreply,
     assign(socket,
       invoice: invoice,
       invoices_for_preview: Enum.reverse([invoice | invoice.corrections])
     )}
  end

  def handle_event("resend_to_ksef", _params, socket) do
    case SalesInvoice.resend_to_ksef(socket.assigns.invoice, scope: socket.assigns.scope) do
      {:ok, _invoice} ->
        LiveToast.send_toast(:info, gettext("The invoice is being sent to KSeF again."))

        {:noreply,
         socket
         |> assign(submission_info: %SubmissionInfo{status: :submitting})
         |> assign_payment_state()}

      {:error, %Ash.Error.Invalid{errors: [%{message: message} = error | _rest]}}
      when is_binary(message) ->
        LiveToast.send_toast(:error, Inputs.translate_error({message, Map.get(error, :vars, [])}))
        {:noreply, socket}

      # Sent or locked meanwhile, e.g. from another tab.
      {:error, _error} ->
        LiveToast.send_toast(
          :error,
          gettext("The invoice could not be sent again. Refresh the page.")
        )

        {:noreply, socket}
    end
  end

  # The modal is already in the page, so its `show` alone would not open it again.
  defp open_cancel_modal(socket, mode) do
    {:noreply,
     socket
     |> assign(:cancel_view, %{open?: true, mode: mode})
     |> push_event("js-exec", %{to: "#cancel-invoice-modal", attr: "phx-show"})}
  end

  defp cancel_view(nil), do: %{open?: false, mode: :cancel}
  defp cancel_view(:cancel_and_reissue), do: %{open?: true, mode: :cancel_and_new}

  # The panel names the document it shows alone; the page's own number is the original invoice's.
  defp panel_title(_invoice, nil), do: gettext("Details")
  defp panel_title(_invoice, :all), do: gettext("Invoice")

  defp panel_title(%{id: id} = invoice, id), do: gettext("Invoice %{number}", number: invoice.invoice_number)

  defp panel_title(invoice, id) do
    correction = Enum.find(invoice.corrections, &(&1.id == id))
    gettext("Correction %{number}", number: correction.invoice_number)
  end

  defp show_timeline_button?(submission_info), do: SubmissionInfo.attempted?(submission_info)

  defp assign_payment_state(socket) do
    %{invoice: invoice, submission_info: submission_info, cancelled?: cancelled?} = socket.assigns

    state =
      cond do
        # Its invoices are paid and settled, with their shares of it.
        SalesInvoice.collective_correction?(invoice) ->
          :collective_correction

        refund?(invoice) ->
          :refund

        true ->
          payment_state(invoice, submission_info, cancelled?, socket.assigns.matching_visible?)
      end

    paid_on_issue? = SalesInvoice.states_payment?(invoice)

    assign(socket,
      payment_state: state,
      paid_on_issue?: paid_on_issue?,
      # Advances paid on different days leave an invoice they settle without a date to show.
      has_payment_term?: not paid_on_issue? and state not in [:settled_by_advances, :collective_correction],
      status: status(state, socket.assigns.bank_connected?),
      open?: state in [:open, :overdue, :partly_paid, :awaiting_ksef, :ksef_failed, :submitting]
    )
  end

  # A standalone correction with a negative amount due is not a receivable: the organization owes
  # the buyer, so nothing awaits payment and no transaction is matched to it.
  defp refund?(%SalesInvoice{effective_amount_due: %Money{} = amount} = invoice) do
    SalesInvoice.standalone_correction?(invoice) and Money.negative?(amount)
  end

  defp refund?(_invoice), do: false
end
