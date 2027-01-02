defmodule FirmowidWeb.Invoicing.SalesInvoices.Views.Edit do
  @moduledoc """
  LiveView for editing sales invoices with live PDF preview.

  Shows the original invoice and a live preview of changes being made.
  For non-draft invoices, edits create a correction invoice (faktura korygujaca).

  Uses AshPhoenix.Form for form building and validation:
  - Drafts → `AshPhoenix.Form.for_update(invoice, :revise)`, issued through `:finalize`
  - Issued invoices, including ones issued outside KSeF → `AshPhoenix.Form.for_create(SalesInvoice, :correct)`
  """
  use FirmowidWeb, :live_view

  import Firmowid.Invoicing.SalesInvoice, only: [is_correction_kind: 1]
  import FirmowidUI.Components.Button
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.SearchableSelect

  alias Firmowid.Core
  alias Firmowid.ErrorKind
  alias Firmowid.Finances
  alias Firmowid.Finances.Requisition
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.FailureReporter
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.Services.CorrectionReason
  alias Firmowid.Invoicing.Types.SettlementEntryInput
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Obligation
  alias Firmowid.Ksef.SubmissionInfo
  alias Firmowid.Ksef.VatRate
  alias Firmowid.LocalDate
  alias Firmowid.Taxes.VatExemptionLimit
  alias FirmowidWeb.Infrastructure.Utilities.PosthogBusinessEvents
  alias FirmowidWeb.Invoicing.FormHelpers
  alias FirmowidWeb.Invoicing.SalesInvoices.Components.InvoiceItems
  alias FirmowidWeb.Invoicing.SalesInvoices.Components.InvoiceParties
  alias FirmowidWeb.Invoicing.SalesInvoices.Components.InvoicePayment
  alias FirmowidWeb.Invoicing.SalesInvoices.Components.InvoiceReview
  alias FirmowidWeb.Invoicing.SalesInvoices.Components.OutsideKsefConfirmation
  alias FirmowidWeb.Invoicing.SalesInvoices.Utilities.PaymentDateSuggestions
  alias FirmowidWeb.Invoicing.SalesInvoices.Views.Creator
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias FirmowidWeb.Invoicing.Utilities.PriceInput

  require Logger

  embed_templates "edit_form.html"

  @impl true
  def render(assigns) do
    ~H"""
    <div id="invoice-edit-session" phx-hook="ConfirmLeave">
      <%= if @step == :review do %>
        {draft_review(assigns)}
      <% else %>
        {edit_form(assigns)}
      <% end %>
    </div>
    """
  end

  defp draft_review(assigns) do
    ~H"""
    <InvoiceReview.invoice_review
      invoice={@preview_invoice}
      preview_invoice={@preview_invoice}
      invoice_number={@form[:invoice_number].value || ""}
      invoice_warnings={@invoice_warnings}
      invoice_number_errors={Keyword.get_values(@form.errors, :invoice_number)}
      series_suggestions={@series_suggestions}
      organization={@organization}
      logo_url={@logo_url}
      counterparty_check={@counterparty_check}
      exemption_limit={@exemption_limit}
      company_settings?={@current_user.member.role == :admin}
      should_send_emails={@preview_invoice.should_send_emails}
      ksef_connected?={@ksef_connected?}
      third_parties={@preview_invoice.third_parties}
    >
      <:back>
        <.back
          id="back-to-edit"
          phx-click="back_to_edit"
          class="absolute inset-s-[calc(-68px-1.5rem)] inset-bs-[-2.5px]"
        />
      </:back>
      <:header>
        <Creator.render_header invoice={@invoice} step={4} title={gettext("Invoice preview")} />
      </:header>
    </InvoiceReview.invoice_review>
    """
  end

  @impl true
  def mount(%{"id" => id} = params, _session, socket) do
    scope = socket.assigns.ash_scope
    return_to = Navigation.return_to_path(params["powrot_do"])

    invoice =
      case SalesInvoice.by_id(id,
             load: [
               :net_value,
               :vat_value,
               :gross_value,
               :amount,
               :is_editable,
               :is_paid_on_issue,
               :payment_date,
               :buyer_id_type,
               :reference_invoice,
               :pro_forma,
               :settlement_entries,
               :third_parties,
               sales_invoice_items: [:net_value, :vat_value, :gross_value],
               corrections: [:amount, sales_invoice_items: [:net_value, :vat_value, :gross_value]],
               corrected_invoice: [
                 :sales_invoice_items,
                 :third_parties,
                 corrections: :sales_invoice_items
               ],
               latest_correction: [
                 :amount,
                 sales_invoice_items: [:net_value, :vat_value, :gross_value]
               ]
             ],
             scope: scope
           ) do
        {:ok, inv} -> inv
        {:error, _} -> nil
      end

    cond do
      is_nil(invoice) ->
        {:ok,
         socket
         |> put_flash(:error, gettext("Invoice not found."))
         |> push_navigate(to: Navigation.sales_invoice_creator_path())}

      SubmissionInfo.editing_blocked?(invoice, SubmissionInfo.for_invoice(invoice)) ->
        {:ok,
         socket
         |> put_flash(
           :error,
           gettext("This invoice cannot be edited — it is locked while being sent to KSeF.")
         )
         |> push_navigate(to: Navigation.sales_invoice_show_path(invoice, return_to))}

      not invoice.is_editable ->
        {:ok,
         socket
         |> put_flash(:error, not_editable_message(invoice))
         |> push_navigate(to: Navigation.sales_invoice_show_path(invoice, return_to))}

      # An issued invoice is edited through a correction, which the sales invoicing role does not issue.
      not is_nil(invoice.invoice_number) and not Ash.can?({SalesInvoice, :correct}, scope) ->
        {:ok,
         socket
         |> put_flash(:error, gettext("You cannot issue correction invoices."))
         |> push_navigate(to: Navigation.sales_invoice_show_path(invoice, return_to))}

      true ->
        {:ok, mount_editable_invoice(socket, invoice, return_to)}
    end
  end

  defp mount_editable_invoice(socket, invoice, return_to) do
    scope = socket.assigns.ash_scope
    organization = Core.get_organization!(scope.tenant, scope: scope)
    bank_accounts = Finances.list_bank_accounts!(scope: scope)

    logo_url = Invoicing.get_logo_url(invoice.organization_id, scope: scope)

    reference_invoice = load_reference_invoice(invoice, scope)

    {ash_form, corrected_items} = build_ash_form(invoice, socket.assigns.ash_scope)
    counterparty_id = AshPhoenix.Form.value(ash_form, :counterparty_id) || invoice.counterparty_id
    counterparty_check = InvoiceReview.counterparty_check(counterparty_id, scope)

    socket =
      socket
      |> assign(:step, :edit)
      |> assign(:page_title, gettext("Edit invoice"))
      |> assign(:country_options, Firmowid.Invoicing.CountryCodes.country_options())
      |> assign(:invoice, invoice)
      |> assign(:show_vat, show_vat?(organization, invoice, reference_invoice))
      |> assign(:return_to, return_to)
      |> assign(:logo_url, logo_url)
      |> assign(:organization, organization)
      |> assign(:reference_invoice, reference_invoice)
      |> assign(:corrected_items, corrected_items)
      |> assign(:corrected_parties, corrected_parties(invoice, scope))
      |> assign(:correction_reason_touched, false)
      |> assign(:last_auto_reason, "")
      |> assign(:counterparty_check, counterparty_check)
      |> assign(:item_price_input_modes, %{})
      |> assign(:gross_item_price_inputs, %{})
      |> assign(:focused_item_price_input_index, nil)
      |> assign(:item_suggestions, InvoiceItems.item_suggestions(scope, counterparty_id))
      |> assign(
        :settlement_suggestions,
        InvoiceItems.settlement_suggestions(scope, counterparty_id)
      )
      |> assign_form_with_preview(ash_form)
      |> assign(:bank_accounts, bank_accounts)
      |> assign(:can_connect_account?, Ash.can?({Requisition, :create_requisition}, scope))
      |> assign(
        :selected_bank_account,
        InvoicePayment.find_selected_bank_account(
          bank_accounts,
          invoice.seller_account_number,
          invoice.currency
        )
      )
      |> assign(
        :counterparties,
        Invoicing.list_counterparties!(%{status: :active}, scope: socket.assigns.ash_scope)
      )
      |> assign(:ksef_connected?, Ksef.connected?(socket.assigns.ash_scope))

    if connected?(socket) do
      event =
        if is_nil(invoice.invoice_number),
          do: :sales_invoice_edit_opened,
          else: :sales_invoice_correction_opened

      PosthogBusinessEvents.capture(socket, event)
    else
      socket
    end
  end

  # A new invoice follows the seller's VAT status, while a correction restates the corrected
  # invoice's taxation: it shows VAT whenever the correction or the corrected invoice carries a
  # rate other than `zw`.
  defp show_vat?(organization, %{invoice_number: nil}, _reference_invoice), do: organization.is_vat_payer

  defp show_vat?(organization, invoice, reference_invoice) do
    organization.is_vat_payer or not_exempt?(invoice) or not_exempt?(reference_invoice)
  end

  defp not_exempt?(%{sales_invoice_items: items}) when is_list(items) do
    Enum.any?(items, &(&1.vat_rate != "zw"))
  end

  defp not_exempt?(_invoice), do: false

  # The third parties a correction keeps: those of the corrected invoice as it stands after its
  # latest correction. A draft is not a correction.
  defp corrected_parties(%{invoice_number: nil}, _scope), do: []

  defp corrected_parties(invoice, scope) do
    corrected =
      Ash.load!(
        invoice.corrected_invoice || invoice,
        [:third_parties, latest_correction: [:third_parties]],
        scope: scope
      )

    (corrected.latest_correction || corrected).third_parties
  end

  defp load_reference_invoice(%{ksef_invoice_kind: kind, reference_invoice: ref}, scope) when is_correction_kind(kind) do
    case ref do
      %SalesInvoice{id: id} ->
        SalesInvoice.by_id!(id,
          load: [
            :net_value,
            :vat_value,
            :gross_value,
            :amount,
            sales_invoice_items: [:net_value, :vat_value, :gross_value]
          ],
          scope: scope
        )

      _ ->
        nil
    end
  end

  defp load_reference_invoice(_invoice, _scope), do: nil

  # Build AshPhoenix.Form for edit — dispatches based on invoice state. A correction also returns
  # the corrected state's lines, whose amounts the lines repeating them keep.
  defp build_ash_form(invoice, scope) do
    if is_nil(invoice.invoice_number) do
      {build_update_form(invoice, scope), []}
    else
      build_correction_form(invoice, scope)
    end
  end

  # Draft → AshPhoenix.Form.for_update with nested items
  defp build_update_form(invoice, scope) do
    invoice
    |> AshPhoenix.Form.for_update(:revise,
      scope: scope,
      forms: [
        sales_invoice_items: [
          type: :list,
          resource: SalesInvoiceItem,
          create_action: :create,
          update_action: :update,
          data: invoice.sales_invoice_items || []
        ],
        # Typed like the creator's rows; :revise replaces the saved entries with the submitted ones.
        settlement_entries: [
          type: :list,
          resource: SettlementEntryInput,
          create_action: :create
        ]
      ]
    )
    |> then(fn form ->
      Enum.reduce(invoice.settlement_entries, form, fn entry, form ->
        AshPhoenix.Form.add_form(form, :settlement_entries,
          params: %{"kind" => entry.kind, "amount" => entry.amount, "reason" => entry.reason}
        )
      end)
    end)
  end

  # Issued invoice → AshPhoenix.Form.for_create with :correct
  defp build_correction_form(invoice, scope) do
    # For corrections of corrections, use the original (root) invoice
    original_invoice =
      if invoice.ksef_invoice_kind == :kor, do: invoice.corrected_invoice, else: invoice

    # Bare :effective_snapshot leaves attributes as %Ash.NotLoaded{}; reload them.
    original_invoice = Ash.load!(original_invoice, [:effective_snapshot], scope: scope)

    latest =
      Ash.load!(
        original_invoice.effective_snapshot,
        [
          :currency,
          :sale_date,
          :due_date,
          :payment_method,
          :payment_description,
          :split_payment,
          :seller_account_number,
          :seller_nip,
          :seller_display_name,
          :seller_address,
          :buyer_type,
          :buyer_id,
          :buyer_full_name,
          :buyer_given_name,
          :buyer_surname,
          :buyer_pesel,
          :buyer_display_name,
          :buyer_address,
          :buyer_country,
          :buyer_address_country,
          :counterparty_id,
          :should_send_emails,
          :buyer_email,
          :buyer_phone,
          :buyer_description,
          :is_reverse_charge,
          :is_cash_account,
          :related_parties,
          :receipt_invoice,
          :vat_exemption_type,
          :vat_exemption_basis,
          sales_invoice_items: [:net_value, :vat_value, :gross_value]
        ],
        scope: scope
      )

    # Pre-populate form params from the latest snapshot
    params = correction_params(original_invoice, latest, scope)

    form =
      AshPhoenix.Form.for_create(SalesInvoice, :correct,
        scope: scope,
        params: params,
        forms: [
          sales_invoice_items: [
            type: :list,
            resource: SalesInvoiceItem,
            create_action: :create
          ]
        ]
      )

    {form, Enum.sort_by(latest.sales_invoice_items, & &1.index)}
  end

  # What a correction form starts with: the latest state of the invoice it corrects, except for
  # the reason and the settlement period, which the person issuing the correction states.
  defp correction_params(original_invoice, latest, scope) do
    maybe_put_exemption_params(
      %{
        "original_invoice_id" => original_invoice.id,
        "issue_date" => Date.to_iso8601(LocalDate.today()),
        "invoice_number" => SalesInvoice.get_next_number!(LocalDate.today(), "FK", nil, nil, scope: scope),
        "ksef_invoice_kind" => "kor",
        "sale_date" => if(latest.sale_date, do: Date.to_iso8601(latest.sale_date)),
        "due_date" => if(latest.due_date, do: Date.to_iso8601(latest.due_date)),
        "payment_method" => to_string(latest.payment_method),
        "payment_description" => latest.payment_description,
        "split_payment" => to_string(latest.split_payment || false),
        "currency" => latest.currency,
        "seller_account_number" => latest.seller_account_number,
        "seller_nip" => latest.seller_nip,
        "seller_display_name" => latest.seller_display_name,
        "seller_address" => latest.seller_address,
        "correction_reason" => "",
        "buyer_type" => to_string(latest.buyer_type),
        "buyer_id" => latest.buyer_id,
        "buyer_full_name" => latest.buyer_full_name,
        "buyer_given_name" => latest.buyer_given_name,
        "buyer_surname" => latest.buyer_surname,
        "buyer_pesel" => latest.buyer_pesel,
        "buyer_display_name" => latest.buyer_display_name,
        "buyer_address" => latest.buyer_address,
        "buyer_country" => latest.buyer_country,
        "buyer_address_country" => latest.buyer_address_country,
        "buyer_email" => latest.buyer_email,
        "buyer_phone" => latest.buyer_phone,
        "buyer_description" => latest.buyer_description,
        "should_send_emails" => to_string(latest.should_send_emails || false),
        "is_reverse_charge" => to_string(latest.is_reverse_charge || false),
        "is_cash_account" => to_string(latest.is_cash_account || false),
        "related_parties" => to_string(latest.related_parties || false),
        "receipt_invoice" => to_string(latest.receipt_invoice || false),
        "sales_invoice_items" => correction_item_params(latest.sales_invoice_items)
      },
      latest
    )
  end

  # A correction restates the corrected invoice's lines; the form keeps them in their order.
  defp correction_item_params(items) do
    items
    |> Enum.sort_by(& &1.index)
    |> Enum.with_index()
    |> Map.new(fn {item, idx} ->
      {to_string(idx),
       %{
         "index" => to_string(item.index),
         "name" => item.name,
         "quantity" => to_string(item.quantity),
         "unit" => item.unit,
         "unit_price" => to_string(item.unit_price),
         "discount" => if(item.discount, do: to_string(item.discount)),
         "vat_rate" => item.vat_rate,
         "gtu" => item.gtu,
         "annex_15" => to_string(item.annex_15)
       }}
    end)
  end

  # Seed exemption only when the latest snapshot already has values.
  defp maybe_put_exemption_params(params, latest) do
    params
    |> maybe_put_present("vat_exemption_type", latest.vat_exemption_type, &to_string/1)
    |> maybe_put_present("vat_exemption_basis", latest.vat_exemption_basis, & &1)
  end

  defp maybe_put_present(params, _key, nil, _transform), do: params
  defp maybe_put_present(params, _key, "", _transform), do: params

  defp maybe_put_present(params, key, value, transform) do
    Map.put(params, key, transform.(value))
  end

  @impl true
  def handle_event("add_item", _params, socket) do
    source = socket.assigns.form.source

    default_vat_rate =
      if socket.assigns.show_vat do
        VatRate.default_rate(
          AshPhoenix.Form.value(source, :buyer_country),
          AshPhoenix.Form.value(source, :buyer_pesel),
          AshPhoenix.Form.value(source, :buyer_type),
          AshPhoenix.Form.value(source, :buyer_other_tax_id)
        )
      else
        "zw"
      end

    ash_form =
      AshPhoenix.Form.add_form(source, :sales_invoice_items,
        params: %{"vat_rate" => default_vat_rate, "quantity" => "1", "unit" => "szt."}
      )

    {:noreply,
     socket
     |> assign_form_with_preview(ash_form)
     |> push_event("unsaved-changed", %{value: true})}
  end

  def handle_event("add_suggested_item", params, socket) do
    ash_form =
      InvoiceItems.add_suggested_item(socket.assigns.form.source, :sales_invoice_items, params)

    {:noreply,
     socket
     |> assign_form_with_preview(ash_form)
     |> push_event("unsaved-changed", %{value: true})}
  end

  def handle_event("add_settlement_entry", %{"kind" => kind}, socket) when kind in ["charge", "deduction"] do
    ash_form =
      AshPhoenix.Form.add_form(socket.assigns.form.source, :settlement_entries, params: %{"kind" => kind})

    {:noreply,
     socket
     |> assign_form_with_preview(ash_form)
     |> push_event("unsaved-changed", %{value: true})}
  end

  def handle_event("add_suggested_settlement_entry", params, socket) do
    ash_form =
      InvoiceItems.add_suggested_settlement_entry(
        socket.assigns.form.source,
        :settlement_entries,
        params
      )

    {:noreply,
     socket
     |> assign_form_with_preview(ash_form)
     |> push_event("unsaved-changed", %{value: true})}
  end

  def handle_event("remove_settlement_entry", %{"path" => path}, socket) do
    ash_form = AshPhoenix.Form.remove_form(socket.assigns.form.source, path)

    {:noreply,
     socket
     |> assign_form_with_preview(ash_form)
     |> push_event("unsaved-changed", %{value: true})}
  end

  def handle_event("validate", params, socket) do
    form_params = params["form"] || %{}

    gross_item_price_inputs =
      PriceInput.update_gross_value_inputs(
        socket.assigns.gross_item_price_inputs,
        form_params,
        :sales_invoice_items,
        params["_target"]
      )

    form_params =
      form_params |> normalize_price_input_params(params["_target"]) |> keep_party_emails(socket)

    socket = detect_correction_reason_touched(form_params, socket)

    ash_form = AshPhoenix.Form.validate(socket.assigns.form.source, form_params)

    socket =
      socket
      |> assign_form_with_preview(ash_form)
      |> assign(:gross_item_price_inputs, gross_item_price_inputs)
      |> push_event("unsaved-changed", %{value: true})

    {:noreply, socket}
  end

  def handle_event("set_price_input_mode", %{"index" => index, "mode" => mode}, socket) do
    item_price_input_modes =
      PriceInput.put_price_input_mode(socket.assigns.item_price_input_modes, index, mode)

    {:noreply,
     socket
     |> assign(:item_price_input_modes, item_price_input_modes)
     |> assign(:focused_item_price_input_index, PriceInput.price_input_focus_index(index))}
  end

  def handle_event("suggest_payment_date", %{"field" => field, "suggestion" => suggestion}, socket) do
    with target when not is_nil(target) <- PaymentDateSuggestions.parse_target(field),
         suggestion_key when not is_nil(suggestion_key) <-
           PaymentDateSuggestions.parse_suggestion(suggestion) do
      issue_date = current_issue_date(socket)
      current_params = socket.assigns.form.source.params || %{}

      updated_params =
        PaymentDateSuggestions.apply_suggestion(
          current_params,
          target,
          suggestion_key,
          issue_date,
          LocalDate.today()
        )

      ash_form = AshPhoenix.Form.validate(socket.assigns.form.source, updated_params)

      {:noreply, assign_form_with_preview(socket, ash_form)}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("cancel_edit", _params, socket) do
    socket =
      socket
      |> push_event("unsaved-changed", %{value: false})
      |> push_navigate(to: Navigation.sales_invoice_show_path(socket.assigns.invoice, socket.assigns.return_to))

    {:noreply, socket}
  end

  # A correction cannot change the buyer's tax identity or country, so fixing one means
  # cancelling this invoice and issuing a new one with a copy of it.
  def handle_event("cancel_and_reissue", _params, socket) do
    invoice = socket.assigns.invoice

    root =
      if invoice.ksef_invoice_kind == :kor,
        do: invoice.corrected_invoice || invoice,
        else: invoice

    {:noreply,
     socket
     |> push_event("unsaved-changed", %{value: false})
     |> push_navigate(to: Navigation.sales_invoice_cancel_and_reissue_path(root, socket.assigns.return_to))}
  end

  def handle_event("select_bank_account", %{"account_id" => account_id}, socket) do
    selected_account = Enum.find(socket.assigns.bank_accounts, &(&1.id == account_id))

    current_params = socket.assigns.form.source.params || %{}

    updated_params =
      if selected_account do
        Map.put(current_params, "seller_account_number", selected_account.iban)
      else
        Map.put(current_params, "seller_account_number", nil)
      end

    ash_form = AshPhoenix.Form.validate(socket.assigns.form.source, updated_params)

    {:noreply,
     socket
     |> assign(:selected_bank_account, selected_account)
     |> assign_form_with_preview(ash_form)}
  end

  def handle_event("save_as_draft", _params, socket) do
    # Only drafts reach this form unnumbered; an issued invoice is edited through a correction.
    if is_nil(socket.assigns.invoice.invoice_number) do
      params = socket.assigns.form.source.params || %{}

      case AshPhoenix.Form.submit(socket.assigns.form.source, params: params) do
        {:ok, invoice} ->
          {:noreply,
           socket
           |> push_event("unsaved-changed", %{value: false})
           |> put_flash(:success, gettext("The invoice draft was saved."))
           |> push_navigate(to: Navigation.sales_invoice_show_path(invoice, socket.assigns.return_to))}

        {:error, form} ->
          Logger.error("Failed to save draft",
            invoice_id: socket.assigns.invoice.id,
            error_kind: ErrorKind.classify(form.source.errors)
          )

          {:noreply,
           socket
           |> assign_form_with_preview(form)
           |> put_flash(:error, gettext("Could not save the invoice."))}
      end
    else
      {:noreply, put_flash(socket, :error, gettext("A correction cannot be saved as a draft."))}
    end
  end

  # The correction form's button that issues outside KSeF adds `outside_ksef` to the submitted form.
  def handle_event("send_to_ksef", params, socket) do
    if is_nil(socket.assigns.invoice.invoice_number) and socket.assigns.step == :edit do
      prepare_draft_review(params, socket)
    else
      submit_and_send(params, socket, params["outside_ksef"] == "true")
    end
  end

  def handle_event("issue_outside_ksef", params, socket), do: submit_and_send(params, socket, true)

  def handle_event("back_to_edit", _params, socket) do
    {:noreply, assign(socket, :step, :edit)}
  end

  def handle_event("update_invoice_number", %{"invoice_number" => number}, socket) do
    {:noreply, update_review_number(socket, number)}
  end

  def handle_event("select_invoice_series", %{"number" => number}, socket) do
    {:noreply, update_review_number(socket, number)}
  end

  def handle_event("update_notes", %{"invoice_note" => note, "internal_note" => comment}, socket) do
    params =
      Map.merge(socket.assigns.form.source.params, %{
        "invoice_note" => note,
        "internal_note" => comment
      })

    form = AshPhoenix.Form.validate(socket.assigns.form.source, params)
    {:noreply, assign_form_with_preview(socket, form)}
  end

  def handle_event("toggle_should_send_emails", params, socket) do
    value = socket.assigns.counterparty_check.valid and params["should_send_emails"] == "true"
    params = Map.put(socket.assigns.form.source.params, "should_send_emails", value)
    form = AshPhoenix.Form.validate(socket.assigns.form.source, params)
    {:noreply, assign_form_with_preview(socket, form)}
  end

  # Which third parties are e-mailed the invoice, kept in the form like its other fields.
  def handle_event("toggle_party_emails", params, socket) do
    parties =
      InvoiceReview.party_email_choices(socket.assigns.preview_invoice.third_parties, params)

    params = Map.put(socket.assigns.form.source.params, "third_parties", parties)
    form = AshPhoenix.Form.validate(socket.assigns.form.source, params)
    {:noreply, assign_form_with_preview(socket, form)}
  end

  # The review's e-mail choices are no field of the browser's form, whose params replace the
  # form's own.
  defp keep_party_emails(form_params, socket) do
    Map.merge(form_params, Map.take(socket.assigns.form.source.params || %{}, ["third_parties"]))
  end

  defp prepare_draft_review(params, socket) do
    form_params =
      params["form"] || socket.assigns.form.source.params || %{}

    gross_item_price_inputs =
      PriceInput.update_gross_value_inputs(
        socket.assigns.gross_item_price_inputs,
        form_params,
        :sales_invoice_items,
        :all
      )

    socket = assign(socket, :gross_item_price_inputs, gross_item_price_inputs)
    form_params = form_params |> normalize_price_input_params() |> keep_party_emails(socket)
    scope = socket.assigns.ash_scope
    issue_date = LocalDate.today()

    number =
      case form_params["invoice_number"] do
        number when number in [nil, ""] ->
          SalesInvoice.get_next_number!(
            issue_date,
            nil,
            socket.assigns.invoice.id,
            %{buyer_type: socket.assigns.invoice.buyer_type},
            scope: scope
          )

        number ->
          number
      end

    form_params =
      Map.merge(form_params, %{
        "invoice_number" => number,
        "issue_date" => Date.to_iso8601(issue_date)
      })

    form = AshPhoenix.Form.validate(socket.assigns.form.source, form_params, errors: true)

    if form.valid? do
      suggestions =
        Invoicing.get_next_numbers_for_series(issue_date, [scope: scope],
          omit_invoice_id: socket.assigns.invoice.id,
          buyer_type: socket.assigns.invoice.buyer_type
        )

      {:noreply,
       socket
       |> assign(:step, :review)
       |> assign(:series_suggestions, suggestions)
       |> assign_form_with_preview(form)
       |> assign_exemption_limit()
       |> update_review_number(number)}
    else
      {:noreply, assign_form_with_preview(socket, form)}
    end
  end

  defp assign_exemption_limit(%{assigns: assigns} = socket) do
    assign(
      socket,
      :exemption_limit,
      VatExemptionLimit.after_invoice(
        assigns.preview_invoice,
        assigns.organization,
        assigns.ash_scope
      )
    )
  end

  defp update_review_number(socket, number) do
    params = Map.put(socket.assigns.form.source.params, "invoice_number", number)
    form = AshPhoenix.Form.validate(socket.assigns.form.source, params)

    warnings =
      if String.trim(number) == "" do
        []
      else
        SalesInvoice.validate_number!(
          number,
          current_issue_date(socket),
          socket.assigns.invoice.id,
          %{buyer_type: socket.assigns.invoice.buyer_type},
          scope: socket.assigns.ash_scope
        )
      end

    socket
    |> assign_form_with_preview(form)
    |> assign(:invoice_warnings, warnings)
    |> push_event("unsaved-changed", %{value: true})
  end

  defp review_params(params, socket) do
    Map.merge(socket.assigns.form.source.params, Map.take(params, ["invoice_number"]))
  end

  defp submit_and_send(params, socket, outside_ksef?) do
    form_params =
      if socket.assigns.step == :review,
        do: review_params(params, socket),
        else: params["form"] || %{}

    gross_item_price_inputs =
      PriceInput.update_gross_value_inputs(
        socket.assigns.gross_item_price_inputs,
        form_params,
        :sales_invoice_items,
        :all
      )

    socket = assign(socket, :gross_item_price_inputs, gross_item_price_inputs)

    result = submit_invoice(form_params, socket, outside_ksef?)

    handle_submit_result(result, socket)
  end

  defp submit_invoice(form_params, socket, outside_ksef?) do
    invoice = socket.assigns.invoice
    ash_form = socket.assigns.form.source
    form_params = normalize_price_input_params(form_params)

    if is_nil(invoice.invoice_number) do
      issue_draft(invoice, form_params, ash_form, outside_ksef?, socket.assigns.ash_scope)
    else
      form_params =
        Map.merge(form_params, %{
          "original_invoice_id" => original_invoice(invoice).id,
          "outside_ksef" => outside_ksef?
        })

      AshPhoenix.Form.submit(ash_form, params: form_params)
    end
  end

  defp handle_submit_result({:ok, invoice}, socket) do
    {:noreply,
     socket
     |> push_event("unsaved-changed", %{value: false})
     |> push_navigate(to: Navigation.sales_invoice_summary_path(invoice, socket.assigns.return_to))}
  end

  defp handle_submit_result({:error, %AshPhoenix.Form{} = form}, socket) do
    if Enum.any?(form.source.errors, &state_error?/1) do
      operation = if socket.assigns.invoice.invoice_number, do: :correct, else: :finalize

      FailureReporter.report(
        Ash.Error.to_error_class(form.source.errors),
        operation,
        socket.assigns.ash_scope.tenant,
        socket.assigns.invoice.id
      )
    end

    {:noreply,
     socket
     |> assign_form_with_preview(form)
     |> put_flash(:error, form_error_message(form))}
  end

  defp handle_submit_result({:error, error}, socket) do
    FailureReporter.report_unexpected(
      error,
      :finalize,
      socket.assigns.ash_scope.tenant,
      socket.assigns.invoice.id
    )

    {:noreply, put_flash(socket, :error, get_error_message(error))}
  end

  # An imported invoice may state neither the country of the buyer's tax ID nor an address, so a
  # correction that adds one says its country.
  defp address_country_choice?(invoice), do: is_binary(invoice.invoice_number) and is_nil(invoice.buyer_country)

  # As `buyer_display_name_label`, from the fields as typed: the preview may be stale.
  defp buyer_name(form, buyer_type) do
    fields =
      if buyer_type == :company, do: [:buyer_full_name], else: [:buyer_given_name, :buyer_surname]

    case form[:buyer_display_name].value do
      empty when empty in [nil, ""] ->
        fields |> Enum.map_join(" ", &(form[&1].value || "")) |> String.trim()

      display_name ->
        display_name
    end
  end

  # The form has no field to show this one next to.
  defp form_error_message(form) do
    case Enum.find(form.source.errors, &match?(%{field: :outside_ksef}, &1)) do
      nil -> gettext("Correct the errors in the form.")
      error -> translate_error({error.message, Map.get(error, :vars, [])})
    end
  end

  # The view sets original_invoice_id, so its errors come from the state of the corrected
  # invoice, not from what the user typed. Errors other than validation are unexpected.
  defp state_error?(%{class: :invalid, field: :original_invoice_id}), do: true
  defp state_error?(%{class: :invalid}), do: false
  defp state_error?(_error), do: true

  defp issue_draft(invoice, form_params, ash_form, outside_ksef?, scope) do
    if String.trim(form_params["invoice_number"] || "") == "" do
      form =
        ash_form
        |> AshPhoenix.Form.validate(form_params, errors: true)
        |> AshPhoenix.Form.add_error(
          field: :invoice_number,
          message: gettext("Invoice number is required.")
        )

      {:error, form}
    else
      form = AshPhoenix.Form.validate(ash_form, form_params, errors: true)

      if form.valid? do
        input =
          Map.put(
            invoice_input_from_form(form),
            :invoice_number,
            String.trim(form_params["invoice_number"])
          )

        Invoicing.finalize_sales_invoice_draft(
          invoice,
          %{input: input, outside_ksef: outside_ksef?},
          scope: scope,
          context: %{analytics_source: :draft}
        )
      else
        {:error, form}
      end
    end
  end

  defp get_error_message(%Ash.Error.Invalid{errors: [%{message: message} = error | _rest]}) when is_binary(message),
    do: translate_error({message, Map.get(error, :vars, [])})

  defp get_error_message(_), do: gettext("Could not issue the invoice")

  # --- Shared domain preview from form values ---

  defp assign_form_with_preview(socket, ash_form) do
    phoenix_form = to_form(ash_form)
    {preview_invoice, stale?} = build_preview_from_form(ash_form, socket)

    socket
    |> assign(:form, phoenix_form)
    |> assign(:preview_invoice, preview_invoice)
    |> assign(:stale_preview_invoice?, stale?)
    |> assign(:outside_ksef?, correction_outside_ksef?(socket.assigns.invoice, preview_invoice))
    |> maybe_auto_fill_correction_reason()
  end

  defp build_preview_from_form(ash_form, socket) do
    invoice = socket.assigns.invoice
    input = invoice_input_from_form(ash_form)
    scope = socket.assigns.ash_scope

    result =
      if is_nil(invoice.invoice_number) do
        Invoicing.preview_sales_invoice(%{invoice: input, invoice_id: invoice.id}, scope: scope)
      else
        original = original_invoice(invoice)

        # The correction sets its own kind, which the input of a new invoice does not take.
        Invoicing.preview_sales_invoice_correction(
          %{invoice: Map.delete(input, :ksef_invoice_kind), original_invoice_id: original.id},
          scope: scope
        )
      end

    case result do
      {:ok, preview} -> {preview, false}
      {:error, _error} -> {socket.assigns[:preview_invoice] || invoice, true}
    end
  end

  defp invoice_input_from_form(ash_form) do
    fields = Firmowid.Invoicing.Types.InvoiceInput.subtype_constraints()[:fields]

    input =
      fields
      |> Keyword.keys()
      |> List.delete(:sales_invoice_items)
      |> List.delete(:settlement_entries)
      # The form has no field for it: left out, it stays on the draft unless the buyer changes.
      |> List.delete(:buyer_other_tax_id)
      |> Map.new(fn field -> {field, AshPhoenix.Form.value(ash_form, field)} end)
      |> Map.put(:third_parties, third_parties_input(ash_form))

    item_fields = Firmowid.Invoicing.Types.InvoiceItemInput.subtype_constraints()[:fields]

    items =
      ash_form.forms
      |> FormHelpers.access_forms(:sales_invoice_items)
      |> Enum.with_index()
      |> Enum.map(fn {form, index} ->
        item_fields
        |> Keyword.keys()
        |> Map.new(fn field -> {field, AshPhoenix.Form.value(form, field)} end)
        |> Map.put(:index, index)
      end)

    input = Map.put(input, :sales_invoice_items, items)

    # A correction has no settlement entries of its own (its form has no such nested forms).
    case ash_form.forms[:settlement_entries] do
      nil ->
        input

      entry_forms ->
        entries =
          Enum.map(entry_forms, fn form ->
            Map.new([:kind, :amount, :reason], &{&1, AshPhoenix.Form.value(form, &1)})
          end)

        Map.put(input, :settlement_entries, entries)
    end
  end

  # The parties the form was given, as the review's e-mail choices or a correction's copy. Without
  # them the input is null, so a draft keeps its saved parties; the form's value would be the
  # saved records themselves, which are no input.
  defp third_parties_input(ash_form) do
    case Ash.Changeset.fetch_argument(ash_form.source, :third_parties) do
      {:ok, parties} when is_list(parties) -> parties
      _not_given -> nil
    end
  end

  defp form_value_date(ash_form, field) do
    ash_form |> AshPhoenix.Form.value(field) |> parse_date()
  end

  defp current_issue_date(socket) do
    form_value_date(socket.assigns.form.source, :issue_date) ||
      socket.assigns.invoice.issue_date ||
      LocalDate.today()
  end

  # --- Correction reason auto-generation ---

  defp detect_correction_reason_touched(params, socket) do
    if is_nil(socket.assigns.invoice.invoice_number) do
      socket
    else
      user_reason = Map.get(params, "correction_reason", "")
      last_auto = socket.assigns.last_auto_reason

      if user_reason != last_auto and user_reason != "" do
        assign(socket, :correction_reason_touched, true)
      else
        socket
      end
    end
  end

  defp maybe_auto_fill_correction_reason(socket) do
    if is_nil(socket.assigns.invoice.invoice_number) or socket.assigns.correction_reason_touched or
         socket.assigns.stale_preview_invoice? do
      sync_user_reason_to_preview(socket)
    else
      auto_fill_correction_reason(socket)
    end
  end

  defp sync_user_reason_to_preview(socket) do
    preview = socket.assigns[:preview_invoice]
    form_reason = AshPhoenix.Form.value(socket.assigns.form.source, :correction_reason)

    if preview && form_reason do
      assign(socket, :preview_invoice, Map.put(preview, :correction_reason, form_reason))
    else
      socket
    end
  end

  defp auto_fill_correction_reason(socket) do
    reference = socket.assigns[:reference_invoice] || socket.assigns.invoice
    preview = socket.assigns[:preview_invoice]

    auto_reason =
      if preview do
        CorrectionReason.generate(preview, reference)
      else
        ""
      end

    ash_form = socket.assigns.form.source
    current_params = ash_form.params || %{}
    updated_params = Map.put(current_params, "correction_reason", auto_reason)
    updated_form = AshPhoenix.Form.validate(ash_form, updated_params)

    socket
    |> assign(:last_auto_reason, auto_reason)
    |> assign(:preview_invoice, Map.put(preview, :correction_reason, auto_reason))
    |> assign(:form, to_form(updated_form))
  end

  # --- Helpers ---

  # A correction is edited too: the next one corrects the same original.
  defp original_invoice(invoice), do: invoice.corrected_invoice || invoice

  # The review of a draft decides it by itself.
  defp correction_outside_ksef?(%{invoice_number: nil}, _preview), do: false

  defp correction_outside_ksef?(invoice, preview) do
    invoice
    |> original_invoice()
    |> Obligation.of_correction(preview)
    |> Obligation.outside_ksef_allowed?()
  end

  defp parse_date(nil), do: nil
  defp parse_date(""), do: nil
  defp parse_date(%Date{} = d), do: d

  defp parse_date(s) when is_binary(s) do
    case Date.from_iso8601(s) do
      {:ok, d} -> d
      _ -> nil
    end
  end

  defp normalize_price_input_params(params, target \\ :all) do
    indexes = PriceInput.gross_value_indexes(params, :sales_invoice_items, target)

    params
    |> PriceInput.normalize_gross_value_params(:sales_invoice_items, indexes)
    |> InvoiceItems.clear_switched_off_discounts(:sales_invoice_items)
  end

  defp not_editable_message(%SalesInvoice{margin_scheme: scheme}) when not is_nil(scheme) do
    gettext(
      "Firmowid cannot correct an invoice under the VAT margin scheme. Issue the correction where the invoice was issued."
    )
  end

  defp not_editable_message(%SalesInvoice{ksef_invoice_kind: :advance}) do
    gettext("Firmowid cannot edit or correct an advance invoice.")
  end

  defp not_editable_message(%SalesInvoice{ksef_invoice_kind: :settlement}) do
    gettext("Firmowid cannot edit or correct a settlement invoice.")
  end

  defp not_editable_message(%SalesInvoice{ksef_invoice_kind: :kor_advance}) do
    gettext("Firmowid cannot edit or correct a correction of an advance invoice.")
  end

  defp not_editable_message(%SalesInvoice{ksef_invoice_kind: :kor_settlement}) do
    gettext("Firmowid cannot edit or correct a correction of a settlement invoice.")
  end

  defp not_editable_message(%SalesInvoice{ksef_number: nil, ksef_offline_xml: xml}) when is_binary(xml),
    do: SubmissionInfo.awaiting_ksef_message()

  defp not_editable_message(%SalesInvoice{ksef_number: nil, ksef_exemption: nil, ksef_invoice_kind: :kor}),
    do: SubmissionInfo.correction_before_ksef_message()

  defp not_editable_message(%SalesInvoice{ksef_invoice_kind: :vat}) do
    gettext("This invoice cannot be edited — it has corrections. Edit the latest correction.")
  end

  defp not_editable_message(%SalesInvoice{ksef_invoice_kind: :kor}) do
    gettext("This correction cannot be edited — a newer correction exists.")
  end
end
