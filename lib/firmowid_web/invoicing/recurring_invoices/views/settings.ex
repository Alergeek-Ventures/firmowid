defmodule FirmowidWeb.Invoicing.RecurringInvoices.Views.Settings do
  @moduledoc """
  The settings of a cycle: what every invoice still to come takes from it, with a preview of what a
  change does to each, and pausing, resuming or ending it.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Alert
  import FirmowidWeb.Invoicing.FormHelpers, only: [error_text: 1]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.RecurringInvoice
  alias Firmowid.Invoicing.RecurringInvoice.Occurrences
  alias Firmowid.LocalDate
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Invoicing.Components.InvoicePage
  alias FirmowidWeb.Invoicing.Components.Recurrence
  alias FirmowidWeb.Invoicing.ExpectedInvoices.Components.PlannedInvoiceForm
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias Phoenix.Socket.Broadcast

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    scope = socket.assigns.ash_scope

    case Invoicing.get_recurring_invoice(id, scope: scope, load: [:buyer_display_name_label]) do
      {:ok, cycle} ->
        if connected?(socket) do
          for topic <-
                ~w(recurring_invoice:updated expected_invoice:updated expected_invoice:destroyed),
              do: Endpoint.subscribe("#{topic}:#{scope.tenant}")
        end

        {:ok,
         socket
         |> assign(
           page_title: gettext("Cycle settings"),
           no_padding: true,
           can_write?: Ash.can?({cycle, :pause}, scope),
           bank_accounts: Finances.list_bank_accounts!(scope: scope),
           cycle: cycle
         )
         |> load_occurrences()
         |> start_form()}

      {:error, _not_found} ->
        raise Ecto.NoResultsError, queryable: RecurringInvoice
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="recurring-invoice-settings" class="flex flex-col gap-6 px-4 pt-8 pb-12 lg:px-8">
      <header class="flex flex-wrap items-end justify-between gap-4">
        <div class="flex min-w-0 flex-col gap-1">
          <nav
            class="flex items-center gap-1.5 text-sm text-grey-600"
            aria-label={gettext("Breadcrumb")}
          >
            <.link
              kind="unstyled"
              navigate={Navigation.invoices_list_path()}
              class="font-medium text-grey-700 hover:text-grey-900"
            >
              {gettext("Invoices")}
            </.link>
            <span class="text-grey-400" aria-hidden="true">/</span>
            <span class="truncate">{@cycle.buyer_display_name_label}</span>
          </nav>
          <h1 class="text-3xl/tight font-bold text-grey-900 max-lg:text-2xl/tight">
            {gettext("Cycle settings")}
          </h1>
        </div>
      </header>

      <%= cond do %>
        <% state(@cycle, @occurrences) == :running and @can_write? -> %>
          <div class="grid items-start gap-6 xl:grid-cols-[minmax(0,2fr)_minmax(0,1fr)]">
            <.settings_form {assigns} />
            <InvoicePage.panel id="cycle-changes" title={gettext("What will change")}>
              <ul class="flex flex-col divide-y divide-grey-100 text-sm">
                <li
                  :for={row <- @plan}
                  class="flex items-center justify-between gap-4 py-2.5 first:pt-0 last:pb-0"
                >
                  <span class="flex min-w-0 flex-col">
                    <span class="font-medium text-grey-900">{Recurrence.short_date(row.date)}</span>
                    <span class="text-grey-600">{row.note}</span>
                  </span>
                  <span class="flex flex-wrap items-center justify-end gap-x-2 tabular-nums">
                    <s :if={row.before} class="text-grey-600">{Money.to_string!(row.before)}</s>
                    <span
                      :if={row.amount}
                      class={[if(row.before, do: "font-medium text-teal-700", else: "text-grey-900")]}
                    >
                      {Money.to_string!(row.amount)}
                    </span>
                  </span>
                </li>
              </ul>
              <InvoicePage.panel_text :if={@plan == []}>
                {gettext("The cycle has no invoices planned for the next three months.")}
              </InvoicePage.panel_text>
            </InvoicePage.panel>
          </div>
        <% true -> %>
          <.stopped_notice {assigns} />
          <div class="grid items-start gap-6 lg:grid-cols-2">
            <InvoicePage.panel
              :if={@issued != []}
              id="cycle-issued"
              title={pgettext("invoices", "Issued")}
            >
              <Recurrence.occurrence_list id="cycle-issued-list" occurrences={@issued} />
            </InvoicePage.panel>
            <InvoicePage.panel
              :if={@open != []}
              id="cycle-open"
              title={
                if(@cycle.paused_on, do: gettext("After resuming today"), else: gettext("Planned"))
              }
            >
              <Recurrence.occurrence_list id="cycle-open-list" occurrences={@open} />
            </InvoicePage.panel>
          </div>
      <% end %>
    </div>
    """
  end

  defp stopped_notice(assigns) do
    ~H"""
    <InvoicePage.panel id="cycle-state" title={state_title(@cycle, @occurrences)}>
      <InvoicePage.panel_text>{state_text(@cycle, @occurrences)}</InvoicePage.panel_text>
      <div :if={@cycle.paused_on && @can_write?} class="flex flex-wrap gap-3">
        <.button id="resume-cycle" type="button" variant="primary" accent="teal" phx-click="resume">
          {gettext("Resume the cycle")}
        </.button>
        <.finish_button />
      </div>
    </InvoicePage.panel>
    """
  end

  defp finish_button(assigns) do
    ~H"""
    <.button
      id="finish-cycle"
      type="button"
      variant="tertiary"
      phx-click="finish"
      data-confirm={
        gettext("End the cycle? Its forecasts disappear, and the invoices already issued stay.")
      }
    >
      {gettext("End the cycle")}
    </.button>
    """
  end

  defp settings_form(assigns) do
    ~H"""
    <form id="cycle-form" phx-change="validate" phx-submit="save" class="flex flex-col gap-6">
      <div class="flex flex-col gap-6 rounded-sm bg-white p-4 sm:p-6">
        <div class="grid grid-cols-2 gap-4 sm:grid-cols-3">
          <.input
            id="cycle-rhythm"
            name="form[rhythm]"
            type="select"
            label={gettext("Rhythm")}
            value={@params["rhythm"]}
            options={Recurrence.rhythm_options()}
          />
          <.input
            id="cycle-day"
            name="form[issue_day]"
            type="select"
            label={gettext("Day of issue")}
            value={@params["issue_day"]}
            options={Recurrence.day_options()}
          />
          <div class="flex flex-col gap-1.5 max-sm:col-span-2">
            <.input
              id="cycle-ends-on"
              name="form[ends_on]"
              type="date"
              label={gettext("Last invoice by")}
              value={@params["ends_on"]}
              min={LocalDate.today()}
              aria-describedby="cycle-ends-on-hint"
              class="w-full"
            />
            <p id="cycle-ends-on-hint" class="text-sm text-grey-600">
              {gettext("Leave empty to repeat without an end.")}
            </p>
          </div>
        </div>
        <div class="flex flex-col gap-2">
          <PlannedInvoiceForm.items
            params={@params}
            planned={@cycle}
            show_vat={@current_org.is_vat_payer}
          />
          <p class="text-sm text-grey-600">
            {gettext(
              "Put [miesiąc] or [poprzedni miesiąc] in an item name, and each invoice gets its own month there."
            )}
          </p>
        </div>
        <div class="grid gap-4 sm:grid-cols-3">
          <PlannedInvoiceForm.payment
            params={@params}
            planned={@cycle}
            bank_accounts={@bank_accounts}
          />
          <.input
            :if={@start_options != []}
            id="cycle-changes-from"
            name="form[changes_from]"
            type="select"
            label={gettext("Changes apply from")}
            value={@params["changes_from"]}
            options={@start_options}
          />
        </div>
        <Recurrence.issuing_choice
          id="cycle-issuing"
          name="form[automatic]"
          automatic?={@params["automatic"] == "true"}
        />
        <PlannedInvoiceForm.note params={@params} />
      </div>
      <.alert :if={@error} id="cycle-error" tone="danger">{@error}</.alert>
      <div class="flex flex-wrap items-center gap-3">
        <.button id="pause-cycle" type="button" variant="outline" phx-click="pause">
          {gettext("Pause the cycle")}
        </.button>
        <.finish_button />
        <.button
          id="save-cycle"
          type="submit"
          variant="primary"
          accent="teal"
          class="sm:ml-auto"
          phx-disable-with={gettext("Saving...")}
        >
          {gettext("Save settings")}
        </.button>
      </div>
    </form>
    """
  end

  @impl true
  def handle_event("validate", %{"form" => submitted}, socket),
    do: {:noreply, preview(socket, PlannedInvoiceForm.merge(socket.assigns.params, submitted))}

  def handle_event("add_item", _params, socket),
    do: {:noreply, assign(socket, :params, PlannedInvoiceForm.add_item(socket.assigns.params))}

  def handle_event("remove_item", %{"index" => index}, socket) do
    params = PlannedInvoiceForm.remove_item(socket.assigns.params, String.to_integer(index))
    {:noreply, preview(socket, params)}
  end

  def handle_event("save", %{"form" => submitted}, socket) do
    params = PlannedInvoiceForm.merge(socket.assigns.params, submitted)
    {input, extra} = to_input(params)

    case Invoicing.update_recurring_invoice(socket.assigns.cycle, input, extra, scope: socket.assigns.ash_scope) do
      {:ok, _cycle} ->
        {:noreply,
         socket
         |> reload()
         |> start_form()
         |> put_flash(:success, gettext("The cycle was changed."))}

      {:error, error} ->
        {:noreply, assign(socket, params: params, error: error_text(error))}
    end
  end

  def handle_event("pause", _params, socket),
    do: run(socket, &Invoicing.pause_recurring_invoice/2, gettext("The cycle was paused."))

  def handle_event("resume", _params, socket),
    do: run(socket, &Invoicing.resume_recurring_invoice/2, gettext("The cycle was resumed."))

  def handle_event("finish", _params, socket),
    do: run(socket, &Invoicing.finish_recurring_invoice/2, gettext("The cycle was ended."))

  # Someone else's change refreshes what is planned, and leaves what is being typed.
  @impl true
  def handle_info(%Broadcast{}, socket) do
    socket = reload(socket)
    {:noreply, preview(socket, socket.assigns.params)}
  end

  defp run(socket, action, message) do
    case action.(socket.assigns.cycle, scope: socket.assigns.ash_scope) do
      {:ok, _cycle} ->
        {:noreply, socket |> reload() |> start_form() |> put_flash(:success, message)}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, error_text(error))}
    end
  end

  defp reload(socket) do
    cycle =
      Invoicing.get_recurring_invoice!(socket.assigns.cycle.id,
        scope: socket.assigns.ash_scope,
        load: [:buyer_display_name_label]
      )

    socket |> assign(:cycle, cycle) |> load_occurrences()
  end

  defp load_occurrences(socket) do
    occurrences =
      Invoicing.list_expected_invoices!(%{},
        scope: socket.assigns.ash_scope,
        load: Recurrence.loads(),
        page: false,
        query: [filter: [recurring_invoice_id: socket.assigns.cycle.id]]
      )

    today = LocalDate.today()

    open =
      Enum.filter(
        occurrences,
        &(Occurrences.open?(&1) and
            (not Date.before?(&1.issue_date, today) or
               overdue_before_pause?(&1, socket.assigns.cycle)))
      )

    assign(socket,
      occurrences: occurrences,
      open: open,
      issued: occurrences |> Enum.filter(& &1.sales_invoice) |> Enum.take(-6),
      start_options: start_options(socket.assigns.cycle, open, today)
    )
  end

  # Resuming brings these back too, see `Occurrences.skip_missed/3`.
  defp overdue_before_pause?(_occurrence, %{paused_on: nil}), do: false

  defp overdue_before_pause?(occurrence, cycle), do: Date.before?(occurrence.issue_date, cycle.paused_on)

  # The days a change may apply from. One moved by hand past the horizon would leave the months before
  # it without an invoice. The start of the last change stays, also when no forecast falls on it now.
  defp start_options(cycle, open, today) do
    saved =
      if cycle.changes_from && Date.after?(cycle.changes_from, today),
        do: [cycle.changes_from],
        else: []

    planned =
      for %{issue_date: date} <- open, not Date.after?(date, Occurrences.horizon()), do: date

    (saved ++ planned)
    |> Enum.uniq()
    |> Enum.sort(Date)
    |> Enum.map(&{Recurrence.full_date(&1), Date.to_iso8601(&1)})
  end

  defp start_form(socket) do
    cycle = socket.assigns.cycle

    params =
      cycle
      |> PlannedInvoiceForm.params()
      |> Map.merge(%{
        "rhythm" => to_string(cycle.rhythm),
        "issue_day" => to_string(cycle.issue_day),
        "ends_on" => to_string(cycle.ends_on),
        "automatic" => to_string(cycle.automatic_from != nil),
        "saved_automatic" => to_string(cycle.automatic_from != nil),
        "changes_from" => start_from(cycle, Enum.map(socket.assigns.start_options, &elem(&1, 1)))
      })

    assign(socket,
      params: params,
      error: nil,
      plan: plan(%{cycle | changes_from: changes_from(params)}, socket)
    )
  end

  # The last change still to come stays the start, so another one does not bring it forward.
  defp start_from(cycle, dates) do
    saved = to_string(cycle.changes_from)
    if saved in dates, do: saved, else: List.first(dates, "")
  end

  defp preview(socket, params) do
    {input, extra} = to_input(params)

    changeset =
      Invoicing.changeset_to_update_recurring_invoice(socket.assigns.cycle, input, extra, scope: socket.assigns.ash_scope)

    case Ash.Changeset.apply_attributes(changeset) do
      {:ok, changed} ->
        assign(socket, params: params, error: nil, plan: plan(changed, socket))

      {:error, changeset} ->
        assign(socket, params: params, error: error_text(changeset.errors))
    end
  end

  defp to_input(params) do
    {input, cleared} = PlannedInvoiceForm.to_input(params)
    ends_on = if params["ends_on"] != "", do: params["ends_on"]

    {input,
     %{
       rhythm: params["rhythm"],
       issue_day: params["issue_day"],
       ends_on: ends_on,
       # Only when changed here, so an open page does not bring back what another person switched off.
       automatic: if(params["automatic"] != params["saved_automatic"], do: params["automatic"] == "true"),
       changes_from: changes_from(params),
       cleared: cleared
     }}
  end

  defp changes_from(params) do
    case Date.from_iso8601(params["changes_from"] || "") do
      {:ok, date} -> date
      {:error, _none} -> nil
    end
  end

  defp plan(cycle, socket) do
    add? = PlanCatalog.includes?(socket.assigns.current_org.billing_plan, :expected_invoices)

    for {action, period, occurrence} <- Occurrences.plan(cycle, socket.assigns.occurrences),
        action != :add or add? do
      planned = Occurrences.planned(cycle, period)

      row(action, occurrence, planned)
    end
  end

  defp row(:add, nil, planned),
    do: %{date: planned.issue_date, amount: planned.amount, before: nil, note: gettext("New forecast")}

  defp row(:remove, occurrence, _planned),
    do: %{date: occurrence.issue_date, amount: nil, before: occurrence.amount, note: gettext("Disappears")}

  defp row(:edited, occurrence, _planned), do: kept(occurrence, gettext("Changed manually, stays as it is"))

  defp row(:earlier, occurrence, _planned), do: kept(occurrence, gettext("Before the change applies"))

  defp row(:follow, occurrence, planned) do
    amount? = not Money.equal?(occurrence.amount, planned.amount)
    date? = occurrence.issue_date != planned.issue_date

    note =
      cond do
        date? ->
          gettext("New date, instead of %{date}",
            date: Recurrence.short_date(occurrence.issue_date)
          )

        amount? ->
          gettext("New amount")

        true ->
          gettext("Forecast")
      end

    %{
      date: planned.issue_date,
      amount: planned.amount,
      before: if(amount?, do: occurrence.amount),
      note: note
    }
  end

  defp kept(occurrence, note), do: %{date: occurrence.issue_date, amount: occurrence.amount, before: nil, note: note}

  defp state(%{paused_on: %Date{}}, _occurrences), do: :paused

  defp state(%{ends_on: %Date{} = ends_on}, occurrences) do
    if Date.before?(ends_on, LocalDate.today()) and
         not Enum.any?(occurrences, &Occurrences.open?/1),
       do: :ended,
       else: :running
  end

  defp state(_endless, _occurrences), do: :running

  defp state_title(cycle, occurrences) do
    case state(cycle, occurrences) do
      :paused ->
        gettext("The cycle has been paused since %{date}",
          date: Recurrence.full_date(cycle.paused_on)
        )

      :ended ->
        gettext("The cycle ended on %{date}", date: Recurrence.full_date(cycle.ends_on))

      :running ->
        gettext("The cycle is running")
    end
  end

  defp state_text(cycle, occurrences) do
    case state(cycle, occurrences) do
      :paused ->
        gettext("Its forecasts left the invoice list. Invoices for the skipped months will not be issued afterwards.")

      :ended ->
        gettext("To repeat the invoice again, issue a new one and choose its rhythm.")

      :running ->
        Recurrence.summary(cycle)
    end
  end
end
