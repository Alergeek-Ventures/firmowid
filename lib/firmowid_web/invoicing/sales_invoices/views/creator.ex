defmodule FirmowidWeb.Invoicing.SalesInvoices.Views.Creator do
  @moduledoc """
  LiveView for the sales invoice creator wizard.

  Uses `WizardState` for the browser form state, kept in Postgres across deploys,
  `AshPhoenix.Form` for per-step form building and validation, and
  `WizardState.issue` to save that state as a draft or issue it to KSeF.

  The draft itself carries expression calculations (`buyer_id_type`,
  `buyer_display_name_label`) and aggregates (`net_value`, `vat_value`,
  `gross_value`) via its `has_many :items` relationship, so no intermediate
  `SalesInvoice` struct is needed — the loaded draft IS the `@invoice` assign.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.SearchableSelect
  import Phoenix.Component, except: [link: 1]

  alias Ash.Error.Changes.InvalidArgument
  alias Ash.Error.Changes.InvalidAttribute
  alias Ash.Error.Changes.StaleRecord
  alias Firmowid.Core
  alias Firmowid.Core.Nip
  alias Firmowid.Finances
  alias Firmowid.Finances.Requisition
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.FailureReporter
  alias Firmowid.Invoicing.IdentifierNormalization
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.NipApiClient
  alias Firmowid.Invoicing.Services.SalesInvoiceCopy
  alias Firmowid.Invoicing.WizardState
  alias Firmowid.Ksef
  alias Firmowid.LocalDate
  alias Firmowid.Taxes.VatExemptionLimit
  alias FirmowidWeb.Infrastructure.Utilities.PosthogBusinessEvents
  alias FirmowidWeb.Infrastructure.Utilities.QueryParams
  alias FirmowidWeb.Invoicing.Components.RegisterLookup
  alias FirmowidWeb.Invoicing.ProFormas.Components.ProFormaReview
  alias FirmowidWeb.Invoicing.SalesInvoices.Components.InvoiceItems
  alias FirmowidWeb.Invoicing.SalesInvoices.Components.InvoiceParties
  alias FirmowidWeb.Invoicing.SalesInvoices.Components.InvoicePayment
  alias FirmowidWeb.Invoicing.SalesInvoices.Components.InvoiceRepeat
  alias FirmowidWeb.Invoicing.SalesInvoices.Components.InvoiceReview
  alias FirmowidWeb.Invoicing.SalesInvoices.Utilities.CreatorQueryParams
  alias FirmowidWeb.Invoicing.SalesInvoices.Utilities.PaymentDateSuggestions
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias FirmowidWeb.Invoicing.Utilities.PriceInput

  require Ash.Query

  embed_templates "creator_*"

  # Creator steps, the definitions - 1-indexed for display and URL
  @steps %{
    1 => :counterparty,
    2 => :items,
    3 => :payment,
    4 => :preview
  }
  @step_numbers Map.new(@steps, fn {k, v} -> {v, k} end)

  # Convert step name to URL number (1-indexed)
  defp step_to_number(step), do: Map.fetch!(@step_numbers, step)

  # Convert URL number to step name
  defp number_to_step(num) when is_map_key(@steps, num), do: Map.fetch!(@steps, num)
  defp number_to_step(_), do: :counterparty

  # Calculations and aggregates to load on the draft for template rendering
  @draft_loads [
    :buyer_id_type,
    :buyer_display_name_label,
    :net_value,
    :vat_value,
    :gross_value,
    :amount,
    :pro_forma,
    items: [:net_value, :vat_value, :gross_value]
  ]

  @impl true
  def render(%{loading: true} = assigns), do: ~H""
  def render(%{step: :counterparty} = assigns), do: creator_counterparty(assigns)
  def render(%{step: :items} = assigns), do: creator_items(assigns)
  def render(%{step: :payment} = assigns), do: creator_payment(assigns)

  def render(%{step: :preview, invoice: %{ksef_invoice_kind: :pro_forma}} = assigns) do
    ~H"""
    <div class="relative mx-auto my-4 flex w-full max-w-6xl flex-1 flex-col">
      <.back
        patch={creator_draft_url(@creator_draft_id, :payment)}
        class="absolute inset-s-[calc(-68px-1.5rem)] inset-bs-[-2.5px]"
      />
      <div class="px-9">
        <.render_header invoice={@invoice} step={@step_number} title={gettext("Pro forma preview")} />
        <p :if={@preview_error} role="alert" class="mbs-8 text-sm text-brick-600">{@preview_error}</p>
        <ProFormaReview.pro_forma_review
          :if={!@preview_error}
          invoice={@invoice}
          preview_invoice={@preview_invoice}
          invoice_number={@invoice_number}
          invoice_warnings={@invoice_warnings}
          series_suggestions={@series_suggestions}
          organization={@organization}
          logo_url={@logo_url}
          counterparty_check={@counterparty_check}
          should_send_emails={@should_send_emails}
        />
      </div>
    </div>
    """
  end

  def render(%{step: :preview} = assigns), do: creator_preview(assigns)

  @impl true
  def mount(_params, _session, socket) do
    # Load static data that doesn't change during the wizard
    socket =
      socket
      |> assign(:bank_accounts, Finances.list_bank_accounts!(scope: socket.assigns.ash_scope))
      |> assign(
        :can_connect_account?,
        Ash.can?({Requisition, :create_requisition}, socket.assigns.ash_scope)
      )
      |> assign(:last_invoices, recent_invoices(socket.assigns.ash_scope))
      |> assign(:ksef_connected?, Ksef.connected?(socket.assigns.ash_scope))
      |> assign(:open_counterparty_modal, false)
      |> assign(:modal_address_country, nil)
      |> assign(:modal_counterparty, nil)
      |> assign(:buyer_lookup, nil)
      |> assign(:copied_invoice, nil)
      |> assign(:country_options, CountryCodes.country_options())
      |> assign(:page_title, gettext("Invoice wizard"))
      |> assign(
        :can_manage_counterparties,
        can_manage_counterparties?(socket.assigns.current_user)
      )

    socket =
      if connected?(socket),
        do: PosthogBusinessEvents.capture(socket, :sales_invoice_creator_opened),
        else: socket

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    scope = socket.assigns.ash_scope

    case params do
      %{"szkic_kreatora" => creator_draft_id} ->
        handle_existing_draft(socket, scope, creator_draft_id, params)

      %{"skopiuj" => invoice_id} ->
        # Defer to connected socket — same reason as below
        if connected?(socket) do
          create_draft_from_copy(socket, scope, invoice_id, copy_dates(params))
        else
          {:noreply, assign(socket, :loading, true)}
        end

      params ->
        # Defer draft creation until the WebSocket connects — during static
        # render (disconnected), push_patch becomes an HTTP redirect which
        # would create a draft in the dead-render process and then immediately
        # redirect away from it.
        if connected?(socket) do
          create_and_redirect(socket, scope, invoice_kind(params))
        else
          {:noreply, assign(socket, :loading, true)}
        end
    end
  end

  # A copy starts without dates, unless its link names the sale date.
  defp copy_dates(params) do
    case QueryParams.parse_date(params, "data_sprzedazy", nil) do
      nil -> %{}
      sale_date -> %{sale_date: sale_date}
    end
  end

  defp invoice_kind(%{"rodzaj" => "pro-forma"}), do: :pro_forma
  defp invoice_kind(_params), do: :vat

  defp create_and_redirect(socket, scope, invoice_kind) do
    org_id = scope.tenant

    case WizardState.create(%{organization_id: org_id, ksef_invoice_kind: invoice_kind},
           scope: scope
         ) do
      {:ok, draft} ->
        # A restart after a copy starts blank, without the copied counterparty.
        socket = assign(socket, :copied_invoice, nil)

        {:noreply, push_patch(socket, to: creator_draft_url(draft.id, :counterparty), replace: true)}

      {:error, _error} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("You do not have permission to issue sales invoices."))
         |> push_navigate(to: ~p"/fakturowanie")}
    end
  end

  defp create_draft_from_copy(socket, scope, invoice_id, dates) do
    org_id = scope.tenant

    case SalesInvoiceCopy.source(invoice_id, scope) do
      {:error, error} ->
        {:noreply,
         socket
         |> put_flash(:error, copy_error_message(error))
         |> push_patch(to: Navigation.sales_invoice_creator_path(), replace: true)}

      {:ok, base_invoice} ->
        create_and_populate_draft_from_copy(socket, scope, org_id, base_invoice, dates)
    end
  end

  defp copy_error_message(%InvalidArgument{message: message}), do: Gettext.gettext(Firmowid.Gettext, message)

  defp copy_error_message(_error), do: gettext("Invoice not found.")

  defp copy_base_invoice(socket, base_invoice, scope) do
    draft = socket.assigns.draft
    choice = SalesInvoiceCopy.buyer_address_choice(base_invoice)

    case populate_draft_from_invoice(
           draft,
           base_invoice,
           socket.assigns.current_org,
           socket.assigns.bank_accounts,
           scope
         ) do
      {:ok, updated_draft} ->
        invoice = load_draft_with_calcs(updated_draft, scope)

        socket =
          socket
          |> assign(:invoice, invoice)
          |> assign(:draft, updated_draft)
          |> assign(:copied_invoice, copied_invoice(base_invoice, choice))

        {:noreply, push_patch(socket, to: creator_draft_url(draft.id, :counterparty))}

      {:partial, updated_draft, changeset} ->
        invoice = load_draft_with_calcs(updated_draft, scope)

        socket =
          socket
          |> assign(:invoice, invoice)
          |> assign(:draft, updated_draft)
          |> assign(:copied_invoice, nil)

        {:noreply, setup_partial_copy(socket, changeset, draft.id)}

      # Another tab issued or discarded this draft.
      {:error, %{errors: [%StaleRecord{}]}} ->
        {:noreply, restart_wizard(socket)}
    end
  end

  defp create_and_populate_draft_from_copy(socket, scope, org_id, base_invoice, dates) do
    case WizardState.create(%{organization_id: org_id}, scope: scope) do
      {:ok, draft} ->
        choice = SalesInvoiceCopy.buyer_address_choice(base_invoice)

        handle_populate_draft_result(
          socket,
          org_id,
          base_invoice,
          choice,
          populate_draft_from_invoice(
            draft,
            base_invoice,
            socket.assigns.current_org,
            socket.assigns.bank_accounts,
            scope,
            dates
          )
        )

      {:error, _error} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("You do not have permission to issue sales invoices."))
         |> push_navigate(to: ~p"/fakturowanie")}
    end
  end

  defp handle_populate_draft_result(socket, org_id, base_invoice, choice, {:ok, draft}) do
    invoice = load_draft_with_calcs(draft, socket.assigns.ash_scope)

    socket =
      assign(socket,
        invoice: invoice,
        creator_draft_id: draft.id,
        org_id: org_id,
        copied_invoice: copied_invoice(base_invoice, choice)
      )

    {:noreply, push_patch(socket, to: creator_draft_url(draft.id, :counterparty), replace: true)}
  end

  # The counterparty form shows the address, so the choice is not offered.
  defp handle_populate_draft_result(socket, org_id, _base_invoice, _choice, {:partial, draft, changeset}) do
    invoice = load_draft_with_calcs(draft, socket.assigns.ash_scope)
    socket = assign(socket, invoice: invoice, creator_draft_id: draft.id, org_id: org_id)
    {:noreply, setup_partial_copy(socket, changeset, draft.id)}
  end

  # A copy starts at the counterparty step, which shows the copied buyer to confirm or replace.
  defp copied_invoice(base_invoice, address_choice) do
    %{number: base_invoice.invoice_number, address_choice: address_choice}
  end

  # A pro forma being issued stays one, whatever invoice it copies.
  defp copied_kind(%{ksef_invoice_kind: :pro_forma}, _fields), do: :pro_forma
  defp copied_kind(_draft, fields), do: fields.ksef_invoice_kind

  defp populate_draft_from_invoice(draft, base_invoice, organization, bank_accounts, scope, dates \\ %{}) do
    default_bank_account =
      InvoicePayment.find_selected_bank_account(bank_accounts, nil, base_invoice.currency)

    {items, fields} =
      base_invoice |> SalesInvoiceCopy.fields(organization) |> Map.pop!(:sales_invoice_items)

    attrs =
      fields
      |> Map.merge(dates)
      |> Map.merge(%{
        items: items,
        ksef_invoice_kind: copied_kind(draft, fields),
        seller_account_number: if(default_bank_account, do: default_bank_account.iban)
      })

    case WizardState.populate_from_invoice(draft, attrs, scope: scope) do
      {:ok, draft} ->
        # Validate counterparty data — old invoices may have data that no longer passes validation
        form =
          draft
          |> AshPhoenix.Form.for_update(:update_counterparty, scope: scope)
          |> AshPhoenix.Form.validate(
            draft
            |> Map.from_struct()
            |> Map.new(fn {k, v} -> {to_string(k), v} end)
          )

        if form.valid? do
          {:ok, draft}
        else
          {:partial, draft, form}
        end

      {:error, _} = error ->
        error
    end
  end

  defp setup_partial_copy(socket, form, creator_draft_id) do
    socket
    |> assign(:counterparty_form, to_form(form))
    |> assign(:modal_address_country, form.data.buyer_address_country)
    |> assign(:modal_counterparty, %{
      id: form.data.counterparty_id,
      tax_id: form.data.buyer_id,
      pesel: form.data.buyer_pesel
    })
    |> assign(:open_counterparty_modal, true)
    |> LiveToast.put_toast(
      :error,
      gettext("The invoice items were copied, but the counterparty details need fixing — complete the form.")
    )
    |> push_patch(to: creator_draft_url(creator_draft_id, :counterparty), replace: true)
  end

  defp handle_existing_draft(socket, scope, creator_draft_id, params) do
    # If we already have this draft loaded and step hasn't changed,
    # just update step-specific params (tab, search) without refetching
    current_creator_draft_id = socket.assigns[:creator_draft_id]
    current_step = socket.assigns[:step]
    requested_step = parse_step_param(params["krok"])

    if current_creator_draft_id == creator_draft_id and current_step == requested_step do
      {:noreply, maybe_setup_step(socket, requested_step, params)}
    else
      fetch_and_restore_draft(socket, scope, creator_draft_id, params)
    end
  end

  defp fetch_and_restore_draft(socket, scope, creator_draft_id, params) do
    case Invoicing.get_wizard_state(creator_draft_id, scope: scope) do
      {:ok, draft} ->
        restore_draft(socket, scope, draft, params)

      {:error, _} ->
        {:noreply, restart_wizard(socket)}
    end
  end

  defp restart_wizard(socket) do
    socket
    |> put_flash(:info, gettext("The wizard draft was not found, starting over."))
    |> push_patch(to: Navigation.sales_invoice_creator_path(), replace: true)
  end

  defp restore_draft(socket, scope, draft, params) do
    org_id = scope.tenant
    requested_step = parse_step_param(params["krok"])

    # Load items for calculate_max_step and for @invoice assign
    draft = Ash.load!(draft, [:items, :is_payment_complete], scope: scope)
    max_allowed_step = calculate_max_step(draft)

    # Clamp requested step to what's allowed based on data
    step = clamp_step(requested_step, max_allowed_step)

    invoice = load_draft_with_calcs(draft, scope)

    socket =
      socket
      |> assign(:invoice, invoice)
      |> assign(:draft, draft)
      |> assign(:creator_draft_id, draft.id)
      |> assign(:org_id, org_id)
      |> assign(:step, step)
      |> assign(:step_number, step_to_number(step))
      |> maybe_setup_step(step, params)

    # If step was clamped, redirect to correct URL
    socket =
      if step == requested_step do
        socket
      else
        push_patch(socket, to: creator_draft_url(draft.id, step), replace: true)
      end

    {:noreply, socket}
  end

  # Load expression calculations and aggregates on a WizardState so it can
  # serve as the @invoice assign in templates. The loaded draft has:
  #   - :buyer_id_type, :buyer_display_name_label (expression calcs)
  #   - :net_value, :vat_value, :gross_value (sum aggregates over items)
  #   - items with :net_value, :vat_value, :gross_value loaded
  defp load_draft_with_calcs(draft, scope) do
    Ash.load!(draft, @draft_loads, scope: scope)
  end

  # Parse step from URL param (number string) to step name atom
  defp parse_step_param(nil), do: :counterparty

  defp parse_step_param(step) when is_binary(step) do
    case Integer.parse(step) do
      {parsed_step, ""} -> number_to_step(parsed_step)
      _error -> :counterparty
    end
  end

  # Clamp step to max allowed based on draft data
  defp clamp_step(requested_step, max_allowed_step) do
    requested_idx = step_to_number(requested_step)
    max_idx = step_to_number(max_allowed_step)

    if requested_idx <= max_idx do
      requested_step
    else
      max_allowed_step
    end
  end

  defp calculate_max_step(draft) do
    cond do
      draft.is_payment_complete -> :preview
      draft.items != [] -> :payment
      draft.buyer_country -> :items
      true -> :counterparty
    end
  end

  # The parties of the step keep their own state (`InvoiceParties`); the wizard only has the
  # form for a buyer typed by hand.
  defp maybe_setup_step(socket, :counterparty, _params), do: maybe_init_counterparty_form(socket)

  defp maybe_setup_step(socket, :items, _params) do
    draft = socket.assigns.draft
    scope = socket.assigns.ash_scope

    # Ensure items are loaded before building the form — auto?: true
    # detects manage_relationship(:items, ...) and builds nested forms.
    # If items aren't loaded, on_missing: :destroy would wipe all items.
    draft = Ash.load!(draft, [:items], scope: scope)

    organization = Core.get_organization!(socket.assigns.org_id, scope: scope)

    ash_form =
      AshPhoenix.Form.for_update(draft, :update_items, scope: scope, forms: [auto?: true])

    # Ensure at least one empty item row exists
    ash_form =
      if Enum.empty?(Map.get(ash_form.forms, :items, [])) do
        AshPhoenix.Form.add_form(ash_form, [:items])
      else
        ash_form
      end

    initial_params = %{
      "ksef_invoice_kind" => draft.ksef_invoice_kind,
      "currency" => draft.currency,
      "is_reverse_charge" => draft.is_reverse_charge,
      "is_cash_account" =>
        if(is_nil(draft.is_cash_account),
          do: organization.is_cash_account,
          else: draft.is_cash_account
        ),
      "vat_exemption_type" => draft.vat_exemption_type || organization.vat_exemption_type,
      "vat_exemption_basis" => draft.vat_exemption_basis || organization.vat_exemption_basis,
      "items" => initial_item_params(draft.items || []),
      "settlement_entries" =>
        Enum.map(draft.settlement_entries, fn entry ->
          %{"kind" => entry.kind, "amount" => entry.amount, "reason" => entry.reason}
        end)
    }

    ash_form = AshPhoenix.Form.validate(ash_form, initial_params)

    socket
    |> assign(:draft, draft)
    |> assign(:items_form, to_form(ash_form))
    |> assign(:items_field, :items)
    |> assign(:item_suggestions, InvoiceItems.item_suggestions(scope, draft.counterparty_id))
    |> assign(
      :settlement_suggestions,
      InvoiceItems.settlement_suggestions(scope, draft.counterparty_id)
    )
    |> assign_new(:item_price_input_modes, fn -> %{} end)
    |> assign_new(:gross_item_price_inputs, fn -> %{} end)
    |> assign_new(:focused_item_price_input_index, fn -> nil end)
  end

  defp maybe_setup_step(socket, :payment, _params) do
    draft = socket.assigns.draft
    scope = socket.assigns.ash_scope
    actor = socket.assigns.current_user
    bank_accounts = socket.assigns.bank_accounts

    # An IBAN can be shared by accounts in different currencies. Prefer the exact
    # invoice-currency pair and only use the currency default as a fallback.
    selected_bank_account =
      InvoicePayment.find_selected_bank_account(
        bank_accounts,
        draft.seller_account_number,
        draft.currency
      )

    # Dates stay empty until the user enters or picks them; issuing requires both.
    defaults =
      %{
        "payment_method" => draft.payment_method || :transfer,
        "seller_account_number" => draft.seller_account_number || (selected_bank_account && selected_bank_account.iban),
        "repeat_rhythm" => draft.repeat_rhythm,
        "repeat_day" => draft.repeat_day,
        "repeat_moves_month" => draft.repeat_moves_month
      }
      |> maybe_put_date("sale_date", draft.sale_date)
      |> maybe_put_date("due_date", draft.due_date)
      |> maybe_put_date("repeat_until", draft.repeat_until)

    form =
      draft
      |> AshPhoenix.Form.for_update(:update_payment,
        actor: actor,
        scope: scope
      )
      |> AshPhoenix.Form.validate(defaults)
      |> to_form()

    socket
    |> assign(:selected_bank_account, selected_bank_account)
    |> assign(:last_payment_term, last_payment_term(draft, scope))
    |> assign(:payment_form, form)
  end

  defp maybe_setup_step(%{assigns: %{invoice: %{ksef_invoice_kind: :pro_forma}}} = socket, :preview, _params) do
    scope = socket.assigns.ash_scope
    issue_date = LocalDate.today()

    setup_preview(socket, Invoicing.next_pro_forma_number(issue_date, scope: scope),
      series_suggestions: Invoicing.get_next_pro_forma_numbers_for_series(issue_date, scope: scope),
      invoice_warnings: []
    )
  end

  defp maybe_setup_step(socket, :preview, _params) do
    issue_date = LocalDate.today()
    scope = socket.assigns.ash_scope
    actor = socket.assigns.current_user
    buyer_type = socket.assigns.invoice.buyer_type

    # The first one continues the organization's numbering for this kind of buyer.
    [invoice_number | _] =
      series_suggestions =
      Invoicing.get_next_numbers_for_series(issue_date, [scope: scope], buyer_type: buyer_type)

    # Validate initial invoice number
    invoice_warnings =
      number_warnings(String.trim(invoice_number), issue_date, buyer_type, actor, scope)

    setup_preview(socket, invoice_number,
      series_suggestions: series_suggestions,
      invoice_warnings: invoice_warnings
    )
  end

  # The number the document is previewed with, and what the step says about it.
  defp setup_preview(socket, invoice_number, number_assigns) do
    # Organization is presentation context; the shared action builds the invoice preview.
    org_id = socket.assigns.org_id
    organization = Core.get_organization!(org_id, scope: socket.assigns.ash_scope)
    invoice = socket.assigns.invoice
    scope = socket.assigns.ash_scope

    logo_url = Invoicing.get_logo_url(org_id, scope: socket.assigns.ash_scope)

    case WizardState.preview(invoice.id, %{invoice_number: invoice_number}, scope: scope) do
      {:ok, preview_invoice} ->
        counterparty_check = InvoiceReview.counterparty_check(invoice.counterparty_id, scope)

        socket
        |> assign(:organization, organization)
        |> assign(:invoice_number, invoice_number)
        |> assign(:logo_url, logo_url)
        |> assign(:preview_invoice, preview_invoice)
        |> assign(:preview_error, nil)
        |> assign(number_assigns)
        |> assign(:counterparty_check, counterparty_check)
        |> assign(
          :exemption_limit,
          VatExemptionLimit.after_invoice(preview_invoice, organization, scope)
        )
        |> assign_new(:should_send_emails, fn -> false end)
        |> maybe_clear_should_send_emails(counterparty_check)

      # The user sees why the invoice cannot be issued; anything but invalid input is a failure.
      # The static render builds the preview too, so only the connected one reports it.
      {:error, error} ->
        if connected?(socket),
          do: FailureReporter.report_unexpected(error, :preview, scope.tenant)

        socket
        |> assign(:organization, organization)
        |> assign(:preview_invoice, nil)
        |> assign(:preview_error, get_error_message(error))
    end
  end

  defp initial_item_params([]), do: [%{"quantity" => "1"}]

  defp initial_item_params(items) do
    Enum.map(items, fn item ->
      %{
        "name" => item.name,
        "quantity" => item.quantity,
        "unit" => item.unit,
        "unit_price" => item.unit_price,
        "discount" => item.discount,
        "vat_rate" => item.vat_rate
      }
    end)
  end

  # When copying an invoice with invalid counterparty data, the form is pre-filled
  # with the copied data and the modal is set to auto-open. Don't overwrite it.
  defp maybe_init_counterparty_form(%{assigns: %{open_counterparty_modal: true}} = socket) do
    socket
  end

  defp maybe_init_counterparty_form(socket) do
    draft = socket.assigns.draft
    scope = socket.assigns.ash_scope

    form =
      draft
      |> AshPhoenix.Form.for_update(:update_counterparty, scope: scope)
      |> to_form()

    assign(socket, :counterparty_form, form)
  end

  # The modal has no address country: the address typed names it, or else only a copied
  # invoice's stays, never an earlier buyer's.
  defp modal_address_country(%{"buyer_address" => address, "buyer_country" => country}, copied) do
    case CountryCodes.address_country(address, country) do
      nil -> copied
      found -> if found != CountryCodes.normalize(country), do: found
    end
  end

  # The country the address typed in the modal names, when it is not the buyer's country.
  attr :form, Phoenix.HTML.Form, required: true

  defp address_country_note(%{form: form} = assigns) do
    assigns =
      assign(
        assigns,
        :country,
        CountryCodes.other_address_country(form[:buyer_address].value, form[:buyer_country].value)
      )

    ~H"""
    <p :if={@country} id="counterparty-address-country" class="mbs-0.5 text-xs/5 text-grey-600">
      {gettext("Address country: %{country} (recognized from the address)",
        country: "#{CountryCodes.flag(@country)} #{CountryCodes.country_name(@country)}"
      )}
    </p>
    """
  end

  defp reset_counterparty_modal(socket) do
    socket
    |> assign(:open_counterparty_modal, false)
    |> assign(:modal_address_country, nil)
    |> assign(:modal_counterparty, nil)
    |> drop_buyer_lookup()
    |> maybe_init_counterparty_form()
  end

  defp maybe_put_date(params, _key, nil), do: params

  defp maybe_put_date(params, key, %Date{} = date), do: Map.put(params, key, Date.to_iso8601(date))

  # Navigation helpers

  defp creator_draft_url(creator_draft_id, step) when is_atom(step) do
    creator_draft_id
    |> CreatorQueryParams.draft_step_params(step_to_number(step))
    |> Navigation.sales_invoice_creator_path()
  end

  defp normalize_price_input_params(params, items_field, target \\ :all) do
    indexes = PriceInput.gross_value_indexes(params, items_field, target)

    params
    |> PriceInput.normalize_gross_value_params(items_field, indexes)
    |> InvoiceItems.clear_switched_off_discounts(items_field)
  end

  @impl true
  def handle_event("add_item", _params, socket) do
    form =
      socket.assigns.items_form.source
      |> AshPhoenix.Form.add_form(socket.assigns.items_field, params: %{"quantity" => "1"})
      |> to_form()

    {:noreply, assign(socket, :items_form, form)}
  end

  def handle_event("add_suggested_item", params, socket) do
    form =
      socket.assigns.items_form.source
      |> InvoiceItems.add_suggested_item(socket.assigns.items_field, params)
      |> to_form()

    {:noreply, assign(socket, :items_form, form)}
  end

  def handle_event("add_settlement_entry", %{"kind" => kind}, socket) when kind in ["charge", "deduction"] do
    form =
      socket.assigns.items_form.source
      |> AshPhoenix.Form.add_form(:settlement_entries, params: %{"kind" => kind})
      |> to_form()

    {:noreply, assign(socket, :items_form, form)}
  end

  def handle_event("add_suggested_settlement_entry", params, socket) do
    form =
      socket.assigns.items_form.source
      |> InvoiceItems.add_suggested_settlement_entry(:settlement_entries, params)
      |> to_form()

    {:noreply, assign(socket, :items_form, form)}
  end

  def handle_event("remove_settlement_entry", %{"path" => path}, socket) do
    form =
      socket.assigns.items_form.source
      |> AshPhoenix.Form.remove_form(path)
      |> to_form()

    {:noreply, assign(socket, :items_form, form)}
  end

  def handle_event("set_price_input_mode", %{"index" => index, "mode" => mode}, socket) do
    item_price_input_modes =
      PriceInput.put_price_input_mode(socket.assigns.item_price_input_modes, index, mode)

    {:noreply,
     socket
     |> assign(:item_price_input_modes, item_price_input_modes)
     |> assign(:focused_item_price_input_index, PriceInput.price_input_focus_index(index))}
  end

  def handle_event("validate_items", %{"form" => params} = event, socket) do
    gross_item_price_inputs =
      PriceInput.update_gross_value_inputs(
        socket.assigns.gross_item_price_inputs,
        params,
        socket.assigns.items_field,
        event["_target"]
      )

    params = normalize_price_input_params(params, socket.assigns.items_field, event["_target"])

    form =
      socket.assigns.items_form.source
      |> AshPhoenix.Form.validate(params)
      |> to_form()

    {:noreply,
     socket
     |> assign(:items_form, form)
     |> assign(:gross_item_price_inputs, gross_item_price_inputs)}
  end

  def handle_event("submit_items", %{"form" => params}, socket) do
    old_currency = socket.assigns.draft.currency

    gross_item_price_inputs =
      PriceInput.update_gross_value_inputs(
        socket.assigns.gross_item_price_inputs,
        params,
        socket.assigns.items_field,
        :all
      )

    params = normalize_price_input_params(params, socket.assigns.items_field)

    case AshPhoenix.Form.submit(socket.assigns.items_form.source, params: params) do
      {:ok, updated_draft} ->
        # Reset bank account if currency changed
        updated_draft =
          if updated_draft.currency == old_currency do
            updated_draft
          else
            # Reset bank account when currency changes — avoids payment step
            # validations (sale_date/due_date not set yet)
            Invoicing.reset_wizard_state_bank_account!(updated_draft,
              scope: socket.assigns.ash_scope
            )
          end

        invoice = load_draft_with_calcs(updated_draft, socket.assigns.ash_scope)

        socket =
          socket
          |> assign(:draft, updated_draft)
          |> assign(:invoice, invoice)

        {:noreply, push_patch(socket, to: creator_draft_url(socket.assigns.creator_draft_id, :payment))}

      {:error, form} ->
        {:noreply,
         socket
         |> assign(:items_form, to_form(form))
         |> assign(:gross_item_price_inputs, gross_item_price_inputs)}
    end
  end

  def handle_event("select_counterparty", %{"counterparty_id" => counterparty_id}, socket) do
    handle_counterparty_selection(socket, counterparty_id)
  end

  def handle_event("select_base_invoice", %{"invoice_id" => invoice_id}, socket) do
    scope = socket.assigns.ash_scope

    case SalesInvoiceCopy.source(invoice_id, scope) do
      {:ok, base_invoice} -> copy_base_invoice(socket, base_invoice, scope)
      # Corrected into the margin scheme since the page was opened.
      {:error, error} -> {:noreply, put_flash(socket, :error, copy_error_message(error))}
    end
  end

  # A copy whose counterparty has moved since: which of the two addresses the invoice states.
  def handle_event("choose_copied_address", %{"id" => source}, socket) do
    choice = socket.assigns.copied_invoice.address_choice
    address = if source == "invoice", do: choice.invoice, else: choice.counterparty

    country =
      if source == "invoice", do: choice.invoice_country, else: choice.counterparty_country

    scope = socket.assigns.ash_scope

    case WizardState.update_buyer_address(
           socket.assigns.draft,
           %{buyer_address: address, buyer_address_country: country},
           scope: scope
         ) do
      {:ok, updated_draft} ->
        {:noreply,
         socket
         |> assign(:draft, updated_draft)
         |> assign(:invoice, load_draft_with_calcs(updated_draft, scope))}

      # Another tab issued or discarded this draft.
      {:error, %{errors: [%StaleRecord{}]}} ->
        {:noreply, restart_wizard(socket)}
    end
  end

  def handle_event("validate_counterparty", %{"form" => params} = event, socket) do
    form =
      socket.assigns.counterparty_form.source
      |> AshPhoenix.Form.validate(params)
      |> to_form()

    socket =
      if polish_company?(params) and
           RegisterLookup.for_nip?(socket.assigns.buyer_lookup, params["buyer_id"]),
         do: socket,
         else: drop_buyer_lookup(socket)

    socket = assign(socket, :counterparty_form, form)

    if event["_target"] == ["form", "buyer_id"] and polish_company?(params) and
         RegisterLookup.due?(socket.assigns.buyer_lookup, params["buyer_id"]),
       do: {:noreply, start_buyer_lookup(socket, params["buyer_id"])},
       else: {:noreply, socket}
  end

  # The NIP comes from the form: the click may be sent before the button knows the typed one.
  def handle_event("fetch_buyer_by_nip", _params, socket) do
    case String.trim(socket.assigns.counterparty_form[:buyer_id].value || "") do
      "" -> {:noreply, put_buyer_id_error(socket, "", gettext("NIP is required"))}
      nip -> {:noreply, start_buyer_lookup(socket, nip)}
    end
  end

  def handle_event("apply_eu_vat_suggestion", suggestion, socket) do
    form = socket.assigns.counterparty_form.source

    changes =
      Map.reject(
        %{"buyer_id" => suggestion["number"], "buyer_country" => suggestion["country"]},
        fn {_field, value} ->
          is_nil(value)
        end
      )

    form = form |> AshPhoenix.Form.validate(Map.merge(form.params, changes)) |> to_form()

    {:noreply, assign(socket, :counterparty_form, form)}
  end

  def handle_event("close_counterparty_modal", _params, socket) do
    {:noreply, reset_counterparty_modal(socket)}
  end

  def handle_event("submit_counterparty", %{"form" => params}, socket) do
    # The modal has no counterparty: only the one it was opened with stays, never an earlier
    # buyer's.
    params =
      params
      |> Map.merge(%{
        "buyer_address_country" => modal_address_country(params, socket.assigns.modal_address_country),
        "counterparty_id" => modal_counterparty_id(socket.assigns.modal_counterparty, params),
        "save_buyer" => socket.assigns.can_manage_counterparties
      })
      |> Map.merge(register_numbers(socket.assigns.buyer_lookup, params["buyer_id"]))

    case AshPhoenix.Form.submit(socket.assigns.counterparty_form.source, params: params) do
      {:ok, updated_draft} ->
        invoice = load_draft_with_calcs(updated_draft, socket.assigns.ash_scope)

        socket =
          socket
          |> assign(:draft, updated_draft)
          |> assign(:invoice, invoice)
          |> assign(:copied_invoice, nil)
          |> reset_counterparty_modal()
          |> push_event("js-exec", %{to: "#counterparty-modal", attr: "phx-remove"})

        # The buyer is set: the step goes on to its parties.
        {:noreply, socket}

      {:error, form} ->
        {:noreply,
         socket
         |> assign(:counterparty_form, to_form(form))
         |> LiveToast.put_toast(
           :error,
           gettext("Could not save the counterparty details — check the form errors (e.g. NIP).")
         )}
    end
  end

  def handle_event("validate_payment", %{"form" => params}, socket) do
    form =
      socket.assigns.payment_form.source
      |> AshPhoenix.Form.validate(params)
      |> to_form()

    {:noreply, assign(socket, :payment_form, form)}
  end

  def handle_event("repeat_once", _params, socket) do
    params = Map.put(socket.assigns.payment_form.source.params || %{}, "repeat_rhythm", "")
    form = socket.assigns.payment_form.source |> AshPhoenix.Form.validate(params) |> to_form()
    {:noreply, assign(socket, :payment_form, form)}
  end

  def handle_event("suggest_payment_date", %{"field" => field, "suggestion" => suggestion}, socket) do
    with target when not is_nil(target) <- PaymentDateSuggestions.parse_target(field),
         suggestion_key when not is_nil(suggestion_key) <-
           PaymentDateSuggestions.parse_suggestion(suggestion) do
      today = LocalDate.today()
      current_params = socket.assigns.payment_form.source.params || %{}

      updated_params =
        PaymentDateSuggestions.apply_suggestion(
          current_params,
          target,
          suggestion_key,
          today,
          today
        )

      form =
        socket.assigns.payment_form.source
        |> AshPhoenix.Form.validate(updated_params)
        |> to_form()

      {:noreply, assign(socket, :payment_form, form)}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("select_bank_account", %{"account_id" => account_id}, socket) do
    bank_account = Enum.find(socket.assigns.bank_accounts, &(&1.id == account_id))

    case bank_account do
      nil ->
        {:noreply, socket}

      bank_account ->
        current_params = socket.assigns.payment_form.source.params || %{}

        {selected_bank_account, updated_params} =
          if socket.assigns.selected_bank_account &&
               socket.assigns.selected_bank_account.id == bank_account.id do
            {nil, Map.put(current_params, "seller_account_number", "")}
          else
            {bank_account, Map.put(current_params, "seller_account_number", bank_account.iban)}
          end

        form =
          socket.assigns.payment_form.source
          |> AshPhoenix.Form.validate(updated_params)
          |> to_form()

        socket =
          socket
          |> assign(:selected_bank_account, selected_bank_account)
          |> assign(:payment_form, form)

        {:noreply, socket}
    end
  end

  def handle_event("submit_payment", %{"form" => params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.payment_form.source, params: params) do
      {:ok, updated_draft} ->
        invoice = load_draft_with_calcs(updated_draft, socket.assigns.ash_scope)

        socket =
          socket
          |> assign(:draft, updated_draft)
          |> assign(:invoice, invoice)

        {:noreply, push_patch(socket, to: creator_draft_url(socket.assigns.creator_draft_id, :preview))}

      {:error, form} ->
        {:noreply, assign(socket, payment_form: to_form(form))}
    end
  end

  def handle_event("update_invoice_number", %{"invoice_number" => invoice_number}, socket) do
    {:noreply, assign_invoice_number(socket, invoice_number)}
  end

  def handle_event("update_notes", %{"invoice_note" => invoice_note, "internal_note" => internal_note}, socket) do
    scope = socket.assigns.ash_scope
    draft = socket.assigns.draft

    case WizardState.update_notes(
           draft,
           %{invoice_note: invoice_note, internal_note: internal_note},
           scope: scope
         ) do
      {:ok, updated_draft} ->
        invoice = load_draft_with_calcs(updated_draft, scope)

        preview_invoice =
          Map.merge(socket.assigns.preview_invoice, %{
            invoice_note: invoice_note,
            internal_note: internal_note
          })

        {:noreply,
         socket
         |> assign(:draft, updated_draft)
         |> assign(:invoice, invoice)
         |> assign(:preview_invoice, preview_invoice)}

      # Another tab issued or discarded this draft. Any other failure crashes, so the notes are
      # never silently missing from the issued invoice.
      {:error, %{errors: [%StaleRecord{}]}} ->
        {:noreply, restart_wizard(socket)}
    end
  end

  def handle_event("select_invoice_series", %{"number" => invoice_number}, socket) do
    {:noreply, assign_invoice_number(socket, invoice_number)}
  end

  def handle_event("save_as_draft", _params, socket) do
    scope = socket.assigns.ash_scope
    draft = socket.assigns.draft

    case WizardState.issue(draft.id, %{draft: true}, scope: scope) do
      {:ok, invoice} ->
        {:noreply,
         socket
         |> put_flash(:success, gettext("The invoice was saved as a draft."))
         |> redirect(to: Navigation.sales_invoice_show_path(invoice))}

      {:error, error} ->
        FailureReporter.report_unexpected(error, :issue, scope.tenant)

        {:noreply,
         put_flash(
           socket,
           :error,
           get_error_message(error, gettext("Could not save the invoice."))
         )}
    end
  end

  def handle_event("send_to_ksef", params, socket) do
    issue(socket, Map.get(params, "invoice_number", socket.assigns.invoice_number), false)
  end

  def handle_event("issue_outside_ksef", _params, socket), do: issue(socket, socket.assigns.invoice_number, true)

  def handle_event("issue_pro_forma", _params, socket) do
    %{
      ash_scope: scope,
      draft: draft,
      invoice_number: number,
      should_send_emails: should_send_email
    } =
      socket.assigns

    with :ok <- validate_invoice_number(number),
         {:ok, pro_forma} <-
           WizardState.issue_pro_forma(draft.id, number, %{should_send_email: should_send_email}, scope: scope) do
      {:noreply,
       socket
       |> put_flash(:success, gettext("The pro forma was issued."))
       |> push_navigate(to: Navigation.pro_forma_show_path(pro_forma))}
    else
      {:error, :missing_invoice_number} ->
        {:noreply, put_flash(socket, :error, get_error_message(:missing_invoice_number))}

      {:error, error} ->
        FailureReporter.report_unexpected(error, :issue, scope.tenant)
        {:noreply, put_flash(socket, :error, get_error_message(error))}
    end
  end

  # Which third parties are e-mailed the invoice; an unchecked checkbox sends no value.
  def handle_event("toggle_party_emails", params, socket) do
    scope = socket.assigns.ash_scope
    parties = InvoiceReview.party_email_choices(socket.assigns.draft.third_parties, params)

    case WizardState.update_third_parties(socket.assigns.draft, %{third_parties: parties}, scope: scope) do
      {:ok, updated_draft} ->
        {:noreply,
         socket
         |> assign(:draft, updated_draft)
         |> assign(:invoice, load_draft_with_calcs(updated_draft, scope))}

      # Another tab issued or discarded this draft.
      {:error, %{errors: [%StaleRecord{}]}} ->
        {:noreply, restart_wizard(socket)}
    end
  end

  # An unchecked checkbox sends no value.
  def handle_event("toggle_should_send_emails", params, socket) do
    {:noreply, assign(socket, :should_send_emails, params["should_send_emails"] == "true")}
  end

  # The parties of step 1 changed the draft, picked a buyer in a row, or found the draft gone.
  @impl true
  def handle_info({:creator_draft_updated, draft}, socket) do
    {:noreply,
     socket
     |> assign(:draft, draft)
     |> assign(:invoice, load_draft_with_calcs(draft, socket.assigns.ash_scope))}
  end

  def handle_info({:select_counterparty, counterparty_id}, socket),
    do: handle_counterparty_selection(socket, counterparty_id)

  def handle_info(:creator_draft_gone, socket), do: {:noreply, restart_wizard(socket)}

  @impl true
  def handle_async(:buyer_lookup, {:ok, {:ok, organization}}, socket) do
    form = socket.assigns.counterparty_form.source

    params =
      Map.merge(form.params, %{
        "buyer_id" => organization.nip,
        "buyer_full_name" => organization.name,
        "buyer_address" => organization.address || form.params["buyer_address"]
      })

    {:noreply,
     socket
     |> assign(:buyer_lookup, %{nip: organization.nip, organization: organization})
     |> assign(
       :counterparty_form,
       form |> AshPhoenix.Form.validate(params, errors: false) |> to_form()
     )}
  end

  # The NIP was changed or the modal closed before the registers answered.
  def handle_async(:buyer_lookup, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}

  def handle_async(:buyer_lookup, failed, socket) do
    reason = with {:ok, {:error, reason}} <- failed, do: reason

    {:noreply,
     socket
     |> assign(:buyer_lookup, nil)
     |> put_buyer_id_error(
       socket.assigns.buyer_lookup.nip,
       RegisterLookup.error_message(reason)
     )}
  end

  defp issue(socket, invoice_number, outside_ksef?) do
    scope = socket.assigns.ash_scope

    with :ok <- validate_invoice_number(invoice_number),
         {:ok, invoice} <-
           WizardState.issue(
             socket.assigns.draft.id,
             %{
               invoice_number: invoice_number,
               should_send_emails: socket.assigns.should_send_emails,
               outside_ksef: outside_ksef?
             },
             scope: scope
           ) do
      {:noreply, push_navigate(socket, to: Navigation.sales_invoice_summary_path(invoice))}
    else
      {:error, :missing_invoice_number} ->
        {:noreply, put_flash(socket, :error, get_error_message(:missing_invoice_number))}

      {:error, error} ->
        FailureReporter.report_unexpected(error, :issue, scope.tenant)
        {:noreply, put_flash(socket, :error, get_error_message(error))}
    end
  end

  defp start_buyer_lookup(socket, nip) do
    # Leaving the field to click the button has already started it.
    if RegisterLookup.loading?(socket.assigns.buyer_lookup),
      do: socket,
      else:
        socket
        |> assign(:buyer_lookup, %{nip: Nip.normalize_digits(nip), organization: nil})
        |> start_async(:buyer_lookup, fn -> NipApiClient.fetch_org_data_by_nip(nip) end)
  end

  defp drop_buyer_lookup(socket), do: socket |> cancel_async(:buyer_lookup) |> assign(:buyer_lookup, nil)

  # The form's own validation may already say what is wrong with the NIP.
  defp put_buyer_id_error(socket, nip, message) do
    form = socket.assigns.counterparty_form.source
    form = AshPhoenix.Form.validate(form, Map.put(form.params, "buyer_id", nip))

    form =
      if Keyword.has_key?(AshPhoenix.Form.errors(form), :buyer_id),
        do: form,
        else: AshPhoenix.Form.add_error(form, %InvalidAttribute{field: :buyer_id, message: message})

    assign(socket, :counterparty_form, to_form(form))
  end

  # The counterparty the modal was opened to complete, unless its tax ID or PESEL was changed
  # to somebody else's.
  defp modal_counterparty_id(nil, _params), do: nil

  defp modal_counterparty_id(saved, params) do
    tax_id = &IdentifierNormalization.normalize_tax_id(&1, params["buyer_country"])
    pesel = &IdentifierNormalization.normalize_pesel/1

    if tax_id.(saved.tax_id) in [nil, tax_id.(params["buyer_id"])] and
         pesel.(saved.pesel) in [nil, pesel.(params["buyer_pesel"])],
       do: saved.id
  end

  defp polish_company?(params), do: params["buyer_type"] == "company" and params["buyer_country"] == "PL"

  # The numbers the registers gave for the buyer's NIP; the modal has no fields for them.
  defp register_numbers(%{organization: %{} = organization} = lookup, buyer_id) do
    if RegisterLookup.for_nip?(lookup, buyer_id),
      do: %{"buyer_krs" => organization.krs, "buyer_regon" => organization.regon},
      else: %{}
  end

  defp register_numbers(_no_lookup, _buyer_id), do: %{}

  defp assign_invoice_number(socket, invoice_number) do
    preview_invoice = socket.assigns.preview_invoice
    scope = socket.assigns.ash_scope
    actor = socket.assigns.current_user

    socket
    |> assign(:invoice_number, invoice_number)
    |> assign(:preview_invoice, Map.put(preview_invoice, :invoice_number, invoice_number))
    |> assign(
      :invoice_warnings,
      if(preview_invoice.ksef_invoice_kind == :pro_forma,
        do:
          Invoicing.pro_forma_number_warnings(
            String.trim(invoice_number),
            preview_invoice.issue_date,
            scope: scope
          ),
        else:
          number_warnings(
            String.trim(invoice_number),
            preview_invoice.issue_date,
            preview_invoice.buyer_type,
            actor,
            scope
          )
      )
    )
  end

  defp handle_counterparty_selection(socket, counterparty_id) do
    scope = socket.assigns.ash_scope

    case Counterparty.get(counterparty_id, scope: scope) do
      {:ok, counterparty} ->
        attrs = InvoiceParties.buyer_attributes(counterparty)

        case WizardState.update_counterparty(socket.assigns.draft, attrs, scope: scope) do
          {:ok, updated_draft} ->
            invoice = load_draft_with_calcs(updated_draft, scope)

            socket =
              socket
              |> assign(:draft, updated_draft)
              |> assign(:invoice, invoice)
              |> assign(:copied_invoice, nil)

            # The buyer is set: the step goes on to its parties.
            {:noreply, socket}

          # Another tab issued or discarded this draft.
          {:error, %{errors: [%StaleRecord{}]}} ->
            {:noreply, restart_wizard(socket)}

          {:error, error} ->
            # Counterparty has invalid data (e.g. missing tax ID for required type).
            # Pre-fill the manual counterparty form with what we have and open the modal.
            FailureReporter.report_unexpected(error, :counterparty_selection, scope.tenant)

            form =
              socket.assigns.draft
              |> AshPhoenix.Form.for_update(:update_counterparty, scope: scope)
              |> AshPhoenix.Form.validate(Map.new(attrs, fn {k, v} -> {to_string(k), v} end))

            # The modal is already in the page, so `show` alone would not open it.
            socket =
              socket
              |> assign(:counterparty_form, to_form(form))
              |> assign(:modal_counterparty, counterparty)
              |> assign(:open_counterparty_modal, true)
              |> push_event("js-exec", %{to: "#counterparty-modal", attr: "phx-show"})

            {:noreply,
             LiveToast.put_toast(
               socket,
               :error,
               gettext("The counterparty details need completing — correct the form.")
             )}
        end

      {:error, error} ->
        FailureReporter.report_unexpected(error, :counterparty_selection, scope.tenant)

        {:noreply,
         LiveToast.put_toast(
           socket,
           :error,
           gettext("Could not load the counterparty details. Try again.")
         )}
    end
  end

  defp get_error_message(error, fallback \\ gettext("Could not issue the invoice."))

  defp get_error_message(%Ash.Error.Invalid{} = error, fallback) do
    errors =
      error
      |> Ash.Error.to_ash_error()
      |> Map.get(:errors, [])

    messages =
      errors
      |> Enum.map(&{Map.get(&1, :message), Map.get(&1, :vars, [])})
      |> Enum.reject(fn {message, _vars} -> message in [nil, ""] end)
      |> Enum.map(&translate_error/1)
      |> Enum.uniq()

    case messages do
      [] -> fallback
      msgs -> Enum.join(msgs, ", ")
    end
  end

  defp get_error_message(:missing_invoice_number, _fallback), do: gettext("Invoice number is required.")

  defp get_error_message(_error, fallback), do: fallback

  defp maybe_clear_should_send_emails(socket, %{valid: true}), do: socket

  defp maybe_clear_should_send_emails(socket, _check), do: assign(socket, :should_send_emails, false)

  defp number_warnings("", _issue_date, _buyer_type, _actor, _scope), do: []

  defp number_warnings(number, issue_date, buyer_type, actor, scope),
    do: SalesInvoice.validate_number!(number, issue_date, nil, %{buyer_type: buyer_type}, actor: actor, scope: scope)

  defp validate_invoice_number(number) do
    if String.trim(number || "") == "", do: {:error, :missing_invoice_number}, else: :ok
  end

  # Confirmed VAT invoices from the two months before the current one, without those under the margin
  # scheme, which have no copy.
  defp recent_invoices(scope) do
    today = Date.utc_today()
    first_of_this_month = %{today | day: 1}
    range_start = Date.shift(first_of_this_month, month: -2)
    range_end = Date.shift(first_of_this_month, day: -1)

    Invoicing.list_sales_invoices!(
      %{
        date_from: range_start,
        date_to: range_end,
        kind: :vat,
        submission: :confirmed,
        limit: 10
      },
      query:
        Ash.Query.filter(
          SalesInvoice,
          is_nil(margin_scheme) and is_nil(latest_correction.margin_scheme)
        ),
      load: [:buyer_display_name_label, :amount, :third_parties],
      scope: scope
    )
  end

  # The payment term of the client's last VAT invoice, as issued; an advance has no due date to
  # suggest, and an invoice paid on issue has none to repeat.
  defp last_payment_term(%{counterparty_id: nil}, _scope), do: nil
  defp last_payment_term(%{ksef_invoice_kind: :advance}, _scope), do: nil

  defp last_payment_term(%{counterparty_id: counterparty_id}, scope) do
    invoices =
      Invoicing.list_sales_invoices!(%{kind: :vat, submission: :confirmed, limit: 1},
        query:
          Ash.Query.filter(
            SalesInvoice,
            effective_counterparty_id == ^counterparty_id and due_date > issue_date
          ),
        scope: scope
      )

    case invoices do
      [invoice] -> PaymentDateSuggestions.payment_term(invoice.issue_date, invoice.due_date)
      [] -> nil
    end
  end

  attr :invoice, :any, default: nil
  attr :step, :any, required: true
  attr :title, :string, required: true

  attr :title_in_breadcrumb, :boolean,
    default: false,
    doc: "puts the title, the page's `h1`, into the breadcrumb row after the step's number"

  def render_header(assigns) do
    buyer_name = assigns[:invoice] && assigns.invoice.buyer_display_name_label

    assigns =
      assign(assigns,
        buyer_name: buyer_name,
        buyer_identifier: buyer_name && buyer_identifier(assigns.invoice),
        pro_forma: assigns[:invoice] && assigns.invoice.pro_forma
      )

    ~H"""
    <div class="flex flex-col gap-4">
      <div class="flex flex-row gap-4 text-sm/snug text-grey-600">
        <div class="flex flex-row gap-1">
          <h2>
            {gettext("Invoice wizard")} |
            <span class="text-grey-700">
              <%= case @step do %>
                <% _step when is_integer(@step) -> %>
                  {gettext("Step %{step}.", step: @step)}
                <% _step when is_binary(@step) -> %>
                  {@step}
              <% end %>
            </span>
          </h2>
          <h1 :if={@title_in_breadcrumb} class="text-grey-700">{@title}</h1>
        </div>
        <%= if @buyer_name do %>
          <p class="ml-auto">
            {gettext("Counterparty")} <span class="text-grey-700">{@buyer_name}</span>
          </p>
          <p :if={@buyer_identifier}>
            {elem(@buyer_identifier, 0)}
            <span class="text-grey-700">{elem(@buyer_identifier, 1)}</span>
          </p>
        <% end %>
      </div>
      <h1 :if={not @title_in_breadcrumb} class="text-2xl/tight font-medium">
        {@title}
      </h1>
      <p :if={@pro_forma} id="invoice-pro-forma" class="-mbs-2 text-sm text-grey-700">
        {gettext("Created from pro forma")}
        <.link
          id="show-pro-forma"
          kind="unstyled"
          navigate={Navigation.pro_forma_show_path(@pro_forma)}
          class="font-medium text-teal-700 underline hover:text-teal-800"
        >
          {@pro_forma.number}
        </.link>
      </p>
    </div>
    """
  end

  # The buyer's identifier as `{label, value}`, nil when an optional one or the PESEL is missing.
  defp buyer_identifier(%{buyer_id_type: :nip, buyer_id: id}), do: {"NIP", id}
  defp buyer_identifier(%{buyer_id_type: :eu_vat, buyer_id: id}), do: {"VAT-EU", id}
  defp buyer_identifier(%{buyer_id_type: :other_id, buyer_id: id}), do: {"ID", id}

  defp buyer_identifier(%{buyer_id_type: :optional_id, buyer_id: id}) when id not in [nil, ""], do: {"ID", id}

  defp buyer_identifier(%{buyer_id_type: :optional_id}), do: nil

  # An individual abroad by their own country's number, as in KSeF; otherwise by PESEL.
  defp buyer_identifier(%{buyer_id_type: :no_id} = invoice) do
    cond do
      invoice.buyer_id not in [nil, ""] and not CountryCodes.pesel_country?(invoice.buyer_country) ->
        {CountryCodes.personal_id_label(invoice.buyer_country), invoice.buyer_id}

      invoice.buyer_pesel not in [nil, ""] ->
        {"PESEL", invoice.buyer_pesel}

      true ->
        nil
    end
  end

  defp can_manage_counterparties?(user) do
    Ash.can_do_all?([{Counterparty, :create}, {Counterparty, :update}], user)
  end
end
