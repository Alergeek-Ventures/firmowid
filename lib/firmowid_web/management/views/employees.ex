defmodule FirmowidWeb.Management.Views.Employees do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Badge
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.EmptyState
  import FirmowidWeb.DesignSystem.Components.Menu
  import FirmowidWeb.DesignSystem.Components.Tooltip
  import FirmowidWeb.HoursRecord.Components.Status, only: [hours_record_status: 1]
  import FirmowidWeb.Inbox.Components.TeamPresence, only: [office_panel: 1]
  import FirmowidWeb.Management.Components.ListToolbar
  import FirmowidWeb.Management.Components.Roles
  import Phoenix.Component, except: [link: 1]

  alias Ash.Error.Invalid
  alias Ash.Notifier.Notification
  alias Firmowid.Blobs.Blob
  alias Firmowid.Core
  alias Firmowid.Core.UserRole
  alias Firmowid.Payroll
  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.Session
  alias FirmowidUI.Components.Inputs
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Infrastructure.Utilities.PosthogBusinessEvents
  alias FirmowidWeb.Management.Utilities.Navigation
  alias FirmowidWeb.Payroll.Components.MonthlyPayout
  alias FirmowidWeb.Payroll.Components.PayoutEstimates
  alias FirmowidWeb.Search.Utilities.SearchIndex
  alias FirmowidWeb.Timetracker.Utilities.Navigation, as: TimetrackerNavigation
  alias FirmowidWeb.Transfers.Utilities.Navigation, as: TransfersNavigation
  alias Phoenix.Socket.Broadcast

  on_mount {FirmowidWeb.Infrastructure.Hooks.RequireAdmin, :default}

  @invite_load [issued_by: [:email]]

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.ash_scope
    active_months = Timetracker.months_with_sessions(%{}, scope)

    if connected?(socket) do
      Endpoint.subscribe("member:joined:#{scope.tenant}")
      Endpoint.subscribe("blob:updated:#{scope.tenant}")
    end

    socket =
      socket
      |> assign(:page_title, gettext("Employee management"))
      # The page spaces itself, as in the design (see `employees.html.heex`).
      |> assign(:no_padding, true)
      |> assign(:view, :standard)
      |> assign(:active_months, active_months)
      |> assign(
        :editable_months,
        [Date.beginning_of_month(Date.utc_today())]
      )
      |> assign(:selected_member, nil)
      |> assign(:impersonated?, not is_nil(Core.impersonator_id(socket.assigns.current_user)))
      # Who works today, beside the table on wide screens; the day of the
      # browser's time zone, as in the inbox where members mark their workplace.
      |> assign(
        :presence,
        socket.assigns.timezone
        |> DateTime.now!()
        |> DateTime.to_date()
        |> Session.team_presence!(scope: scope)
      )
      |> assign_invites()
      |> assign_form()
      |> assign(:typed_rates, %{})

    {:ok, socket}
  end

  @impl true
  # Joining uses up the invitation, so it leaves the active ones too.
  def handle_info(%Broadcast{topic: "member:joined:" <> _tenant}, socket) do
    {:noreply, socket |> assign_employees() |> assign_invites()}
  end

  def handle_info(
        %Broadcast{
          payload: %Notification{
            resource: Blob,
            data: %{processing_target: :employment_contract, processing_state: :succeeded}
          }
        },
        socket
      ) do
    {:noreply, assign_employees(socket)}
  end

  def handle_info(%Broadcast{topic: "blob:updated:" <> _tenant}, socket), do: {:noreply, socket}

  @impl true
  def handle_params(params, _uri, socket) do
    params = Navigation.employees_params(params)
    selected_date = Navigation.parse_month(params)

    disable_editing =
      selected_date not in socket.assigns.editable_months and socket.assigns.view == :wage_editor

    # Rates typed for one month do not carry over to another.
    socket =
      if socket.assigns[:selected_date] == selected_date,
        do: socket,
        else: assign(socket, :typed_rates, %{})

    socket =
      socket
      |> assign(:params, params)
      |> assign(:selected_date, selected_date)
      |> assign(:search, params["szukaj"] || "")
      |> assign_employees()
      |> assign(
        :view,
        cond do
          # The archive shows no payroll, so its switch is off and disabled.
          socket.assigns.live_action == :archive -> :standard
          disable_editing -> :wages
          true -> socket.assigns.view
        end
      )
      |> assign_form()

    {:noreply, socket}
  end

  defp assign_employees(%{assigns: %{selected_date: date, search: search, ash_scope: scope}} = socket) do
    # 1. Memberships, narrowed to the search phrase. A closed account keeps its
    # membership, so the archive shows the person even without an account.
    list_filters =
      case socket.assigns.live_action do
        :index -> %{status: :active}
        :archive -> %{status: :archived}
      end

    members =
      Core.list_management_members!(list_filters,
        scope: scope,
        load: [:display_name, :user, avatar_blob: [:url]]
      )

    # The rate editor keeps every row in its form, so the search only hides the others there.
    matching = MapSet.new(SearchIndex.narrow(members, search), & &1.id)

    # 2. Time worked per member: this month for the active, all their time for the archived
    time_by_member =
      case socket.assigns.live_action do
        :index ->
          %{month: date.month, year: date.year}
          |> Timetracker.list_sessions!(scope: scope)
          |> Enum.group_by(& &1.member_id, & &1.duration)
          |> Map.new(fn {member_id, durations} -> {member_id, Enum.sum(durations)} end)

        :archive ->
          Map.new(members, fn member ->
            durations =
              %{member_id: member.id}
              |> Timetracker.list_sessions!(scope: scope)
              |> Enum.map(& &1.duration)

            {member.id, Enum.sum(durations)}
          end)
      end

    # 3. Salaries as of this month]
    salaries =
      Payroll.list_salaries!(%{active_at: Date.end_of_month(date)},
        load: [monthly_payout: [month: date]],
        scope: scope
      )

    salary_by_member = Map.new(salaries, &{&1.member_id, &1.hourly_rate})
    payout_by_member = Map.new(salaries, &{&1.member_id, &1.monthly_payout})

    # 4. Hours records for this month
    hr_by_member =
      %{month: date.month, year: date.year}
      |> Timetracker.list_hours_records!(scope: scope)
      |> Map.new(&{&1.member_id, &1})

    # 5. Compose
    employees =
      members
      |> Enum.map(fn member ->
        %{
          member: member,
          matches?: member.id in matching,
          time_worked: Map.get(time_by_member, member.id, 0),
          hourly_rate: Map.get(salary_by_member, member.id),
          monthly_payout: Map.get(payout_by_member, member.id),
          hours_record: Map.get(hr_by_member, member.id)
        }
      end)
      |> Enum.sort_by(fn employee ->
        name = to_string(employee.member.display_name || "")
        {employee.time_worked == 0, String.downcase(name)}
      end)

    socket
    |> assign(:all_employees, employees)
    |> assign(:employees, Enum.filter(employees, & &1.matches?))
  end

  defp assign_invites(socket) do
    invites =
      active_invites(Core.list_invites!(load: @invite_load, scope: socket.assigns.ash_scope))

    assign(socket, :invites, invites)
  end

  # Roles show in the active list while the wages are hidden.
  defp roles_column?(assigns) do
    assigns.view == :standard and assigns.live_action == :index
  end

  defp assign_form(socket) do
    assign(socket, :form, to_form(%{"viewing_wages" => socket.assigns.view != :standard}))
  end

  @impl true
  def handle_event("toggle_wages_view", _params, socket) do
    {:noreply,
     socket
     |> update(:view, fn
       :wages -> :standard
       :wage_editor -> :standard
       :standard -> :wages
     end)
     |> assign_form()}
  end

  def handle_event("toggle_wage_editor", _params, socket) do
    editing_wages = socket.assigns.view == :wages

    {:noreply,
     socket
     |> assign(:view, if(editing_wages, do: :wage_editor, else: :wages))
     |> assign(:typed_rates, %{})
     |> push_event("unsaved-changed", %{value: editing_wages})}
  end

  # The server holds what is typed: any redraw, such as the list narrowing to a search,
  # would otherwise put the saved rates back into the fields.
  def handle_event("type_wages", %{"employee" => employees_params}, socket) do
    typed = Map.new(employees_params, fn {id, fields} -> {id, fields["wage"]} end)

    {:noreply, assign(socket, :typed_rates, typed)}
  end

  def handle_event("save_wages", %{"employee" => employees_params}, %{assigns: %{view: :wage_editor}} = socket) do
    scope = socket.assigns.ash_scope

    # The rate goes to the action as typed, so a cleared field fails its validation.
    entries =
      Enum.flat_map(socket.assigns.all_employees, fn employee ->
        hourly_rate = employees_params[employee.member.id]["wage"]

        if same_rate?(employee.hourly_rate, hourly_rate),
          do: [],
          else: [%{member_id: employee.member.id, hourly_rate: hourly_rate}]
      end)

    case Payroll.bulk_create_salaries(entries, scope: scope) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:view, :wages)
         |> PosthogBusinessEvents.capture(
           :payroll_rates_updated,
           %{changed_employee_count: length(entries)}
         )
         |> push_event("unsaved-changed", %{value: false})
         |> assign_employees()}

      {:error, error} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Could not update the rates: %{error}", error: error_message(error))
         )}
    end
  end

  def handle_event("search", %{"szukaj" => search}, socket) do
    params = Map.put(socket.assigns.params, "szukaj", String.trim(search))
    path = Navigation.employees_path(socket.assigns.live_action, params)

    {:noreply, push_patch(socket, to: path, replace: true)}
  end

  def handle_event("change-month", %{"month" => month}, socket) do
    params = Map.put(socket.assigns.params, "miesiac", month)

    {:noreply, push_patch(socket, to: Navigation.employees_path(socket.assigns.live_action, params))}
  end

  def handle_event("unarchive_employee", %{"id" => id}, socket) do
    scope = socket.assigns.ash_scope

    # Restoring is about the account's access, so a membership without an account
    # cannot be restored; it stays in the archive.
    with {:ok, %{user_id: user_id} = member} when not is_nil(user_id) <-
           Core.get_member(id, scope: scope, not_found_error?: false),
         {:ok, _member} <- Core.unarchive_member(member, scope: scope) do
      {:noreply, assign_employees(socket)}
    else
      {:error, %Invalid{errors: [%{message: message} = error | _]}}
      when is_binary(message) ->
        {:noreply, put_flash(socket, :error, Inputs.translate_error({message, Map.get(error, :vars, [])}))}

      _ ->
        {:noreply, put_flash(socket, :error, gettext("Could not restore the employee."))}
    end
  end

  def handle_event("create_organization_invite", _params, %{assigns: %{impersonated?: true}} = socket) do
    {:noreply,
     LiveToast.put_toast(
       socket,
       :error,
       gettext("Not available while you are using the app as a customer.")
     )}
  end

  def handle_event("create_organization_invite", %{"role" => role_param}, socket) do
    case UserRole.from_param(role_param) do
      {:ok, role} ->
        invite =
          Core.create_invite!(%{role: role},
            scope: socket.assigns.ash_scope
          )

        {:noreply,
         socket
         |> assign_invites()
         |> push_event("copy-to-clipboard", %{text: invite.invite_code})
         |> LiveToast.put_toast(
           :success,
           gettext("The invitation code has been generated and copied to the clipboard.")
         )}

      {:error, :unknown_role} ->
        {:noreply, LiveToast.put_toast(socket, :error, gettext("Invalid role."))}
    end
  end

  def handle_event("copy_organization_invite", %{"code" => invite_code}, socket) do
    {:noreply,
     socket
     |> push_event("copy-to-clipboard", %{text: invite_code})
     |> LiveToast.put_toast(
       :success,
       gettext("The invitation code has been copied to the clipboard.")
     )}
  end

  def handle_event("delete_organization_invite", %{"id" => id}, socket) do
    scope = socket.assigns.ash_scope

    # Deleted or used in another tab: already gone, so only the list refreshes.
    if invite = Core.get_invite!(id, scope: scope, not_found_error?: false) do
      Core.destroy_invite!(invite, scope: scope)
    end

    {:noreply,
     socket
     |> assign_invites()
     |> LiveToast.put_toast(:success, gettext("The invitation has been deleted."))}
  end

  def handle_event("open_update_role_modal", %{"member_id" => member_id}, socket) do
    # The list may be stale, e.g. the member was archived in another tab.
    case Enum.find(socket.assigns.employees, &(&1.member.id == member_id)) do
      %{member: member} ->
        {:noreply, assign(socket, :selected_member, member)}

      nil ->
        {:noreply,
         LiveToast.put_toast(
           socket,
           :error,
           gettext("The user was not found in the organization.")
         )}
    end
  end

  def handle_event("clear_selected_user", _params, socket) do
    {:noreply, assign(socket, :selected_member, nil)}
  end

  # The member comes from the opened modal, not from the submitted member_id.
  def handle_event("update_user_role", %{"role" => role_param}, %{assigns: %{selected_member: %{} = member}} = socket) do
    socket = assign(socket, :selected_member, nil)

    with {:ok, role} <- UserRole.from_param(role_param),
         {:ok, _member} <-
           Core.update_member_role(member, %{role: role}, scope: socket.assigns.ash_scope) do
      {:noreply,
       socket
       |> assign_employees()
       |> LiveToast.put_toast(:success, gettext("The user's role has been changed."))}
    else
      {:error, :unknown_role} ->
        {:noreply, LiveToast.put_toast(socket, :error, gettext("Unknown user role."))}

      {:error, _error} ->
        {:noreply, LiveToast.put_toast(socket, :error, gettext("Could not change the user's role."))}
    end
  end

  # A second submit after the dialog closed has no member to change.
  def handle_event("update_user_role", _params, socket), do: {:noreply, socket}

  def handle_event("copy-bank-number", %{"number" => number}, socket) do
    {:noreply,
     socket
     |> push_event("copy-to-clipboard", %{text: number})
     |> LiveToast.put_toast(:success, gettext("Bank account number copied."))}
  end

  attr :id, :string, required: true
  attr :selected_date, Date, required: true
  attr :class, :any, default: nil

  defp transfer_batch_item(assigns) do
    ~H"""
    <.menu_item
      id={@id}
      navigate={TransfersNavigation.batch_path(:payouts, @selected_date)}
      class={@class}
    >
      <.figma_icon name="konta_bankowe" />
      {gettext("Transfer batch")}
      <.badge>BETA</.badge>
    </.menu_item>
    """
  end

  attr :selected_date, Date, required: true
  attr :live_action, :atom, required: true

  defp header_actions(assigns) do
    ~H"""
    <div class="flex gap-3 max-md:contents">
      <.menu
        :if={@live_action == :index}
        id="payout-actions"
        label={gettext("Payouts")}
        trigger_text={gettext("Payouts")}
        trigger_size="big"
        class="max-md:hidden"
      >
        <.menu_item
          id="payroll-report-link"
          href={TimetrackerNavigation.salaries_csv_path(@selected_date)}
          download
        >
          <.figma_icon name="invoice_1" />
          {gettext("Payroll report")}
        </.menu_item>
        <.transfer_batch_item id="payout-transfers-link" selected_date={@selected_date} />
      </.menu>
      <.link
        :if={@live_action == :archive}
        kind="button"
        variant="tertiary"
        size="big"
        download
        redirect={TimetrackerNavigation.salaries_csv_path(@selected_date)}
        class="max-md:hidden"
      >
        <.figma_icon name="invoice_1" /> {gettext("Payroll report")}
      </.link>
      <.page_actions>
        <:action>
          <.button
            type="button"
            variant="special"
            phx-click={show_modal("organization_invite_modal")}
            data-fab
          >
            <.figma_icon name="create" />
            <span class="max-md:sr-only">{gettext("Add employee")}</span>
          </.button>
        </:action>
      </.page_actions>
    </div>
    """
  end

  attr :selected_date, Date, required: true
  attr :employees, :list, required: true
  attr :wages?, :boolean, required: true

  # Figma "Ten miesiąc": the listed month in numbers, beside the table on wide screens. The payroll
  # view swaps the average and the timesheets for the money.
  defp month_summary(assigns) do
    hours = assigns.employees |> Enum.map(& &1.time_worked) |> Enum.sum() |> div(3600)
    count = length(assigns.employees)

    rows =
      if assigns.wages? do
        [
          {gettext("Hours worked"), hours_label(hours)},
          {pgettext("team month", "Gross total"), total_gross(assigns.employees)},
          {pgettext("team month", "To pay in total"), total_payout(assigns.employees) || "—"}
        ]
      else
        [
          {gettext("Hours worked"), hours_label(hours)},
          {pgettext("team month", "Average per person"), hours_label(if(count > 0, do: round(hours / count), else: 0))},
          {pgettext("team month", "Timesheets submitted"),
           pgettext("team month", "%{count} of %{total}",
             count: Enum.count(assigns.employees, & &1.hours_record),
             total: count
           )}
        ]
      end

    assigns = assign(assigns, rows: rows)

    ~H"""
    <section class="flex flex-col gap-4 rounded-sm bg-white p-5">
      <h2 class="role-caps">
        {Firmowid.Cldr.Date.to_string!(@selected_date, format: "LLLL y")}
      </h2>
      <dl class="flex flex-col gap-2">
        <div :for={{label, value} <- @rows} class="flex items-baseline justify-between gap-3 text-sm">
          <dt class="truncate text-grey-700">{label}</dt>
          <dd class="shrink-0 role-amount text-grey-900">{value}</dd>
        </div>
      </dl>
    </section>
    """
  end

  defp hours_label(hours), do: "#{hours} #{hours_unit()}"

  # Hours read "godz.", as in the design; the shorter units keep the formatter's labels.
  defp hours_unit, do: pgettext("hours worked unit", "hrs")

  defp total_gross(employees) do
    employees
    |> Enum.map(&(&1.monthly_payout && &1.monthly_payout.gross))
    |> sum_money()
  end

  # Only the calculated payouts add up; with none calculated there is no total.
  defp total_payout(employees) do
    case employees
         |> Enum.map(&MonthlyPayout.amount(&1.monthly_payout))
         |> Enum.reject(&is_nil/1) do
      [] -> nil
      amounts -> sum_money(amounts)
    end
  end

  defp sum_money(amounts) do
    amounts |> Enum.reject(&is_nil/1) |> Enum.reduce(Money.new!(:PLN, 0), &Money.add!/2)
  end

  # The exact rate, as saving the editor sends back every field: "120", "32.30".
  defp shown_rate(nil), do: "0"

  defp shown_rate(rate) do
    # Adding 0.00 gives at least two decimal places and rounds nothing.
    rate = if Decimal.integer?(rate), do: Decimal.round(rate), else: Decimal.add(rate, "0.00")
    Decimal.to_string(rate, :normal)
  end

  # The shown rate field is as wide as its digits (tabular, one `ch` each).
  defp rate_width(rate), do: rate |> shown_rate() |> String.length()

  defp same_rate?(nil, _typed), do: false

  defp same_rate?(current, typed) do
    case Decimal.parse(typed) do
      {rate, ""} -> Decimal.equal?(current, rate)
      _invalid -> false
    end
  end

  defp error_message(%Invalid{errors: [error | _]}) do
    [{_field, message, vars} | _] =
      error |> AshPhoenix.FormData.Error.to_form_error() |> List.wrap()

    Inputs.translate_error({message, vars})
  end

  defp error_message(error), do: Exception.message(error)
end
