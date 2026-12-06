defmodule FirmowidWeb.Invoicing.Components.SalesInvoiceDetails do
  @moduledoc false
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.InvoicingBadges
  import FirmowidWeb.Infrastructure.Flags, only: [flag_enabled?: 2]
  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [attach_access_hook: 2]
  import FirmowidWeb.Invoicing.Components.StatusButton
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.EuVatReview
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CorrectionReason
  alias Firmowid.Ksef
  alias Firmowid.Ksef.SubmissionInfo
  alias FirmowidUI.Components.Inputs
  alias FirmowidWeb.Assistant.Utilities.Navigation, as: AssistantNavigation
  alias FirmowidWeb.Invoicing.Components.InvoiceDetails
  alias FirmowidWeb.Invoicing.Components.InvoiceDownloadModal
  alias FirmowidWeb.Invoicing.Components.InvoiceTimeline
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  @impl true
  def mount(socket) do
    {:ok, socket |> attach_access_hook(:scope) |> assign(show_timeline: false, is_cost_invoice: false)}
  end

  @impl true
  def update(assigns, socket) do
    alias Firmowid.Invoicing.Calculations.AnnotatedCorrections
    # Fetch submission info when invoice is assigned
    submission_info =
      if assigns[:invoice] do
        SubmissionInfo.for_invoice(assigns.invoice)
      else
        %SubmissionInfo{status: :not_submitted}
      end

    # Use already-loaded corrections and annotate directly
    # (Ash.load! with :annotated_corrections re-fetches, losing attribute selection)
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
          :payment_date,
          :reconciliation_status,
          :is_correctable,
          :is_cancellable,
          sales_invoice_items: [:net_value, :vat_value, :gross_value],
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
      |> then(fn inv -> %{inv | corrections: AnnotatedCorrections.annotate(inv)} end)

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

    cancelled? = Decimal.eq?(Money.to_decimal(latest_invoice_snapshot.amount), 0)

    description =
      latest_invoice_snapshot.sales_invoice_items
      |> List.first(%{})
      |> Map.get(:name, "")

    internal_notes =
      invoice.corrections
      |> Enum.map(& &1.internal_note)
      |> Enum.reject(&is_nil/1)

    socket =
      socket
      |> assign(assigns)
      |> assign(
        invoice: invoice,
        submission_info: submission_info,
        party_display_name: latest_invoice_snapshot.buyer_display_name_label,
        description: description,
        latest_invoice_snapshot: latest_invoice_snapshot,
        buyer_vat_number_rejected?: not cancelled? and EuVatReview.number_rejected?(latest_invoice_snapshot),
        # Only issued invoices that are not cancelled need action on their buyer number;
        # a draft (no number yet) with a broken number is stopped when it is issued.
        buyer_vat_problem:
          if(invoice.invoice_number && not cancelled?,
            do: buyer_vat_problem(latest_invoice_snapshot, assigns.scope)
          ),
        invoices_for_preview: Enum.reverse([invoice | invoice.corrections]),
        internal_notes: internal_notes,
        cancelled?: cancelled?,
        show_timeline_button: show_timeline_button?(submission_info)
      )
      |> assign(permissions(invoice, cancelled?, assigns))

    {:ok, socket}
  end

  # The sales invoicing role edits drafts but issues no corrections, and deletes only an
  # unnumbered draft, which the destroy policy decides for the invoice itself.
  defp permissions(invoice, cancelled?, %{current_user: user, scope: scope}) do
    can_write_invoicing? = Ash.can?({SalesInvoice, :revise}, user)
    can_correct? = Ash.can?({SalesInvoice, :correct}, user)

    %{
      can_write_invoicing?: can_write_invoicing?,
      # A draft is edited; an issued invoice only through a correction.
      can_edit?: can_write_invoicing? and (invoice.is_draft or (invoice.is_correctable and can_correct?)),
      can_cancel?: invoice.is_cancellable and not cancelled? and Ash.can?({SalesInvoice, :cancel}, user),
      can_delete?: invoice.is_deletable and Ash.can?({invoice, :destroy}, scope)
    }
  end

  attr :invoice, SalesInvoice, required: true
  attr :preview_url, :string, required: true
  attr :preview_type, :atom, required: true
  attr :potential_transactions, :list, default: []

  attr :matching_visible?, :boolean,
    required: true,
    doc: "whether the member sees the invoice's payment matching, which the invoice's own fields do not tell"

  attr :show_vat_for_sales_invoice, :boolean, default: true
  attr :firmowid_branding, :boolean, required: true
  attr :current_user, :map, required: true
  attr :return_to, :string, default: nil
  attr :scope, :map, required: true

  @impl true
  def render(assigns) do
    [delete_before, delete_after] =
      "Are you sure you want to delete invoice %{number}?"
      |> gettext(number: "__NUMBER__")
      |> String.split("__NUMBER__", parts: 2)

    [cancel_before, cancel_after] =
      "Are you sure you want to cancel invoice %{number}? We will issue a correction invoice that zeroes the items."
      |> gettext(number: "__NUMBER__")
      |> String.split("__NUMBER__", parts: 2)

    assigns =
      assign(assigns,
        delete_before: delete_before,
        delete_after: delete_after,
        cancel_before: cancel_before,
        cancel_after: cancel_after
      )

    ~H"""
    <div id="invoice-show" class="flex flex-col">
      <InvoiceDetails.invoice_header
        variant={invoice_source_badge_variant(@invoice)}
        is_cost_invoice={false}
        party_display_name={@party_display_name}
        description={@description}
        return_to={@return_to}
      />

      <div class="flex min-w-0 flex-col bg-white lg:flex-row">
        <InvoiceDetails.aside>
          <%= if @show_timeline do %>
            <InvoiceTimeline.invoice_timeline
              invoice={@invoice}
              invoice_type={:sales}
              submission_info={@submission_info}
            />
          <% else %>
            <div class="flex flex-row flex-wrap justify-end gap-4 xl:gap-x-2">
              <div class="mr-auto flex flex-row gap-3 xl:gap-4">
                <.link
                  :if={@can_write_invoicing?}
                  navigate={
                    Navigation.sales_invoice_creator_path(%{skopiuj: @latest_invoice_snapshot.id})
                  }
                  kind="button"
                  variant="tertiary"
                  size="small"
                >
                  <Lucideicons.copy /><span class="max-xl:sr-only">{gettext("Copy")}</span>
                </.link>

                <%= if @can_edit? do %>
                  <%= if SubmissionInfo.edit_unavailable?(@invoice, @submission_info) do %>
                    <span
                      id="edit-invoice-button-tooltip"
                      phx-hook="Tippy"
                      data-tippy-content={
                        SubmissionInfo.edit_unavailable_reason(@invoice, @submission_info)
                      }
                      data-tippy-delay="100"
                      class="inline-flex"
                      tabindex="0"
                    >
                      <.button
                        id="edit-invoice-button"
                        type="button"
                        variant="tertiary"
                        size="small"
                        disabled
                        aria-describedby="edit-invoice-button-description"
                      >
                        <.icon name="hero-pencil-square" class="size-4" />
                        <span class="max-xl:sr-only">{gettext("Edit")}</span>
                      </.button>
                    </span>
                    <span id="edit-invoice-button-description" class="sr-only">
                      {SubmissionInfo.edit_unavailable_reason(@invoice, @submission_info)}
                    </span>
                  <% else %>
                    <.link
                      id="edit-invoice-link"
                      phx-hook="Tippy"
                      data-tippy-content={
                        if @invoice.ksef_number,
                          do: gettext("Issue correction invoice"),
                          else: gettext("Edit invoice")
                      }
                      data-tippy-delay="100"
                      navigate={
                        Navigation.sales_invoice_edit_path(@latest_invoice_snapshot, @return_to)
                      }
                      kind="button"
                      variant="tertiary"
                      size="small"
                    >
                      <.icon name="hero-pencil-square" class="size-4" />
                      <span class="max-xl:sr-only">{gettext("Edit")}</span>
                    </.link>
                  <% end %>
                <% end %>

                <.button
                  :if={@can_delete?}
                  phx-click={show_modal("delete-invoice-modal")}
                  variant="tertiary"
                  size="small"
                >
                  <.icon name="hero-trash-solid" class="size-4" />
                  <span class="max-xl:sr-only">
                    {gettext("Delete")}
                  </span>
                </.button>

                <.button
                  :if={@can_cancel?}
                  phx-click={show_modal("cancel-invoice-modal")}
                  variant="tertiary"
                  size="small"
                >
                  <.icon name="hero-trash-solid" class="size-4" />
                  <span class="max-xl:sr-only">
                    {pgettext("invoice action", "Cancel")}
                  </span>
                </.button>

                <%!-- should download button download invoice with corrections? --%>
                <.live_component
                  module={InvoiceDownloadModal}
                  id={"sales-download-#{@invoice.id}"}
                  download_path={Navigation.sales_invoice_pdf_path(@invoice)}
                  trigger_variant="tertiary"
                  trigger_size="small"
                  button_label={gettext("Download")}
                />
              </div>

              <.button
                :if={@show_timeline_button}
                class={[
                  "ml-auto",
                  SubmissionInfo.failed?(@submission_info) &&
                    "text-brick-700 hover:bg-brick-700 hover:text-brick-200 hover:ring-brick-700"
                ]}
                variant="tertiary"
                size="small"
                phx-click="show_timeline"
                phx-target={@myself}
              >
                {gettext("Invoice history")}
                <span
                  :if={SubmissionInfo.failed?(@submission_info)}
                  class="absolute -top-2.5 -right-2.5 flex size-5 items-center justify-center rounded-full border-2 border-brick-200 bg-brick-700 p-1 text-xs font-bold text-brick-200"
                >
                  !
                </span>
              </.button>

              <div :if={@can_delete?} class="absolute">
                <.modal id="delete-invoice-modal" on_cancel={hide_modal("delete-invoice-modal")}>
                  <p>
                    {@delete_before}<span class="font-semibold">{@invoice.invoice_number}</span>{@delete_after}
                  </p>
                  <div class="mt-6 flex justify-end gap-3">
                    <.button
                      type="button"
                      variant="tertiary"
                      phx-click={hide_modal("delete-invoice-modal")}
                    >
                      {gettext("Cancel")}
                    </.button>
                    <.button
                      phx-click={
                        JS.exec("data-cancel", to: "#delete-invoice-modal")
                        |> JS.push("delete")
                      }
                      variant="destructive"
                      phx-disable-with={gettext("Deleting...")}
                    >
                      {gettext("Delete")}
                    </.button>
                  </div>
                </.modal>
              </div>

              <div :if={@can_cancel?} class="absolute">
                <.modal id="cancel-invoice-modal" on_cancel={hide_modal("cancel-invoice-modal")}>
                  <.form
                    for={%{}}
                    id="cancel-invoice-form"
                    phx-submit={
                      JS.exec("data-cancel", to: "#cancel-invoice-modal")
                      |> JS.push("cancel")
                    }
                  >
                    <p>
                      {@cancel_before}<span class="font-semibold">{@invoice.invoice_number}</span>{@cancel_after}
                    </p>
                    <div class="mt-4">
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
                        <span>{gettext(
                          "I confirm the cancellation repeats the number of this invoice."
                        )}</span>
                      </label>
                    </div>
                    <div class="mt-6 flex justify-end gap-3">
                      <.button
                        type="button"
                        variant="tertiary"
                        phx-click={hide_modal("cancel-invoice-modal")}
                      >
                        {gettext("Back")}
                      </.button>
                      <.button
                        type="submit"
                        variant="destructive"
                        phx-disable-with={gettext("Cancelling...")}
                      >
                        {gettext("Cancel invoice")}
                      </.button>
                    </div>
                  </.form>
                </.modal>
              </div>

              <div :if={@can_write_invoicing? && @invoice.share_token} class="absolute">
                <.modal id="revoke-share-link-modal" on_cancel={hide_modal("revoke-share-link-modal")}>
                  <:header>
                    <h3 id="revoke-share-link-modal-title" class="text-lg font-semibold text-grey-900">
                      {gettext("Revoke the invoice link?")}
                    </h3>
                    <p id="revoke-share-link-modal-description" class="mt-3 text-sm text-grey-700">
                      {gettext(
                        "The current link will stop working, including in emails already sent to the buyer. A new link is created the next time you copy the link, or when the invoice or a payment reminder is emailed."
                      )}
                      <%!-- Corrections have no link of their own: they open under this invoice's link. --%>
                      <span :if={@invoice.corrections != []}>
                        {gettext(
                          "The current link also opens this invoice's corrections, so it will stop working for them too."
                        )}
                      </span>
                    </p>
                  </:header>
                  <div class="flex flex-col-reverse gap-3 sm:flex-row sm:justify-end">
                    <.button
                      type="button"
                      variant="tertiary"
                      size="small"
                      phx-click={hide_modal("revoke-share-link-modal")}
                    >
                      {gettext("Cancel")}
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
                      {gettext("Revoke link")}
                    </.button>
                  </div>
                </.modal>
              </div>

              <div class="flex gap-1">
                <span
                  :if={@can_write_invoicing? && @invoice.share_token}
                  id="revoke-share-link-button-container"
                  phx-hook="Tippy"
                  data-tippy-content={gettext("Revoke invoice link")}
                  data-tippy-delay="100"
                >
                  <.button
                    id="revoke-share-link-button"
                    type="button"
                    variant="tertiary"
                    size="small"
                    phx-click={show_modal("revoke-share-link-modal")}
                    aria-label={gettext("Revoke invoice link")}
                  >
                    <Lucideicons.link_2_off />
                  </.button>
                </span>

                <%!-- Only a writer can create the link; anyone can copy an existing one. --%>
                <span
                  :if={@invoice.invoice_number && (@can_write_invoicing? or @invoice.share_token)}
                  id="share-invoice-button-container"
                  phx-hook="Tippy"
                  data-tippy-content={pgettext("share invoice tooltip", "Copy invoice link")}
                  data-tippy-delay="100"
                >
                  <.button
                    id="share-invoice-button"
                    phx-hook="CopyToClipboard"
                    variant={if @invoice.share_token, do: "primary", else: "tertiary"}
                    accent="teal"
                    size="small"
                    phx-click="create_share_link"
                    aria-label={gettext("Copy invoice link")}
                  >
                    <Lucideicons.share_2 />
                  </.button>
                </span>
              </div>
            </div>

            <div
              :if={@buyer_vat_problem}
              id="invoice-buyer-vat-alert"
              role="alert"
              class="mbs-4 flex items-start gap-2 rounded-lg bg-brick-100 p-3 text-sm text-brick-700"
            >
              <Lucideicons.alert_triangle class="mbs-0.5 size-4 shrink-0" />
              <span>{buyer_vat_problem_text(@buyer_vat_problem, @latest_invoice_snapshot)}</span>
            </div>

            <InvoiceDetails.invoice_metadata>
              <InvoiceDetails.invoice_metadata_piece
                :if={is_nil(@invoice.invoice_number)}
                label={gettext("Invoice status")}
                value={gettext("Draft")}
                piece_id="invoice-status"
              />
              <InvoiceDetails.invoice_metadata_piece
                :if={!is_nil(@invoice.invoice_number)}
                label={gettext("Invoice number")}
                value={@invoice.invoice_number}
                piece_id="inv-id"
              />
              <InvoiceDetails.invoice_metadata_piece
                :if={@invoice.ksef_number != nil}
                label={gettext("KSeF ID")}
                value={@invoice.ksef_number}
                piece_id="ksef-id"
              />
              <InvoiceDetails.invoice_metadata_piece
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
              <InvoiceDetails.invoice_metadata_piece
                label={gettext("Buyer")}
                value={@latest_invoice_snapshot.buyer_display_name_label}
                piece_id="buyer"
              />
              <InvoiceDetails.invoice_metadata_piece
                label={gettext("Issue date")}
                value={@invoice.issue_date}
                piece_id="issue-date"
              />
              <InvoiceDetails.invoice_metadata_piece
                label={
                  if @invoice.ksef_invoice_kind == :advance,
                    do: gettext("Payment date"),
                    else: gettext("Sale date")
                }
                value={@invoice.effective_sale_date}
                piece_id="sale-date"
              />
              <InvoiceDetails.invoice_metadata_piece
                :if={not @invoice.is_paid_on_issue}
                label={gettext("Payment due date")}
                value={@invoice.effective_due_date}
                piece_id="due-date"
              />
              <InvoiceDetails.invoice_metadata_piece
                :if={@invoice.is_paid_on_issue and @invoice.ksef_invoice_kind != :advance}
                label={gettext("Payment date")}
                value={@invoice.payment_date}
                piece_id="payment-date"
              />
            </InvoiceDetails.invoice_metadata>
            <div
              :if={
                SubmissionInfo.awaiting_ksef?(@invoice) and SubmissionInfo.failed?(@submission_info)
              }
              id="offline-resend"
              class="mt-3 flex flex-wrap items-center gap-x-4 gap-y-2 text-sm text-brick-700"
            >
              <p>
                {gettext(
                  "KSeF did not accept the invoice. Send it again: the codes already handed to the buyer keep working."
                )}
              </p>
              <.button
                :if={@can_write_invoicing?}
                type="button"
                variant="tertiary"
                size="small"
                phx-click="resend_to_ksef"
                phx-target={@myself}
              >
                {gettext("Send to KSeF again")}
              </.button>
            </div>

            <InvoiceDetails.invoice_amount
              is_cost_invoice={false}
              paid={@invoice.is_paid_on_issue}
              amount={@latest_invoice_snapshot.amount_due}
            />
          <% end %>

          <InvoiceDetails.internal_note_form
            internal_note={@invoice.internal_note}
            can_write={@can_write_invoicing?}
            target={@myself}
          />

          <%= if @internal_notes != [] do %>
            <InvoiceDetails.invoice_notes internal_notes={@internal_notes} />
          <% end %>

          <InvoiceDetails.invoice_preview>
            <:subpreview
              :for={invoice <- @invoices_for_preview}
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
                    currency_rate={Invoicing.get_currency_rate(invoice)}
                    show_vat={@show_vat_for_sales_invoice}
                    reference_invoice={invoice.reference_invoice}
                    firmowid_branding={@firmowid_branding}
                  />
                </InvoiceDetails.scalable_invoice_preview>
              </Phoenix.Component.link>
            </:subpreview>
          </InvoiceDetails.invoice_preview>
        </InvoiceDetails.aside>

        <InvoiceDetails.main>
          <.live_component
            :if={
              flag_enabled?(:analysis_dashboard, assigns) and @matching_visible? and
                @invoice.reconciliation_status != :pending
            }
            module={FirmowidWeb.Analysis.Components.EntryCategories}
            id="invoice-categories"
            entry={@invoice}
            scope={@scope}
            feature_flags={@feature_flags}
          />
          <%!-- Without matching, `skip_invoicing` and the transactions are forbidden fields,
               which a condition would take for true. --%>
          <%= cond do %>
            <% not @matching_visible? -> %>
              <%!-- Paid when issued: there is no transaction to match or skip. --%>
            <% @invoice.is_paid_on_issue -> %>
            <% @invoice.skip_invoicing -> %>
              <InvoiceDetails.invoice_skipped_view
                is_cost_invoice={false}
                can_write={@can_write_invoicing?}
              />
            <% not Enum.empty?(@invoice.transactions) -> %>
              <InvoiceDetails.transaction_match
                assistant?={AssistantNavigation.available?(@current_user.member.organization)}
                is_cost_invoice={false}
                transactions={@invoice.transactions}
              >
                <:status_action>
                  <.status_button
                    type="button"
                    phx-click="disconnect"
                    icon="hero-arrow-uturn-left-micro"
                  />
                </:status_action>
              </InvoiceDetails.transaction_match>
            <% true -> %>
              <InvoiceDetails.potential_transactions
                assistant?={AssistantNavigation.available?(@current_user.member.organization)}
                potential_transactions={@potential_transactions}
                is_cost_invoice={@is_cost_invoice}
                invoice={@invoice}
                can_write={@can_write_invoicing?}
              />
          <% end %>
        </InvoiceDetails.main>
      </div>
    </div>
    """
  end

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
        {:noreply, assign(socket, submission_info: %SubmissionInfo{status: :submitting})}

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

  defp show_timeline_button?(submission_info), do: SubmissionInfo.attempted?(submission_info)
end
