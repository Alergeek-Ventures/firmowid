defmodule FirmowidWeb.Settings.Components.StripeSection do
  @moduledoc """
  The "Stripe" settings page of an admin (see `Firmowid.Invoicing.StripeConnection`).

  A company connected to KSeF connects its Stripe account with a restricted key that only
  reads. Every successful Stripe payment after the connection becomes an invoice issued as paid
  and sent to KSeF; one payment gives one invoice, a refund corrects it, and payments from
  before the connection get none. The company chooses whether buyers without a tax ID get an
  invoice too, and whether its invoices are VAT invoices paid on the day of the payment or advance
  invoices of payments made before the sale. It may also give them a number format of their own
  by a sample number (`InvoiceNumbering` holds the company's). The choices apply to the next payments only. The
  latest payments and refunds are listed with their invoices and corrections, and the page names
  what the company still issues by hand.
  """
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [attach_access_hook: 2]
  import FirmowidWeb.Settings.Components.Helpers, only: [local_date: 1, upcoming_numbers: 1]
  import FirmowidWeb.Settings.Components.Integrations, only: [integration_step: 1]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.StripeApp
  alias Firmowid.Invoicing.StripeConnection.Changes.VerifyKey
  alias Firmowid.Invoicing.StripePayment
  alias Firmowid.Invoicing.StripeRefund
  alias Firmowid.Ksef
  alias Firmowid.LocalDate
  alias FirmowidWeb.Settings.Controllers.StripeApp, as: StripeAppController
  alias FirmowidWeb.Settings.Utilities.Navigation

  @timezone "Europe/Warsaw"
  # How many payments and refunds the activity shows at first, and how many more each time.
  @page 10
  # The invoice kinds the form offers, by the value of its radio.
  @invoice_kinds %{"vat" => :vat, "advance" => :advance}

  @impl true
  def mount(socket) do
    socket = attach_access_hook(socket, :scope)
    {:ok, assign(socket, key: "", error: nil, limit: @page)}
  end

  @impl true
  def update(assigns, socket) do
    {:ok, socket |> assign(assigns) |> maybe_assign_numbering() |> assign_connection()}
  end

  @impl true
  def handle_event("validate", %{"key" => key}, socket), do: {:noreply, assign(socket, key: key, error: nil)}

  def handle_event("connect", %{"key" => key}, socket) do
    case Invoicing.connect_stripe(key, scope: socket.assigns.scope) do
      {:ok, _connection} ->
        LiveToast.send_toast(:success, gettext("Stripe is connected."))
        {:noreply, socket |> assign(key: "", error: nil) |> assign_connection()}

      {:error, error} ->
        {:noreply, assign(socket, key: key, error: error_message(error))}
    end
  end

  def handle_event("consumers", %{"consumers" => value}, socket) when value in ["invoice", "skip"] do
    {:ok, _connection} =
      Invoicing.set_stripe_invoice_consumers(
        socket.assigns.connection,
        value == "invoice",
        scope: socket.assigns.scope
      )

    {:noreply, assign_connection(socket)}
  end

  def handle_event("invoice_kind", %{"invoice_kind" => value}, socket) when value in ["vat", "advance"] do
    {:ok, _connection} =
      Invoicing.set_stripe_invoice_kind(
        socket.assigns.connection,
        Map.fetch!(@invoice_kinds, value),
        scope: socket.assigns.scope
      )

    {:noreply, assign_connection(socket)}
  end

  def handle_event("validate_numbering", %{"numbering" => params}, socket) do
    form = AshPhoenix.Form.validate(socket.assigns.numbering_form.source, params)
    {:noreply, assign_numbering_form(socket, form)}
  end

  def handle_event("save_numbering", %{"numbering" => params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.numbering_form.source, params: params) do
      {:ok, organization} ->
        LiveToast.send_toast(:success, gettext("Changes saved."))
        {:noreply, assign_numbering(socket, organization)}

      {:error, form} ->
        {:noreply, assign_numbering_form(socket, form)}
    end
  end

  def handle_event("request_invoice", %{"id" => id}, socket) do
    {:ok, payment} = Invoicing.get_stripe_payment(id, scope: socket.assigns.scope)
    {:ok, _payment} = Invoicing.request_stripe_invoice(payment, scope: socket.assigns.scope)
    {:noreply, assign_connection(socket)}
  end

  def handle_event("more", _params, socket) do
    {:noreply, socket |> assign(limit: socket.assigns.limit + @page) |> assign_connection()}
  end

  def handle_event("disconnect", _params, socket) do
    :ok = Invoicing.disconnect_stripe(socket.assigns.connection, scope: socket.assigns.scope)
    LiveToast.send_toast(:success, gettext("Stripe is disconnected."))
    {:noreply, assign_connection(socket)}
  end

  defp assign_connection(socket) do
    scope = socket.assigns.scope
    connection = Invoicing.get_stripe_connection!(scope: scope)
    filter = socket.assigns[:filter] || :all

    {activity, more?} =
      if connection, do: activity(scope, filter, socket.assigns.limit), else: {[], false}

    assign(socket,
      connection: connection,
      filter: filter,
      activity: activity,
      more?: more?,
      problems: if(connection, do: problems(scope), else: 0),
      ksef_connected?: Ksef.connected?(scope)
    )
  end

  # Read once: what is typed there stays while the payments refresh.
  defp maybe_assign_numbering(%{assigns: %{numbering_form: _form}} = socket), do: socket

  defp maybe_assign_numbering(%{assigns: %{scope: scope}} = socket),
    do: assign_numbering(socket, Core.get_organization!(scope.tenant, scope: scope))

  defp assign_numbering(socket, organization) do
    form =
      AshPhoenix.Form.for_update(organization, :set_invoice_numbering,
        as: "numbering",
        scope: socket.assigns.scope
      )

    assign_numbering_form(socket, form)
  end

  # The numbers the next payments' invoices get with the sample the form holds; without a sample
  # they depend on the buyer, so none are shown.
  defp assign_numbering_form(socket, form) do
    organization = form.data
    example = AshPhoenix.Form.value(form, :stripe_invoice_number_example)

    upcoming_numbers =
      if example not in [nil, ""] and form.valid? do
        Invoicing.upcoming_sales_invoice_numbers(
          LocalDate.today(),
          %{organization | stripe_invoice_number_example: example},
          [scope: socket.assigns.scope],
          stripe?: true
        )
      end

    assign(socket, numbering_form: to_form(form), upcoming_numbers: upcoming_numbers)
  end

  # The payments and refunds the integration left to the company, as the inbox lists them.
  @payment_problems [:untaxed, :failed]
  @refund_problems [:manual, :failed]

  defp problems(scope) do
    payments =
      Invoicing.list_stripe_payments!(
        scope: scope,
        query: [filter: [status: [in: @payment_problems]]],
        page: [limit: 1, count: true]
      )

    refunds =
      Invoicing.list_stripe_refunds!(
        scope: scope,
        query: [filter: [status: [in: @refund_problems]]],
        page: [limit: 1, count: true]
      )

    payments.count + refunds.count
  end

  # The payments and refunds together, newest first: what the integration did with each.
  defp activity(scope, filter, limit) do
    {payment_filter, refund_filter} =
      case filter do
        :all -> {[], []}
        :problems -> {[status: [in: @payment_problems]], [status: [in: @refund_problems]]}
      end

    invoice = [:ksef_submission_status, :email_deliveries]

    payments =
      Invoicing.list_stripe_payments!(
        scope: scope,
        query: [filter: payment_filter],
        load: [sales_invoice: invoice],
        page: [limit: limit]
      )

    refunds =
      Invoicing.list_stripe_refunds!(
        scope: scope,
        query: [filter: refund_filter],
        load: [sales_invoice: invoice, stripe_payment: [:sales_invoice]],
        page: [limit: limit]
      )

    activity =
      (Enum.map(payments.results, &{:payment, &1, &1.paid_at}) ++
         Enum.map(refunds.results, &{:refund, &1, &1.refunded_at}))
      |> Enum.sort_by(&elem(&1, 2), {:desc, DateTime})
      |> Enum.take(limit)

    {activity, payments.more? or refunds.more? or length(payments.results) + length(refunds.results) > limit}
  end

  # The installation link comes back to this page's callback with a state signed for the admin.
  defp install_url(scope) do
    if StripeApp.configured?(),
      do:
        StripeApp.install_url(
          url(~p"/ustawienia/integracje/stripe/polacz"),
          StripeAppController.state(scope)
        )
  end

  @doc """
  Why Stripe was not connected, in the user's language: the key's or the app installation's own
  problem (a key that is not restricted, unknown to Stripe or without a permission, a test
  installation in production) or a missing KSeF connection.
  """
  @spec error_message(term()) :: String.t()
  def error_message(%Ash.Error.Invalid{errors: errors}) do
    Enum.find_value(errors, gettext("Could not connect Stripe. Try again."), fn
      %{field: field, message: message, vars: vars} when field in [:api_key, :base] ->
        translate_error({message, vars})

      _other ->
        nil
    end)
  end

  def error_message(_error), do: gettext("Could not connect Stripe. Try again.")

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :permissions, VerifyKey.permissions())

    # On a wide screen the right column (`lg:-mbs-24`) rises past the page header (its 48 px logo
    # beside a 64 px title block, then the page's 32 px gap), so it starts level with the logo.
    ~H"""
    <section id={@id} class="grid items-start gap-x-12 gap-y-10 lg:grid-cols-[minmax(0,1fr)_22rem]">
      <%= cond do %>
        <% @connection -> %>
          <.history
            connection={@connection}
            activity={@activity}
            more?={@more?}
            filter={@filter}
            problems={@problems}
            myself={@myself}
          />
          <.connection_aside
            connection={@connection}
            numbering_form={@numbering_form}
            upcoming_numbers={@upcoming_numbers}
            myself={@myself}
          />
        <% @ksef_connected? -> %>
          <div class="rounded-md bg-white p-6 md:p-8">
            <.key_flow
              key={@key}
              error={@error}
              permissions={@permissions}
              install_url={install_url(@scope)}
              myself={@myself}
            />
          </div>
          <.payment_flow />
        <% true -> %>
          <div class="flex flex-col gap-4 rounded-md bg-white p-6 md:p-8">
            <p class="text-sm role-secondary">
              {gettext(
                "Invoices of Stripe payments go to KSeF, so connect the company to KSeF before Stripe."
              )}
            </p>
            <div>
              <.link
                kind="button"
                variant="special"
                size="small"
                navigate={Navigation.canonical_path(:ksef)}
              >
                {gettext("Connect to KSeF")}
              </.link>
            </div>
          </div>
          <.payment_flow />
      <% end %>
    </section>
    """
  end

  attr :connection, :map, required: true
  attr :activity, :list, required: true
  attr :more?, :boolean, required: true
  attr :filter, :atom, required: true
  attr :problems, :integer, required: true
  attr :myself, :any, required: true

  # What the integration did with every payment and refund, newest first, grouped by day: one
  # line per entry says the outcome, the steps behind it open on demand.
  defp history(assigns) do
    ~H"""
    <div id="stripe-history" class="flex min-w-0 flex-col gap-5">
      <.fetch_error :if={@connection.fetch_error} connection={@connection} />

      <div class="flex flex-wrap items-center gap-x-4 gap-y-3">
        <h2 class="me-auto role-section">{gettext("Payments and refunds")}</h2>
        <%!-- On a narrow screen the connection follows the history; this jumps to it. --%>
        <.link
          kind="unstyled"
          redirect="#stripe-connection"
          class="text-sm text-grey-600 underline decoration-grey-300 underline-offset-3 lg:hidden"
        >
          {gettext("Connection settings")}
        </.link>
        <.segmented_control label={gettext("Show")}>
          <:option patch={Navigation.stripe_history_path(:all)} active={@filter == :all}>
            {gettext("All")}
          </:option>
          <:option patch={Navigation.stripe_history_path(:problems)} active={@filter == :problems}>
            {gettext("To check")}
            <span
              :if={@problems > 0}
              class={[
                "ms-1 tabular-nums",
                @filter == :problems && "text-grey-300",
                @filter != :problems && "text-grey-600"
              ]}
            >
              {@problems}
            </span>
          </:option>
        </.segmented_control>
      </div>

      <p :if={@activity == [] and @filter == :all} class="text-sm role-secondary">
        {gettext("No payments since the connection yet. Each new one appears here with its invoice.")}
      </p>
      <p :if={@activity == [] and @filter == :problems} class="text-sm role-secondary">
        {gettext("Nothing to check: every payment and refund got its invoice or correction.")}
      </p>

      <div :if={@activity != []} id="stripe-activity" class="flex flex-col gap-8">
        <section :for={{date, entries} <- days(@activity)} class="flex flex-col gap-3">
          <h3 class="flex items-baseline gap-2 ps-5 text-sm role-secondary">
            <span class="role-card-title-dense">{day_name(date)}</span>
            <span class="text-grey-600">{day_date(date)}</span>
          </h3>
          <ul class="flex flex-col gap-3">
            <%= for entry <- entries do %>
              <%= case entry do %>
                <% {:payment, payment, _at} -> %>
                  <.payment_outcome payment={payment} row={entry_row(payment)} myself={@myself} />
                <% {:refund, refund, _at} -> %>
                  <.refund_outcome refund={refund} row={entry_row(refund)} />
              <% end %>
            <% end %>
          </ul>
        </section>
      </div>
      <div :if={@more?}>
        <.button type="button" variant="tertiary" size="small" phx-click="more" phx-target={@myself}>
          {gettext("Show more")}
        </.button>
      </div>
    </div>
    """
  end

  attr :connection, :map, required: true

  # Stripe stopped answering: what waits because of it, the way out (connecting again starts
  # with disconnecting), and Stripe's own words for support.
  defp fetch_error(assigns) do
    ~H"""
    <div
      id="stripe-fetch-error"
      role="alert"
      class="flex gap-3 rounded-md bg-brick-100 p-4 role-body text-grey-800"
    >
      <Lucideicons.circle_alert class="mbs-0.5 size-4 flex-none text-brick-700" aria-hidden="true" />
      <div class="flex min-w-0 flex-1 flex-col gap-1">
        <p class="role-card-title text-brick-900">{gettext("Cannot read payments from Stripe")}</p>
        <p class="text-xs role-secondary">
          {gettext("Since %{time}", time: local_time(@connection.fetch_failed_at, "%d.%m.%Y, %H:%M"))}
        </p>
        <p class="mbs-1">
          {gettext(
            "New payments wait for their invoices until the next check succeeds. Check the connection in Stripe or connect it again."
          )}
        </p>
        <div class="mbs-2 flex flex-col items-start gap-2.5">
          <details class="group/tech w-full min-w-0" phx-mounted={JS.ignore_attributes("open")}>
            <summary class="inline-flex cursor-pointer list-none items-center gap-1 text-xs role-secondary pointer-fine:hover:text-grey-900 [&::-webkit-details-marker]:hidden">
              {gettext("Technical details")}
              <Lucideicons.chevron_down
                class="size-3.5 group-open/tech:rotate-180 motion-safe:transition-transform"
                aria-hidden="true"
              />
            </summary>
            <p class="mbs-1 font-mono text-xs role-secondary wrap-break-word">
              {@connection.fetch_error}
            </p>
          </details>
        </div>
      </div>
    </div>
    """
  end

  # The activity is sorted newest first, so each local day is one run of entries.
  defp days(activity) do
    activity
    |> Enum.chunk_by(fn {_kind, _record, at} -> local_date(at) end)
    |> Enum.map(fn [{_kind, _record, at} | _rest] = entries -> {local_date(at), entries} end)
  end

  defp today, do: @timezone |> DateTime.now!() |> DateTime.to_date()

  defp day_name(date) do
    today = today()

    cond do
      date == today -> sentence_case(gettext("today"))
      date == Date.add(today, -1) -> sentence_case(gettext("yesterday"))
      true -> date |> Firmowid.Cldr.Date.to_string!(format: "EEEE") |> sentence_case()
    end
  end

  defp day_date(date) do
    format = if date.year == today().year, do: "d MMMM", else: "d MMMM y"
    Firmowid.Cldr.Date.to_string!(date, format: format)
  end

  defp sentence_case(text) do
    {first, rest} = String.split_at(text, 1)
    String.upcase(first) <> rest
  end

  attr :connection, :map, required: true
  attr :numbering_form, :map, required: true

  attr :upcoming_numbers, :list,
    required: true,
    doc: "nil while the numbers follow the other invoices"

  attr :myself, :any, required: true

  # The connection and its settings, then how it works and what stays manual on demand, and
  # a quiet way out at the end.
  defp connection_aside(assigns) do
    ~H"""
    <aside
      id="stripe-connection"
      class="flex scroll-mt-24 flex-col gap-8 rounded-md bg-white p-5 lg:-mbs-24"
    >
      <div class="flex flex-col gap-1">
        <h2 class="sr-only">{gettext("Connection")}</h2>
        <p
          :if={!@connection.fetch_error}
          class="flex items-center gap-2 role-card-title"
        >
          <Lucideicons.circle_check class="size-4 flex-none text-moss-700" aria-hidden="true" />
          {gettext("Connected to Stripe")}
        </p>
        <p
          :if={@connection.fetch_error}
          class="flex items-center gap-2 role-card-title"
        >
          <Lucideicons.circle_alert class="size-4 flex-none text-brick-700" aria-hidden="true" />
          {gettext("Problem with reading payments")}
        </p>
        <p class="ps-6 text-sm role-secondary">
          <%= if @connection.fetch_error do %>
            {gettext("Connected %{time}",
              time: local_time(@connection.inserted_at, "%d.%m.%Y, %H:%M")
            )}
          <% else %>
            {gettext("Invoiced since %{time}",
              time: local_time(@connection.inserted_at, "%d.%m.%Y, %H:%M")
            )}
          <% end %>
        </p>
      </div>

      <div class="flex flex-col gap-5">
        <form
          id="stripe-consumers"
          phx-change="consumers"
          phx-target={@myself}
          class="flex flex-col gap-3"
        >
          <fieldset class="flex flex-col gap-3">
            <legend class="mbe-3 role-label">
              {gettext("Buyers without a tax ID")}
            </legend>
            <.radio_option
              name="consumers"
              value="invoice"
              checked={@connection.invoice_consumers}
              label={gettext("Issue an invoice")}
              description={
                gettext("A private person gets an invoice without a tax ID, sent to their email")
              }
            />
            <.radio_option
              name="consumers"
              value="skip"
              checked={not @connection.invoice_consumers}
              label={gettext("Do not issue an invoice")}
              description={gettext("Only buyers who gave a tax ID in Stripe get an invoice")}
            />
          </fieldset>
        </form>

        <form
          id="stripe-invoice-kind"
          phx-change="invoice_kind"
          phx-target={@myself}
          class="flex flex-col gap-3"
        >
          <fieldset class="flex flex-col gap-3">
            <legend class="mbe-3 role-label">
              {gettext("Invoice type")}
            </legend>
            <.radio_option
              name="invoice_kind"
              value="vat"
              checked={@connection.invoice_kind == :vat}
              label={gettext("VAT invoice")}
              description={gettext("Issued as paid on the day of the payment")}
            />
            <.radio_option
              name="invoice_kind"
              value="advance"
              checked={@connection.invoice_kind == :advance}
              label={gettext("Advance invoice")}
              description={
                gettext(
                  "For payments before you provide the service, such as a subscription paid in advance. Refunds of advance invoices are corrected by hand"
                )
              }
            />
          </fieldset>
        </form>

        <.form
          for={@numbering_form}
          id="stripe-numbering"
          phx-change="validate_numbering"
          phx-submit="save_numbering"
          phx-target={@myself}
          class="flex flex-col gap-2"
        >
          <label
            for={@numbering_form[:stripe_invoice_number_example].id}
            class="role-label"
          >
            {gettext("Sample invoice number")}
          </label>
          <div class="flex items-start gap-2">
            <.input
              field={@numbering_form[:stripe_invoice_number_example]}
              type="text"
              placeholder={gettext("As in the company settings")}
              autocomplete="off"
              phx-debounce="300"
              class="min-w-0 flex-1"
              input_class="w-full"
            />
            <.button
              type="submit"
              variant="outline"
              size="small"
              phx-disable-with={pgettext("settings", "Saving...")}
            >
              {gettext("Save")}
            </.button>
          </div>
          <div :if={@upcoming_numbers} class="flex flex-col gap-1">
            <p class="text-sm role-secondary">{gettext("Next numbers, at two invoices a month:")}</p>
            <.upcoming_numbers id="stripe-upcoming-numbers" months={@upcoming_numbers} />
          </div>
          <p :if={!@upcoming_numbers} class="text-sm role-secondary">
            {gettext(
              "Invoices for Stripe payments get numbers in this format, separate from the others. Leave it empty to number them like the others."
            )}
          </p>
        </.form>

        <p class="-mbs-1 text-xs role-secondary">
          {gettext("The change applies to the next payments. Issued invoices stay as they are.")}
        </p>
      </div>

      <div class="flex flex-col border-t border-grey-200">
        <.aside_disclosure id="stripe-how-it-works" title={gettext("How it works")}>
          <p>
            {gettext(
              "Every successful payment since the connection becomes an invoice issued as paid and sent to KSeF: paid Stripe invoices, Checkout payments and other payments. One payment gives one invoice."
            )}
          </p>
          <p>
            {gettext("A refund in Stripe becomes a correction of its invoice, sent to KSeF too.")}
          </p>
          <.invoice_metadata />
          <.own_checkout />
        </.aside_disclosure>
        <.aside_disclosure id="stripe-limits" title={gettext("Issue these invoices by hand")}>
          <.limit_items />
        </.aside_disclosure>
      </div>

      <div>
        <.button
          type="button"
          variant="unstyled"
          class="cursor-pointer text-sm text-grey-600 underline-offset-2 pointer-fine:hover:text-brick-700 pointer-fine:hover:underline"
          {%{popovertarget: "confirm_disconnect_stripe"}}
        >
          {gettext("Disconnect")}
        </.button>
      </div>
    </aside>

    <div
      id="confirm_disconnect_stripe"
      popover
      role="alertdialog"
      aria-labelledby="confirm_disconnect_stripe_title"
      class="m-auto w-[min(90vi,32rem)] rounded-lg border border-grey-200 bg-white p-6 shadow-floating"
    >
      <h3 id="confirm_disconnect_stripe_title" class="text-lg font-semibold text-grey-900">
        {gettext("Disconnect Stripe?")}
      </h3>
      <p class="mbs-3 role-body text-grey-700">
        {gettext("Payments after this will not get invoices. Issued invoices stay.")}
      </p>
      <div class="mbs-6 flex flex-wrap justify-end gap-3">
        <.button
          type="button"
          variant="tertiary"
          size="small"
          {%{popovertarget: "confirm_disconnect_stripe", popovertargetaction: "hide"}}
        >
          {gettext("Cancel")}
        </.button>
        <.button
          type="button"
          variant="destructive"
          size="small"
          phx-click="disconnect"
          phx-target={@myself}
          {%{popovertarget: "confirm_disconnect_stripe", popovertargetaction: "hide"}}
        >
          {gettext("Disconnect")}
        </.button>
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  slot :inner_block, required: true

  # A row of the aside that opens in place, separated from the next by a line.
  defp aside_disclosure(assigns) do
    ~H"""
    <details
      id={@id}
      class="group border-b border-grey-200"
      phx-mounted={JS.ignore_attributes("open")}
    >
      <summary class="flex cursor-pointer list-none items-center justify-between gap-3 py-3 text-sm font-medium text-grey-800 pointer-fine:hover:text-grey-900 [&::-webkit-details-marker]:hidden">
        {@title}
        <Lucideicons.chevron_down
          class="size-4 flex-none text-grey-600 group-open:rotate-180 motion-safe:transition-transform"
          aria-hidden="true"
        />
      </summary>
      <div class="flex flex-col gap-3 pbe-4 role-body text-grey-700">
        {render_slot(@inner_block)}
      </div>
    </details>
    """
  end

  defp local_time(datetime, format), do: datetime |> DateTime.shift_zone!(@timezone) |> Calendar.strftime(format)

  # The buyer's name, or none when the payment has no invoice to take it from.
  defp buyer(%{sales_invoice: %{buyer_display_name: name}}) when is_binary(name), do: name
  defp buyer(_payment), do: nil

  # What a row shows besides its outcome: the buyer, the kind, the signed amount and its time.
  # An inbox item links to the row's id (`#platnosc-…`, `#zwrot-…`).
  defp entry_row(%StripePayment{} = payment) do
    %{
      id: "platnosc-#{payment.id}",
      buyer: buyer(payment),
      kind: nil,
      income?: true,
      amount: payment.currency |> Money.new(payment.amount) |> Money.to_string!(),
      at: payment.paid_at
    }
  end

  defp entry_row(%StripeRefund{} = refund) do
    %{
      id: "zwrot-#{refund.id}",
      buyer: buyer(refund.stripe_payment),
      kind: gettext("Refund"),
      income?: false,
      amount:
        refund.currency
        |> Money.new(Decimal.negate(refund.amount))
        |> Money.to_string!()
        |> String.replace_prefix("-", "−"),
      at: refund.refunded_at
    }
  end

  attr :row, :map, required: true, doc: "See `entry_row/1`."
  attr :tone, :atom, values: [:done, :waiting, :problem, :none], required: true
  attr :stripe_id, :string, required: true
  attr :note, :string, default: nil, doc: "Why the outcome is what it is, shown on demand."
  attr :reason, :string, default: nil, doc: "The technical reason, shown on demand."
  slot :inner_block, required: true, doc: "The outcome as a short verdict."
  slot :state, doc: "A few words after the verdict when something is not done yet or went wrong."
  slot :details, doc: "What happened to the document, shown on demand."
  slot :action, doc: "What the company can do about it, before the link to Stripe."

  # One payment or refund as a row of the invoice list, on one line: a status badge where the
  # invoice list has its source badge, the buyer with the verdict after it as the description,
  # the time, and the amount in a cell filled teal for money in and rust for money out. A click
  # opens the steps behind the verdict under the row. On a phone the
  # row is a tile like the invoice list's: the verdict under the buyer, the amount beside them.
  defp outcome(assigns) do
    ~H"""
    <li
      id={@row.id}
      class="scroll-mt-24 rounded-md bg-white target:ring-2 target:ring-grey-400"
    >
      <details class="group/entry" phx-mounted={JS.ignore_attributes("open")}>
        <summary class="grid cursor-pointer list-none grid-cols-[2.25rem_minmax(0,1fr)_auto] gap-x-3.5 rounded-md ps-5 md:h-14 md:grid-cols-[2.25rem_minmax(0,1fr)_5.5rem_11rem] md:gap-x-4 md:pointer-fine:not-group-open/entry:hover:bg-grey-50 [&::-webkit-details-marker]:hidden">
          <span class={[
            "flex h-6 w-9 items-center justify-center self-center rounded-sm max-md:mbs-4 max-md:self-start",
            badge_tone_styles(@tone)
          ]}>
            <.tone_icon tone={@tone} class="size-4" />
          </span>
          <%!-- The line is cut as a whole, so its ellipsis takes the description's size and colour,
               as the line is cut within the description; the buyer keeps its own. --%>
          <span class={[
            "min-w-0 text-sm role-secondary max-md:py-4 md:self-center md:truncate",
            @tone == :problem && "text-brick-700",
            @tone != :problem && "text-grey-600"
          ]}>
            <span :if={@row.buyer} class="role-body text-black max-md:block max-md:truncate">
              {@row.buyer}
            </span>
            <span :if={!@row.buyer} class="text-sm role-secondary max-md:block max-md:truncate">
              {gettext("Stripe payment")}
            </span>
            <span class="max-md:mbs-0.5 max-md:block">
              <span :if={@row.kind} class="text-grey-600">{@row.kind} ·</span>
              {render_slot(@inner_block)}<span :if={@state != []}> · {render_slot(@state)}</span>
            </span>
          </span>
          <span class="flex items-center gap-1.5 font-light text-grey-800 tabular-nums max-md:hidden">
            {local_time(@row.at, "%H:%M")}
            <Lucideicons.chevron_down
              class="size-4 text-grey-500 group-open/entry:rotate-180 motion-safe:transition-transform"
              aria-hidden="true"
            />
          </span>
          <span class={[
            "flex flex-col items-end justify-center pe-5 role-amount whitespace-nowrap max-md:self-start max-md:ps-3 max-md:pbs-4 md:rounded-r-md md:ps-3 md:group-open/entry:rounded-br-none",
            @row.income? && "text-teal-800 md:bg-teal-200",
            !@row.income? && "text-rust-700 md:bg-rust-200"
          ]}>
            {@row.amount}
            <span class="text-sm role-secondary font-light md:hidden">{local_time(@row.at, "%H:%M")}</span>
          </span>
        </summary>
        <%!-- The panel continues the row's columns: a status dot under the badge for each step,
             the text on the buyer's edge, one text style, and the actions on the last line. --%>
        <div class="grid grid-cols-[2.25rem_minmax(0,1fr)] gap-x-3.5 gap-y-1 ps-5 pe-5 pbs-1 pbe-5 text-sm role-secondary md:gap-x-4">
          <p :if={@note} class="col-start-2">{@note}</p>
          <p :if={@reason} class="col-start-2 wrap-break-word text-grey-600">{@reason}</p>
          <ul :if={@details != []} class="col-span-2 grid grid-cols-subgrid gap-y-1">
            {render_slot(@details)}
          </ul>
          <div class="col-start-2 mbs-3 flex flex-wrap items-center gap-x-4 gap-y-2">
            {render_slot(@action)}
            <.link
              kind="unstyled"
              external={"https://dashboard.stripe.com/payments/#{@stripe_id}"}
              target="_blank"
              rel="noopener noreferrer"
              title={@stripe_id}
              class="inline-flex items-center gap-1 text-grey-600 transition-colors pointer-fine:hover:text-grey-900"
            >
              {gettext("Open in Stripe")}
              <Lucideicons.external_link class="size-3.5" aria-hidden="true" />
            </.link>
          </div>
        </div>
      </details>
    </li>
    """
  end

  defp badge_tone_styles(:done), do: "bg-moss-200 text-moss-700"
  defp badge_tone_styles(:waiting), do: "bg-grey-200 text-grey-700"
  defp badge_tone_styles(:problem), do: "bg-brick-200 text-brick-700"
  defp badge_tone_styles(:none), do: "bg-grey-100 text-grey-600"

  attr :tone, :atom, required: true
  attr :class, :string, default: "size-4"

  defp tone_icon(assigns) do
    ~H"""
    <Lucideicons.check :if={@tone == :done} class={@class} />
    <Lucideicons.clock :if={@tone == :waiting} class={@class} />
    <Lucideicons.circle_alert :if={@tone == :problem} class={@class} />
    <Lucideicons.minus :if={@tone == :none} class={@class} />
    """
  end

  # The explanation after a label's colon ("No invoice: Stripe charged no VAT, …"), as a
  # sentence of its own, since the verdict already stands above it.
  defp after_label(text) do
    case String.split(text, ": ", parts: 2) do
      [_label, rest] -> sentence_case(rest)
      [text] -> sentence_case(text)
    end
  end

  attr :tone, :atom, values: [:plain, :waiting, :problem], default: :plain
  slot :inner_block, required: true
  slot :detail

  # A line about the document, with a dot under the row's badge: green when it went fine, grey
  # while it waits, red when it failed.
  defp step(assigns) do
    ~H"""
    <li class="col-span-2 grid grid-cols-subgrid">
      <span
        class={["mbs-2.25 size-1.5 justify-self-center rounded-full", dot_tone_styles(@tone)]}
        aria-hidden="true"
      ></span>
      <span class={["min-w-0 wrap-break-word", @tone == :problem && "text-brick-700"]}>
        {render_slot(@inner_block)}
        <span :if={@detail != []} class="block text-grey-600">{render_slot(@detail)}</span>
      </span>
    </li>
    """
  end

  defp dot_tone_styles(:plain), do: "bg-moss-700"
  defp dot_tone_styles(:waiting), do: "bg-grey-300"
  defp dot_tone_styles(:problem), do: "bg-brick-700"

  attr :error, :string, required: true

  # The reason as Stripe, KSeF or Firmowid gave it, for the company or for support.
  defp reason(assigns) do
    ~H"""
    <span class="wrap-break-word">{@error}</span>
    """
  end

  attr :invoice, :map, required: true
  attr :label, :string, required: true

  defp invoice_link(assigns) do
    ~H"""
    <.link
      kind="unstyled"
      navigate={~p"/sprzedazowe/#{@invoice.id}"}
      class="text-grey-900 underline decoration-grey-300 underline-offset-3 transition-colors pointer-fine:hover:decoration-current"
    >
      {@label}
    </.link>
    """
  end

  attr :payment, :map, required: true

  attr :row, :map,
    required: true,
    doc: "What the row shows besides the outcome (see `entry_row/3`)."

  attr :myself, :any, required: true

  defp payment_outcome(%{payment: %{status: :invoiced}} = assigns) do
    ~H"""
    <.outcome
      row={@row}
      tone={invoice_tone(@payment.sales_invoice)}
      stripe_id={@payment.payment_intent_id}
    >
      {gettext("Invoice %{number}", number: @payment.sales_invoice.invoice_number)}
      <:state :if={invoice_exception(@payment.sales_invoice)}>
        {invoice_exception(@payment.sales_invoice)}
      </:state>
      <:details>
        <.step>
          <.invoice_link
            invoice={@payment.sales_invoice}
            label={gettext("Invoice %{number}", number: @payment.sales_invoice.invoice_number)}
          />
          {gettext("issued %{time}",
            time: local_time(@payment.sales_invoice.inserted_at, "%d.%m, %H:%M")
          )}
          <span :if={@payment.invoice_requested_at}>· {gettext("on request")}</span>
        </.step>
        <.ksef_step invoice={@payment.sales_invoice} />
        <.email_step invoice={@payment.sales_invoice} />
      </:details>
    </.outcome>
    """
  end

  defp payment_outcome(%{payment: %{status: :pending}} = assigns) do
    ~H"""
    <.outcome row={@row} tone={:waiting} stripe_id={@payment.payment_intent_id}>
      {gettext("Issuing the invoice")}
    </.outcome>
    """
  end

  defp payment_outcome(%{payment: %{status: :skipped}} = assigns) do
    ~H"""
    <.outcome
      row={@row}
      tone={:none}
      stripe_id={@payment.payment_intent_id}
      note={after_label(gettext("No invoice: a buyer without a tax ID or skip in the metadata"))}
    >
      {gettext("No invoice")}
      <:action><.request_invoice payment={@payment} myself={@myself} /></:action>
    </.outcome>
    """
  end

  defp payment_outcome(%{payment: %{status: :untaxed}} = assigns) do
    ~H"""
    <.outcome
      row={@row}
      tone={:problem}
      stripe_id={@payment.payment_intent_id}
      note={
        after_label(
          gettext("No invoice: Stripe charged no VAT, set the tax in Stripe and issue it by hand")
        )
      }
    >
      {gettext("Issue by hand")}
    </.outcome>
    """
  end

  defp payment_outcome(%{payment: %{status: :failed}} = assigns) do
    ~H"""
    <.outcome
      row={@row}
      tone={:problem}
      stripe_id={@payment.payment_intent_id}
      note={gettext("Fix the cause in Stripe and issue the invoice again, or issue it by hand.")}
      reason={@payment.error}
    >
      {gettext("The invoice could not be issued")}
      <:action><.request_invoice payment={@payment} myself={@myself} /></:action>
    </.outcome>
    """
  end

  attr :payment, :map, required: true
  attr :myself, :any, required: true

  # Issues the invoice whatever the settings and metadata say; for a failed payment it is the
  # retry, once the cause in Stripe is fixed.
  defp request_invoice(assigns) do
    ~H"""
    <.button
      type="button"
      variant="outline"
      size="small"
      phx-click="request_invoice"
      phx-value-id={@payment.id}
      phx-target={@myself}
      data-confirm={
        gettext("Issue the invoice of this payment? It goes to KSeF and cannot be taken back.")
      }
    >
      {gettext("Issue the invoice")}
    </.button>
    """
  end

  attr :refund, :map, required: true

  attr :row, :map,
    required: true,
    doc: "What the row shows besides the outcome (see `entry_row/3`)."

  defp refund_outcome(%{refund: %{status: :corrected}} = assigns) do
    ~H"""
    <.outcome
      row={@row}
      tone={invoice_tone(@refund.sales_invoice)}
      stripe_id={@refund.payment_intent_id}
    >
      {gettext("Correction %{number}", number: @refund.sales_invoice.invoice_number)}
      <:state :if={invoice_exception(@refund.sales_invoice)}>
        {invoice_exception(@refund.sales_invoice)}
      </:state>
      <:details>
        <.step>
          <span>
            <.invoice_link
              invoice={@refund.sales_invoice}
              label={gettext("Correction %{number}", number: @refund.sales_invoice.invoice_number)}
            />
            <.invoice_link
              invoice={@refund.stripe_payment.sales_invoice}
              label={
                gettext("of invoice %{number}",
                  number: @refund.stripe_payment.sales_invoice.invoice_number
                )
              }
            />
          </span>
        </.step>
        <.ksef_step invoice={@refund.sales_invoice} />
        <.email_step invoice={@refund.sales_invoice} />
      </:details>
    </.outcome>
    """
  end

  defp refund_outcome(%{refund: %{status: :pending}} = assigns) do
    ~H"""
    <.outcome
      row={@row}
      tone={:waiting}
      stripe_id={@refund.payment_intent_id}
      note={gettext("Waiting for the invoice to reach KSeF, then Firmowid corrects it")}
    >
      {gettext("Waiting for KSeF")}
    </.outcome>
    """
  end

  defp refund_outcome(%{refund: %{status: :skipped}} = assigns) do
    ~H"""
    <.outcome
      row={@row}
      tone={:none}
      stripe_id={@refund.payment_intent_id}
      note={after_label(gettext("No correction: the payment has no invoice"))}
    >
      {gettext("No correction")}
    </.outcome>
    """
  end

  defp refund_outcome(%{refund: %{status: :manual}} = assigns) do
    ~H"""
    <.outcome
      row={@row}
      tone={:problem}
      stripe_id={@refund.payment_intent_id}
      note={after_label(manual_reason(@refund.manual_reason))}
    >
      {gettext("Correct by hand")}
    </.outcome>
    """
  end

  defp refund_outcome(%{refund: %{status: :failed}} = assigns) do
    ~H"""
    <.outcome
      row={@row}
      tone={:problem}
      stripe_id={@refund.payment_intent_id}
      note={gettext("The correction could not be issued, correct the invoice by hand")}
      reason={@refund.error}
    >
      {gettext("Correct by hand")}
    </.outcome>
    """
  end

  # The worst of an issued invoice's steps: rejected by KSeF or an email that failed, then
  # waiting for KSeF, else done.
  defp invoice_tone(invoice) do
    cond do
      invoice.ksef_submission_status == :failed -> :problem
      match?(%{status: :failed}, last_delivery(invoice)) -> :problem
      invoice.ksef_submission_status == :submitted -> :done
      true -> :waiting
    end
  end

  # The few words after an issued invoice's number when it is not simply done; none on the
  # happy path.
  defp invoice_exception(invoice) do
    cond do
      invoice.ksef_submission_status == :failed -> gettext("Rejected by KSeF")
      match?(%{status: :failed}, last_delivery(invoice)) -> gettext("Email not sent")
      invoice.ksef_submission_status == :submitted -> nil
      true -> gettext("Waiting for KSeF")
    end
  end

  defp last_delivery(%{email_deliveries: deliveries}),
    do: deliveries |> Enum.sort_by(& &1.inserted_at, DateTime) |> List.last()

  attr :invoice, :map, required: true

  defp ksef_step(%{invoice: %{ksef_submission_status: :submitted}} = assigns) do
    ~H"""
    <.step>
      {gettext("KSeF ID")} <span class="text-grey-900">{@invoice.ksef_number}</span>
    </.step>
    """
  end

  defp ksef_step(%{invoice: %{ksef_submission_status: :failed}} = assigns) do
    ~H"""
    <.step tone={:problem}>
      {gettext("Rejected by KSeF:")}
      <.link
        kind="unstyled"
        navigate={~p"/sprzedazowe/#{@invoice.id}"}
        class="underline decoration-brick-300 underline-offset-3 transition-colors pointer-fine:hover:decoration-current"
      >
        {gettext("fix the invoice")}
      </.link>
    </.step>
    """
  end

  defp ksef_step(assigns) do
    ~H"""
    <.step tone={:waiting}>{gettext("Waiting for KSeF")}</.step>
    """
  end

  attr :invoice, :map, required: true

  # A Polish company receives its invoice from KSeF; any other buyer by email, once KSeF
  # accepted it, when Stripe knows the address.
  defp email_step(%{invoice: %{buyer_type: :company, buyer_country: "PL"}} = assigns) do
    ~H"""
    <.step>{gettext("The buyer receives it from KSeF")}</.step>
    """
  end

  defp email_step(%{invoice: %{should_send_emails: false}} = assigns) do
    ~H"""
    <.step>{gettext("Not sent: Stripe has no email of the buyer")}</.step>
    """
  end

  defp email_step(assigns) do
    assigns = assign(assigns, :delivery, last_delivery(assigns.invoice))

    ~H"""
    <%= case @delivery do %>
      <% %{status: :sent} -> %>
        <.step>
          {gettext("Sent to %{email} %{time}",
            email: @delivery.recipient_email,
            time: local_time(@delivery.sent_at, "%d.%m, %H:%M")
          )}
        </.step>
      <% %{status: :failed} -> %>
        <.step tone={:problem}>
          {gettext("The email to %{email} failed", email: @delivery.recipient_email)}
          <:detail><.reason error={@delivery.error_message} /></:detail>
        </.step>
      <% nil -> %>
        <.step tone={:waiting}>
          {gettext("Goes to %{email} once KSeF accepts it", email: @invoice.buyer_email)}
        </.step>
    <% end %>
    """
  end

  defp manual_reason(:no_invoice), do: gettext("correct the invoice by hand: Firmowid did not issue it")

  defp manual_reason(:no_credit_note),
    do: gettext("correct the invoice by hand: Stripe does not say which lines went back without a credit note")

  defp manual_reason(:credit_note_lines),
    do: gettext("correct the invoice by hand: the credit note has lines the invoice does not have")

  defp manual_reason(:advance_invoice),
    do: gettext("correct the invoice by hand: Firmowid does not correct advance invoices")

  attr :key, :string, required: true
  attr :error, :string, default: nil
  attr :permissions, :list, required: true

  attr :install_url, :string,
    default: nil,
    doc: "The Firmowid app's installation link, when the app is configured."

  attr :myself, :any, required: true

  defp key_flow(assigns) do
    ~H"""
    <div class={["flex w-full max-w-xl flex-col gap-8", @install_url && "mx-auto"]}>
      <p class={["role-body text-grey-700", @install_url && "text-center"]}>
        {gettext(
          "Connect Stripe and every successful payment from then on becomes an invoice issued as paid and sent to KSeF. Payments made before the connection get no invoices."
        )}
      </p>

      <div :if={@install_url} id="stripe-app-flow" class="flex justify-center">
        <.link kind="button" variant="special" size="big" external={@install_url}>
          {gettext("Connect with Stripe")}
        </.link>
      </div>

      <details
        :if={@install_url}
        id="stripe-key-option"
        class="group"
        phx-mounted={JS.ignore_attributes("open")}
      >
        <summary class="flex cursor-pointer list-none items-center justify-center gap-1.5 text-sm font-medium text-grey-700 pointer-fine:hover:text-grey-900 [&::-webkit-details-marker]:hidden">
          {gettext("Connect with a restricted key instead")}
          <Lucideicons.chevron_down
            class="size-4 flex-none group-open:rotate-180 motion-safe:transition-transform"
            aria-hidden="true"
          />
        </summary>
        <.key_steps
          key={@key}
          error={@error}
          permissions={@permissions}
          myself={@myself}
          class="mbs-6"
        />
      </details>

      <.key_steps
        :if={!@install_url}
        key={@key}
        error={@error}
        permissions={@permissions}
        myself={@myself}
      />
    </div>
    """
  end

  attr :key, :string, required: true
  attr :error, :string, default: nil
  attr :permissions, :list, required: true
  attr :myself, :any, required: true
  attr :class, :string, default: nil

  defp key_steps(assigns) do
    ~H"""
    <ol id="stripe-key-flow" class={["space-y-6", @class]}>
      <.integration_step number={1}>
        <:title>{gettext("Create a restricted key in Stripe")}</:title>
        <:content>
          <p>
            <.stripe_keys_sentence text={
              gettext("Open __LINK__ and create a restricted key that can only read:")
            } />
          </p>
          <p class="mbs-2 text-grey-900">{Enum.join(@permissions, ", ")}</p>
        </:content>
      </.integration_step>

      <.integration_step number={2} content_class="mbs-3">
        <:title><label for="stripe-key">{gettext("Paste the key")}</label></:title>
        <:content>
          <form
            id="stripe-key-form"
            phx-change="validate"
            phx-submit="connect"
            phx-target={@myself}
            class="space-y-4"
          >
            <.input
              type="password"
              id="stripe-key"
              name="key"
              value={@key}
              placeholder="rk_live_…"
              autocomplete="off"
              input_class="w-full"
              errors={if(@error, do: [""], else: [])}
              show_error={false}
            />
            <p :if={@error} id="stripe-key-error" class="role-body text-brick-700">{@error}</p>
            <div class="flex justify-end">
              <.button
                type="submit"
                variant="special"
                size="small"
                phx-disable-with={gettext("Checking the key…")}
              >
                {gettext("Connect with the key")}
              </.button>
            </div>
          </form>
        </:content>
      </.integration_step>
    </ol>
    """
  end

  # The way of one payment, with made-up data: from Stripe to an invoice and on to KSeF.
  defp payment_flow(assigns) do
    ~H"""
    <aside
      id="stripe-payment-flow"
      class="flex flex-col gap-5 rounded-md bg-white p-5 lg:-mbs-24"
    >
      <h2 class="role-tile-title">{gettext("What happens to a payment")}</h2>
      <ol class="flex flex-col">
        <.flow_step title={gettext("The customer pays in Stripe")}>
          <:icon>
            <span class="grid size-8 place-items-center rounded-md bg-[#635bff] p-1.5 text-white">
              <svg viewBox="0 0 24 24" fill="currentColor" class="size-full" aria-hidden="true">
                <path d="M13.976 9.15c-2.172-.806-3.356-1.426-3.356-2.409 0-.831.683-1.305 1.901-1.305 2.227 0 4.515.858 6.09 1.631l.89-5.494C18.252.975 15.697 0 12.165 0 9.667 0 7.589.654 6.104 1.872 4.56 3.147 3.757 4.992 3.757 7.218c0 4.039 2.467 5.76 6.476 7.219 2.585.92 3.445 1.574 3.445 2.583 0 .98-.84 1.545-2.354 1.545-1.875 0-4.965-.921-6.99-2.109l-.9 5.555C5.175 22.99 8.385 24 11.714 24c2.641 0 4.843-.624 6.328-1.813 1.664-1.305 2.525-3.236 2.525-5.732 0-4.128-2.524-5.851-6.594-7.305h.003z" />
              </svg>
            </span>
          </:icon>
          <span class="flex justify-between gap-3">
            <span>Acme Sp. z o.o.</span><span class="text-grey-900 tabular-nums">123,00 zł</span>
          </span>
        </.flow_step>
        <.flow_step title={gettext("Firmowid issues the invoice")}>
          <:icon>
            <span class="grid size-8 place-items-center rounded-md bg-teal-200 text-teal-900">
              <.figma_icon name="faktury" class="size-4.5" />
            </span>
          </:icon>
          <span class="flex items-center justify-between gap-3">
            <span class="tabular-nums">{gettext("Invoice %{number}", number: "19/11/2026")}</span>
            <.badge tone="sales">{pgettext("issued invoice", "Paid")}</.badge>
          </span>
        </.flow_step>
        <.flow_step title={gettext("The invoice goes to KSeF")} last>
          <:icon>
            <span class="grid size-8 place-items-center rounded-md bg-moss-200 text-moss-900">
              <.figma_icon name="check" class="size-4.5" />
            </span>
          </:icon>
          <.badge tone="success">{gettext("Accepted by KSeF")}</.badge>
        </.flow_step>
      </ol>
      <.limits />
    </aside>
    """
  end

  # How one payment overrides the choice for buyers without a tax ID through its metadata.
  defp invoice_metadata(assigns) do
    assigns =
      assign(assigns,
        intro:
          "A single payment overrides this choice with the %{key} metadata of its PaymentIntent, Checkout Session, Stripe invoice or of the products it sold:"
          |> gettext(key: "__KEY__")
          |> String.split("__KEY__", parts: 2)
          |> List.to_tuple()
      )

    ~H"""
    <div id="stripe-invoice-metadata" class="flex flex-col gap-1.5 text-sm role-secondary">
      <p>{elem(@intro, 0)}<.metadata_code>firmowid_invoice</.metadata_code>{elem(@intro, 1)}</p>
      <ul class="flex list-disc flex-col gap-1.5 ps-5">
        <li>
          <.metadata_code>issue</.metadata_code>
          {gettext("issues the invoice, also to a buyer without a tax ID")}
        </li>
        <li>
          <.metadata_code>skip</.metadata_code>
          {gettext("issues no invoice, also to a company")}
        </li>
        <li>
          {gettext(
            "The payment's own value wins over its products'. Products with different values stop the payment with an error."
          )}
        </li>
        <li>
          {gettext(
            "Any other value stops the payment with an error, so no invoice reaches KSeF by mistake."
          )}
        </li>
      </ul>
    </div>
    """
  end

  # What a shop with its own checkout sends to Stripe so its payments get their products as lines.
  defp own_checkout(assigns) do
    assigns =
      assign(assigns,
        intro:
          "A payment from your own checkout, a PaymentIntent without a Stripe invoice or Checkout, takes its invoice lines from %{field}:"
          |> gettext(field: "__FIELD__")
          |> String.split("__FIELD__", parts: 2)
          |> List.to_tuple()
      )

    ~H"""
    <div id="stripe-own-checkout" class="flex flex-col gap-1.5 text-sm role-secondary">
      <p>
        {elem(@intro, 0)}<.metadata_code>amount_details.line_items</.metadata_code>{elem(@intro, 1)}
      </p>
      <ul class="flex list-disc flex-col gap-1.5 ps-5">
        <li>{gettext("Send each product with its net unit price and its tax amount.")}</li>
        <li>{gettext("Send shipping as a line too, with its tax.")}</li>
        <li>
          {gettext(
            "Stripe accepts only whole quantities: send a fractional quantity as 1 and write it in the product name, for example “Coffee 1.5 kg”."
          )}
        </li>
      </ul>
    </div>
    """
  end

  slot :inner_block, required: true

  defp metadata_code(assigns) do
    ~H"""
    <code class="rounded-sm bg-grey-100 px-1 py-0.5 font-mono text-xs text-grey-900">{render_slot(
      @inner_block
    )}</code>
    """
  end

  # What the integration does not invoice, so the company knows before and after connecting
  # which invoices stay its own work.
  defp limits(assigns) do
    ~H"""
    <div id="stripe-limits" class="flex flex-col gap-2">
      <h2 class="role-tile-title">{gettext("Issue these invoices by hand")}</h2>
      <.limit_items />
    </div>
    """
  end

  defp limit_items(assigns) do
    ~H"""
    <ul class="flex list-disc flex-col gap-1.5 ps-5 role-body text-grey-700">
      <li>
        {gettext(
          "Partial refunds without a credit note: Stripe does not say which lines went back. Refund a Stripe invoice with a credit note."
        )}
      </li>
      <li>
        {gettext(
          "Payments Stripe charged no VAT on. Set tax rates in Stripe; Checkout taxes shipping only with Stripe Tax."
        )}
      </li>
    </ul>
    """
  end

  attr :title, :string, required: true
  attr :last, :boolean, default: false
  slot :icon, required: true
  slot :inner_block, required: true

  defp flow_step(assigns) do
    ~H"""
    <li class={["relative grid grid-cols-[2rem_minmax(0,1fr)] gap-x-3", !@last && "pbe-6"]}>
      <span :if={!@last} class="absolute top-9 bottom-1 left-4 w-px bg-grey-200" aria-hidden="true"></span>
      {render_slot(@icon)}
      <span class="flex flex-col gap-1.5 pbs-1">
        <span class="role-card-title-dense">{@title}</span>
        <span class="role-body text-grey-700">{render_slot(@inner_block)}</span>
      </span>
    </li>
    """
  end

  attr :name, :string, required: true
  attr :value, :string, required: true
  attr :checked, :boolean, required: true
  attr :label, :string, required: true
  attr :description, :string, required: true

  # A radio with its consequence underneath, like the role choice in the team settings.
  defp radio_option(assigns) do
    ~H"""
    <label class="flex cursor-pointer items-start gap-3">
      <input
        type="radio"
        name={@name}
        value={@value}
        checked={@checked}
        class="mbs-0.5 size-5 shrink-0 cursor-pointer appearance-none rounded-full border-2 border-grey-300 bg-white checked:border-6 checked:border-grey-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-grey-900"
      />
      <span class="flex flex-col gap-0.5">
        <span class="role-card-title-dense">{@label}</span>
        <span class="text-sm role-secondary">{@description}</span>
      </span>
    </label>
    """
  end

  attr :text, :string, required: true, doc: "Translated sentence with a `__LINK__` marker."

  defp stripe_keys_sentence(assigns) do
    assigns = assign(assigns, :parts, String.split(assigns.text, "__LINK__", parts: 2))

    ~H"""
    <span phx-no-format>{List.first(@parts)}<.link
        kind="unstyled"
        external="https://dashboard.stripe.com/apikeys"
        target="_blank"
        rel="noopener noreferrer"
        class="inline-flex font-medium text-grey-900 underline underline-offset-2"
      >{gettext("API keys in Stripe")}</.link>{List.last(@parts)}</span>
    """
  end
end
