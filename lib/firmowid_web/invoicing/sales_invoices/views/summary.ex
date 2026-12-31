defmodule FirmowidWeb.Invoicing.SalesInvoices.Views.Summary do
  @moduledoc """
  LiveView for displaying the summary page after a sales invoice has been created.

  This page shows the invoice details and KSeF submission status, allowing users to:
  - View the created invoice
  - Monitor KSeF submission progress
  - Navigate to edit the invoice or create a new one
  """
  use FirmowidWeb, :live_view

  import Firmowid.Invoicing.SalesInvoice, only: [is_correction_kind: 1]
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.SalesInvoiceChain
  alias Firmowid.Ksef
  alias Firmowid.Ksef.SubmissionInfo
  alias FirmowidUI.Components.Inputs
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  @invoice_loads [
    :net_value,
    :vat_value,
    :gross_value,
    :amount,
    :is_paid_on_issue,
    :is_paid_advance_correction,
    :given_correction_shares,
    :payment_date,
    :third_parties,
    sales_invoice_items: [:net_value, :vat_value, :gross_value],
    corrections: [
      :amount,
      :third_parties,
      sales_invoice_items: [:net_value, :vat_value, :gross_value]
    ],
    corrected_invoice: :corrections,
    latest_correction: [
      :amount,
      :third_parties,
      sales_invoice_items: [:net_value, :vat_value, :gross_value]
    ]
  ]

  @impl true
  def mount(%{"id" => id} = params, _session, socket) do
    current_user = socket.assigns.current_user

    scope = socket.assigns.ash_scope
    return_to = Navigation.return_to_path(params["powrot_do"])

    invoice = load_invoice!(id, scope)

    logo_url = Invoicing.get_logo_url(invoice.organization_id, scope: scope)

    submission_info = SubmissionInfo.for_invoice(invoice)

    can_resend? =
      SubmissionInfo.awaiting_ksef?(invoice) and
        Ash.can?({invoice, :resend_to_ksef}, scope, maybe_is: false)

    # Subscribe to KSeF status updates if submission is in progress
    if SubmissionInfo.submitting?(submission_info) do
      Ksef.subscribe_ksef_status(current_user.member.organization_id)
    end

    {previous_invoices, invoice} = get_previous_invoices(invoice, scope)

    socket =
      socket
      |> assign(:invoice, invoice)
      |> assign(:logo_url, logo_url)
      |> assign(:previous_invoices, previous_invoices)
      |> assign(:submission_info, submission_info)
      |> assign(:can_resend?, can_resend?)
      |> assign(:can_correct?, Ash.can?({SalesInvoice, :correct}, scope))
      |> assign(:return_to, return_to)
      |> assign(:page_title, gettext("Sales invoice"))

    {:ok, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto my-4 flex w-full max-w-6xl flex-col gap-4">
      <p class="text-sm text-grey-600">
        {gettext("Invoice wizard")} | <span class="text-grey-700">{gettext("Invoice issued")}</span>
      </p>
      <%= cond do %>
        <% SubmissionInfo.awaiting_ksef?(@invoice) and SubmissionInfo.submitting?(@submission_info) -> %>
          <div>
            <h1 class="text-2xl/tight font-medium">{gettext("Invoice issued offline")}</h1>
            <p id="offline-deadline" class="mt-1 text-sm text-grey-600">
              {gettext("Firmowid sends it to KSeF by %{date}.",
                date:
                  Firmowid.Cldr.Date.to_string!(Ksef.offline_deadline(@invoice.issue_date),
                    format: :long
                  )
              )}
            </p>
          </div>
        <% SubmissionInfo.submitting?(@submission_info) -> %>
          <h1 class="flex items-baseline gap-1 text-2xl/tight font-medium">
            {gettext("Invoice is being sent")}
            <span class="inline-flex gap-1">
              <span class="size-1.5 rounded-full bg-grey-400 [animation-delay:-0.3s] motion-safe:animate-bounce motion-reduce:animate-pulse"></span>
              <span class="size-1.5 rounded-full bg-grey-400 [animation-delay:-0.15s] motion-safe:animate-bounce motion-reduce:animate-pulse"></span>
              <span class="size-1.5 rounded-full bg-grey-400 motion-safe:animate-bounce motion-reduce:animate-pulse"></span>
            </span>
          </h1>
        <% SubmissionInfo.submitted?(@submission_info) -> %>
          <h1 class="text-2xl/tight font-medium">{gettext("Invoice sent to KSeF")}</h1>
        <% SubmissionInfo.failed?(@submission_info) -> %>
          <div id="ksef-failure" role="alert">
            <h1 class="text-2xl/tight font-medium text-brick-700">
              {gettext("Sending to KSeF failed")}
            </h1>
            <p
              :if={SubmissionInfo.awaiting_ksef?(@invoice)}
              id="offline-kept-notice"
              class="mt-1 max-w-xl text-sm/snug text-grey-700"
            >
              {gettext(
                "The invoice was issued offline, so it keeps its number. Send it again: the codes already handed to the buyer keep working."
              )}
            </p>
            <p
              :if={not SubmissionInfo.awaiting_ksef?(@invoice)}
              id="returned-to-draft-notice"
              class="mt-1 max-w-xl text-sm/snug text-grey-700"
            >
              {gettext(
                "The invoice returned to a draft without a number. Correct the details and issue it again."
              )}
            </p>
            <%!-- KSeF's own message is technical and often English; it helps support, not the owner. --%>
            <details
              :if={@submission_info.error}
              id="ksef-failure-details"
              class="group mt-3 max-w-xl"
              phx-mounted={JS.ignore_attributes("open")}
            >
              <summary class="inline-flex cursor-pointer list-none items-center gap-1 text-sm text-grey-600 hover:text-grey-900 [&::-webkit-details-marker]:hidden">
                {gettext("Technical details")}
                <Lucideicons.chevron_down
                  class="size-4 flex-none group-open:rotate-180 motion-safe:transition-transform"
                  aria-hidden="true"
                />
              </summary>
              <p class="mt-2 text-xs/normal wrap-break-word text-grey-600">
                {@submission_info.error}
              </p>
            </details>
          </div>
        <% true -> %>
          <div class="flex flex-wrap items-center gap-3">
            <h1 class="text-2xl/tight font-medium">{gettext("Invoice issued")}</h1>
            <.badge :if={@invoice.ksef_exemption} id="outside-ksef-badge" tone="sales">
              {gettext("Issued outside KSeF")}
            </.badge>
          </div>
      <% end %>

      <div class="flex items-center justify-between">
        <div class="flex items-center gap-4">
          <%= cond do %>
            <% SubmissionInfo.failed?(@submission_info) or not is_nil(@invoice.ksef_exemption) -> %>
            <% not can_edit?(@invoice, @can_correct?) -> %>
            <% SubmissionInfo.edit_unavailable?(@invoice, @submission_info) -> %>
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
                <FirmowidUI.Components.Button.button
                  id="edit-invoice-button"
                  type="button"
                  variant="tertiary"
                  size="small"
                  disabled
                  aria-describedby="edit-invoice-button-description"
                >
                  <Lucideicons.pencil /> {gettext("Edit")}
                </FirmowidUI.Components.Button.button>
              </span>
              <span id="edit-invoice-button-description" class="sr-only">
                {SubmissionInfo.edit_unavailable_reason(@invoice, @submission_info)}
              </span>
            <% SalesInvoice.standalone_correction?(@invoice) or not is_nil(@invoice.margin_scheme) -> %>
            <% true -> %>
              <.link
                navigate={Navigation.sales_invoice_edit_path(@invoice, @return_to)}
                kind="button"
                variant="tertiary"
                size="small"
              >
                <Lucideicons.pencil /> {gettext("Edit")}
              </.link>
          <% end %>
          <.link
            kind="button"
            variant="tertiary"
            size="small"
            redirect={Navigation.sales_invoice_pdf_download_path(@invoice, true)}
            download
          >
            <Lucideicons.download /> {gettext("Download")}
          </.link>
        </div>

        <div class="flex items-center gap-4">
          <.link
            kind="unstyled"
            navigate={Navigation.sales_invoice_show_path(@invoice, @return_to)}
            class="text-sm text-grey-600 hover:text-grey-900"
          >
            {gettext("Go to the invoice")}
          </.link>
          <%!-- After a failure the one solid action is the way out of it. --%>
          <.link
            :if={not SubmissionInfo.failed?(@submission_info)}
            navigate={Navigation.sales_invoice_creator_path()}
            kind="button"
            variant="primary"
            accent="teal"
          >
            {gettext("Issue another")}
          </.link>
          <FirmowidUI.Components.Button.button
            :if={
              SubmissionInfo.failed?(@submission_info) and SubmissionInfo.awaiting_ksef?(@invoice) and
                @can_resend?
            }
            id="resend-to-ksef"
            type="button"
            variant="special"
            size="small"
            phx-click="resend_to_ksef"
          >
            {gettext("Send to KSeF again")}
          </FirmowidUI.Components.Button.button>
          <.link
            :if={
              returned_to_draft?(@invoice, @submission_info) and can_edit?(@invoice, @can_correct?)
            }
            navigate={Navigation.sales_invoice_edit_path(@invoice, @return_to)}
            kind="button"
            variant="special"
            size="small"
          >
            <Lucideicons.pencil /> {gettext("Correct and issue again")}
          </.link>
        </div>
      </div>
      <div class="mt-4 grid grid-cols-[1fr_650px_1fr] items-start justify-center gap-8">
        <% list_width = 224 %>
        <% template_width = 595 %>
        <% template_height = 842 %>
        <% scale = list_width / template_width %>

        <div :if={@previous_invoices != []} class="space-y-6" style={"width: #{list_width}px;"}>
          <div
            :for={previous_invoice <- @previous_invoices}
            class="space-y-2"
          >
            <p class="pl-1 text-sm/tight text-grey-700">
              {previous_invoice.invoice_number}
            </p>
            <div
              class="overflow-hidden rounded-lg border border-grey-200 bg-white shadow-sm"
              style={"width: #{template_width * scale}px; height: #{template_height * scale}px;"}
            >
              <div class="origin-top-left" style={"transform: scale(#{scale})"}>
                <FirmowidUI.Invoicing.Components.SalesInvoice.sales_invoice
                  sales_invoice={previous_invoice}
                  show_vat={@current_org.is_vat_payer}
                  firmowid_branding={Invoicing.firmowid_branding?(@current_org)}
                  reference_invoice={previous_invoice.reference_invoice}
                  logo_url={@logo_url}
                />
              </div>
            </div>
          </div>
        </div>

        <div class="relative col-start-2">
          <%!-- Success state - behind invoice (z-0) --%>
          <div
            :if={SubmissionInfo.submitted?(@submission_info)}
            class="absolute inset-0 z-0 flex items-center justify-center"
          >
            <div class="text-center">
              <Lucideicons.circle_check class="mx-auto size-24 text-moss-700" />
              <p class="mt-4 text-xl font-medium text-grey-700">
                {gettext("Sent to KSeF!")}
              </p>
            </div>
          </div>

          <%!-- Invoice preview - above success (z-10) --%>
          <div
            id="invoice-preview"
            phx-hook="PaperPlane"
            class="relative z-10"
          >
            <div class="w-full max-w-[650px] overflow-hidden rounded-lg border border-grey-200 bg-white shadow-sm">
              <FirmowidUI.Invoicing.Components.SalesInvoice.sales_invoice
                sales_invoice={@invoice}
                show_vat={@current_org.is_vat_payer}
                firmowid_branding={Invoicing.firmowid_branding?(@current_org)}
                reference_invoice={@invoice.reference_invoice}
                logo_url={@logo_url}
              />
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  @impl true
  def handle_event("resend_to_ksef", _params, socket) do
    scope = socket.assigns.ash_scope

    case SalesInvoice.resend_to_ksef(socket.assigns.invoice, scope: scope) do
      {:ok, _invoice} ->
        # The page may already follow the statuses since the invoice was issued.
        Ksef.unsubscribe_ksef_status(scope.tenant)
        Ksef.subscribe_ksef_status(scope.tenant)
        invoice = load_invoice!(socket.assigns.invoice.id, scope)

        {:noreply,
         socket
         |> assign(:invoice, invoice)
         |> assign(:submission_info, SubmissionInfo.for_invoice(invoice))}

      {:error, %Ash.Error.Invalid{errors: [%{message: message} = error | _rest]}}
      when is_binary(message) ->
        {:noreply, put_flash(socket, :error, Inputs.translate_error({message, Map.get(error, :vars, [])}))}

      # Sent or locked meanwhile, e.g. from another tab: the page shows its state now.
      {:error, _error} ->
        invoice = load_invoice!(socket.assigns.invoice.id, scope)

        {:noreply,
         socket
         |> assign(:invoice, invoice)
         |> assign(:submission_info, SubmissionInfo.for_invoice(invoice))}
    end
  end

  @impl true
  def handle_info({:ksef_invoice_status, %{invoice_id: invoice_id}}, socket)
      when socket.assigns.invoice.id != invoice_id do
    {:noreply, socket}
  end

  def handle_info({:ksef_invoice_status, %{invoice_id: invoice_id, status: :failed}}, socket) do
    # The worker may have already deleted a failed unsent correction.
    # If the invoice is gone, redirect back to the original invoice edit page.
    case SalesInvoice.by_id(invoice_id, load: @invoice_loads, scope: socket.assigns.ash_scope) do
      {:ok, invoice} ->
        handle_existing_invoice_status(socket, invoice, :failed)

      {:error, _} ->
        # Correction was deleted by the worker — redirect to original invoice
        corrected_invoice_id = socket.assigns.invoice.corrected_invoice_id

        {:noreply,
         socket
         |> put_flash(:error, Ksef.failed_correction_deleted_message())
         |> push_navigate(to: Navigation.sales_invoice_edit_path(corrected_invoice_id, socket.assigns.return_to))}
    end
  end

  def handle_info({:ksef_invoice_status, %{invoice_id: invoice_id, status: status}}, socket) do
    invoice = load_invoice!(invoice_id, socket.assigns.ash_scope)

    handle_existing_invoice_status(socket, invoice, status)
  end

  defp handle_existing_invoice_status(socket, invoice, status) do
    submission_info = SubmissionInfo.for_invoice(invoice)

    {previous_invoices, invoice} = get_previous_invoices(invoice, socket.assigns.ash_scope)

    socket =
      socket
      |> assign(:submission_info, submission_info)
      |> assign(:invoice, invoice)
      |> assign(:previous_invoices, previous_invoices)

    socket =
      if status == :submitted do
        push_event(socket, "paper-plane-fly", %{})
      else
        socket
      end

    {:noreply, socket}
  end

  # A correction of an invoice issued outside KSeF has no invoice in Firmowid to chain itself to.
  defp get_previous_invoices(%{ksef_invoice_kind: kind, corrected_invoice_id: nil} = invoice, _scope)
       when is_correction_kind(kind), do: {[], %{invoice | reference_invoice: nil}}

  defp get_previous_invoices(%{ksef_invoice_kind: kind} = invoice, scope) when is_correction_kind(kind) do
    # Re-fetch corrected invoice to ensure all attributes are loaded,
    # then annotate corrections directly (avoids Ash.load! re-fetch issue).
    # Use the FK attribute — :corrected_invoice may be NotLoaded on sparse reloads.
    original_invoice =
      invoice.corrected_invoice_id
      |> SalesInvoice.by_id!(
        scope: scope,
        load: [
          :net_value,
          :vat_value,
          :gross_value,
          :amount,
          sales_invoice_items: [:net_value, :vat_value, :gross_value],
          corrections: [
            :net_value,
            :vat_value,
            :gross_value,
            :amount,
            sales_invoice_items: [:net_value, :vat_value, :gross_value]
          ]
        ]
      )
      |> then(fn inv -> %{inv | corrections: SalesInvoiceChain.annotate(inv)} end)

    previous_invoices =
      original_invoice.corrections
      |> Enum.take_while(&(&1.id != invoice.id))
      |> List.insert_at(0, original_invoice)
      |> Enum.reverse()

    invoice =
      case Enum.find(original_invoice.corrections, &(&1.id == invoice.id)) do
        nil ->
          raise "Correction invoice not found"

        # preserve preloaded fields
        found_invoice ->
          %{
            invoice
            | reference_invoice: Map.get(found_invoice, :reference_invoice),
              corrected_invoice: Map.get(found_invoice, :corrected_invoice)
          }
      end

    {previous_invoices, invoice}
  end

  defp get_previous_invoices(invoice, _scope), do: {[], invoice}

  # An issued invoice is edited through a correction, which not every role issues (see `Edit`).
  defp can_edit?(invoice, can_correct?), do: is_nil(invoice.invoice_number) or can_correct?

  defp load_invoice!(id, scope), do: SalesInvoice.by_id!(id, load: @invoice_loads, scope: scope)

  # KSeF rejected an invoice issued online: it is an unnumbered draft again.
  defp returned_to_draft?(invoice, submission_info),
    do: SubmissionInfo.failed?(submission_info) and not SubmissionInfo.awaiting_ksef?(invoice)
end
