# credo:disable-for-this-file ExDNA.Credo
# Project detail view intentionally has parallel archived/current-month aggregation flows;
# de-duplication requires cross-function redesign of cost/time computation helpers.
defmodule FirmowidWeb.Management.Views.Project do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.MonthPicker
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Payroll
  alias Firmowid.TimeFormatter
  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.Project
  alias FirmowidUI.Components.Inputs
  alias FirmowidWeb.Management.Utilities.CounterpartyHelpers
  alias FirmowidWeb.Management.Utilities.Navigation
  alias FirmowidWeb.Timetracker.Utilities.Navigation, as: TimetrackerNavigation

  on_mount {FirmowidWeb.Infrastructure.Hooks.RequireAdmin, :default}

  @impl true
  def handle_params(%{"id" => project_id} = params, _url, socket) do
    scope = socket.assigns.ash_scope
    params = Navigation.project_params(params)

    selected_date = Navigation.parse_month(params)

    active_months = Timetracker.months_with_sessions(%{project_id: project_id}, scope)
    project = Project.get!(project_id, scope: scope)

    socket =
      socket
      |> assign(:selected_date, selected_date)
      |> assign(:active_months, active_months)
      |> assign(:project, project)
      |> assign(:page_title, project.name)
      |> assign_project_data()

    {:noreply, socket}
  end

  @impl true
  def handle_event("change-month", %{"month" => month}, %{assigns: %{project: project}} = socket) do
    {:noreply, push_patch(socket, to: Navigation.project_path(project.id, %{miesiac: month}))}
  end

  def handle_event("pdf-download-error", _params, socket) do
    {:noreply, put_flash(socket, :error, gettext("Could not download the report"))}
  end

  def handle_event("toggle-user", %{"id" => user_id}, socket) do
    scope = socket.assigns.ash_scope
    project = socket.assigns.project
    date = socket.assigns.selected_date

    users =
      Enum.map(socket.assigns.users, fn
        %{id: ^user_id} = user ->
          user
          |> Map.put(:expanded, !user.expanded)
          |> Map.put_new_lazy(:sessions_with_duration, fn ->
            %{
              member_id: user.member.id,
              project_id: project.id,
              month: date.month,
              year: date.year
            }
            |> Timetracker.list_sessions!(scope: scope, load: :duration)
            |> group_sessions_by_title()
          end)

        user ->
          user
      end)

    {:noreply, assign(socket, :users, users)}
  end

  def handle_event("archive_project", _, socket) do
    scope = socket.assigns.ash_scope
    project = socket.assigns.project

    {:ok, project} = Project.archive(project, scope: scope)

    socket =
      socket
      |> assign(:project, project)
      |> assign_project_data()

    {:noreply, socket}
  end

  def handle_event("unarchive_project", _, socket) do
    scope = socket.assigns.ash_scope
    project = socket.assigns.project

    case Project.unarchive(project, scope: scope) do
      {:ok, updated_project} ->
        socket =
          socket
          |> assign(:project, updated_project)
          |> assign_project_data()

        {:noreply, socket}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not restore the project"))}
    end
  end

  def handle_event("delete_project", _, socket) do
    scope = socket.assigns.ash_scope
    project = socket.assigns.project

    case Project.destroy(project, scope: scope) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("The project has been deleted."))
         |> push_navigate(to: Navigation.projects_path(:index, %{miesiac: socket.assigns.selected_date}))}

      {:error, %Ash.Error.Invalid{errors: [%{message: message} = error | _]}} ->
        {:noreply, put_flash(socket, :error, Inputs.translate_error({message, Map.get(error, :vars, [])}))}
    end
  end

  # ── Archived project: all-time totals ─────────────────────────────────

  defp assign_project_data(%{assigns: %{project: %{archived_at: archived_at} = project}} = socket)
       when not is_nil(archived_at) do
    scope = socket.assigns.ash_scope

    sessions =
      Timetracker.list_sessions!(%{project_id: project.id},
        scope: scope,
        load: [:duration, member: :user]
      )

    total_time_worked = sessions |> Enum.map(& &1.duration) |> Enum.sum()

    # All salaries for cost computation — use most recent salary per member (as_of today)
    salaries =
      Payroll.list_salaries!(%{active_at: Date.utc_today()}, scope: scope, load: [:member])

    salary_by_member = Map.new(salaries, &{&1.member_id, &1.hourly_rate})

    users = build_users_with_cost(project, sessions, salary_by_member, %{}, scope)

    total_cost =
      users
      |> Enum.map(& &1.cost)
      |> Enum.reject(&is_nil/1)
      |> Enum.reduce(Decimal.new(0), &Decimal.add/2)

    socket
    |> assign(:users, users)
    |> assign(:total_time_worked, total_time_worked)
    |> assign(:total_cost, total_cost)
    |> assign(:previous_month_label, nil)
    |> assign(:hours_delta, nil)
    |> assign(:cost_delta, nil)
  end

  # ── Active project: current month + previous month delta ──────────────

  defp assign_project_data(%{assigns: %{selected_date: date, project: project}} = socket) do
    scope = socket.assigns.ash_scope
    previous_month = date |> Date.shift(month: -1) |> Date.beginning_of_month()

    # Current month sessions
    current_sessions =
      Timetracker.list_sessions!(%{project_id: project.id, month: date.month, year: date.year},
        scope: scope,
        load: [:duration, member: :user]
      )

    current_total_time = current_sessions |> Enum.map(& &1.duration) |> Enum.sum()

    # Previous month sessions (for delta)
    prev_sessions =
      Timetracker.list_sessions!(
        %{project_id: project.id, month: previous_month.month, year: previous_month.year},
        scope: scope,
        load: [:duration, member: :user]
      )

    prev_total_time = prev_sessions |> Enum.map(& &1.duration) |> Enum.sum()

    # Salaries as of each month

    current_date = Date.end_of_month(date)
    previous_date = Date.end_of_month(previous_month)

    current_salaries =
      Payroll.list_salaries!(%{active_at: current_date},
        scope: scope,
        load: [:member]
      )

    prev_salaries =
      Payroll.list_salaries!(%{active_at: previous_date},
        scope: scope,
        load: [:member]
      )

    prev_salary_by_member = Map.new(prev_salaries, &{&1.member_id, &1.hourly_rate})
    current_salary_by_member = Map.new(current_salaries, &{&1.member_id, &1.hourly_rate})

    # Hours records for current month (for lockdown display)
    hours_records =
      Timetracker.list_hours_records!(%{month: date.month, year: date.year},
        load: [:member],
        scope: scope
      )

    hr_by_member = Map.new(hours_records, &{&1.member_id, &1})

    # Current month cost
    current_total_cost = compute_total_cost(current_sessions, current_salary_by_member)
    prev_total_cost = compute_total_cost(prev_sessions, prev_salary_by_member)

    previous_month_label =
      Cldr.Date.to_string!(previous_month, Firmowid.Cldr, format: "LLLL")

    users =
      build_users_with_cost(
        project,
        current_sessions,
        current_salary_by_member,
        hr_by_member,
        scope
      )

    socket
    |> assign(:users, users)
    |> assign(:total_time_worked, current_total_time)
    |> assign(:total_cost, current_total_cost)
    |> assign(:previous_month_label, previous_month_label)
    |> assign(:hours_delta, percent_delta(current_total_time, prev_total_time))
    |> assign(:cost_delta, percent_delta(current_total_cost, prev_total_cost))
  end

  # Build per-member cost maps. `project.members` gives current members; sessions
  # may include members no longer in the project. Members without an account
  # carry no user, only their name and hours.
  defp build_users_with_cost(project, sessions, salary_by_member, hr_by_member, scope) do
    time_by_member =
      sessions
      |> Enum.group_by(& &1.member_id)
      |> Map.new(fn {member_id, ss} ->
        {member_id, ss |> Enum.map(& &1.duration) |> Enum.sum()}
      end)

    members_by_id =
      sessions
      |> Map.new(fn session -> {session.member_id, session.member} end)
      |> Map.merge(Map.new(project.members, &{&1.id, &1}))

    project_member_ids = MapSet.new(project.members, & &1.id)

    members_by_id
    |> Enum.map(fn {member_id, member} ->
      member = Ash.load!(member, [avatar_blob: [:url]], scope: scope)
      time = Map.get(time_by_member, member_id, 0)
      rate = Map.get(salary_by_member, member_id)
      hours = Timetracker.seconds_to_hours(time)
      cost = rate && Decimal.mult(rate, Decimal.new(hours))

      %{
        id: member.id,
        user_id: member.user_id,
        email: member.user && member.user.email,
        member: member,
        time_worked: time,
        hourly_rate: rate,
        cost: cost,
        hours_record: Map.get(hr_by_member, member_id),
        removed_from_project: not MapSet.member?(project_member_ids, member_id),
        expanded: false
      }
    end)
    |> Enum.sort_by(&{&1.removed_from_project, &1.member.name, &1.email})
  end

  defp compute_total_cost(sessions, salary_by_member) do
    sessions
    |> Enum.group_by(& &1.member_id)
    |> Enum.map(fn {member_id, ss} ->
      time = ss |> Enum.map(& &1.duration) |> Enum.sum()
      rate = Map.get(salary_by_member, member_id)
      hours = Timetracker.seconds_to_hours(time)
      rate && Decimal.mult(rate, Decimal.new(hours))
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.reduce(Decimal.new(0), &Decimal.add/2)
  end

  defp percent_delta(_current, prev) when prev in [nil, 0], do: nil

  defp percent_delta(current, prev) when is_integer(current) and is_integer(prev) do
    delta = current - prev

    percent =
      delta
      |> Kernel./(prev)
      |> Kernel.*(100)
      |> round()

    direction =
      cond do
        percent > 0 -> :increase
        percent < 0 -> :decrease
        true -> :same
      end

    %{percent: abs(percent), direction: direction}
  end

  defp percent_delta(%Decimal{} = current, %Decimal{} = prev) do
    if Decimal.equal?(prev, Decimal.new("0")) do
      nil
    else
      delta = Decimal.sub(current, prev)

      percent =
        delta
        |> Decimal.div(prev)
        |> Decimal.mult(Decimal.new("100"))
        |> Decimal.round(0)
        |> Decimal.to_integer()

      direction =
        cond do
          percent > 0 -> :increase
          percent < 0 -> :decrease
          true -> :same
        end

      %{percent: abs(percent), direction: direction}
    end
  end

  attr :name, :string, required: true

  defp delete_project_prompt(assigns) do
    [before_name, after_name] =
      "__NAME__"
      |> then(&gettext("Are you sure you want to delete the project %{name}?", name: &1))
      |> String.split("__NAME__", parts: 2)

    assigns = assign(assigns, before_name: before_name, after_name: after_name)

    ~H"""
    {@before_name}<b>{@name}</b>{@after_name}
    """
  end

  def comparison_text(%{percent: percent, direction: direction}, previous_month_label) do
    case direction do
      :same ->
        gettext("%{percent} compared to previous month (%{month})",
          percent: "0%",
          month: previous_month_label
        )

      :increase ->
        gettext("%{percent} compared to previous month (%{month})",
          percent: "+#{percent}%",
          month: previous_month_label
        )

      :decrease ->
        gettext("%{percent} compared to previous month (%{month})",
          percent: "-#{percent}%",
          month: previous_month_label
        )
    end
  end

  # Group raw sessions (with :duration loaded) by title, summing durations.
  defp group_sessions_by_title(sessions) do
    sessions
    |> Enum.group_by(& &1.title)
    |> Enum.map(fn {title, ss} ->
      %{title: title, duration: ss |> Enum.map(& &1.duration) |> Enum.sum()}
    end)
    |> Enum.sort_by(& &1.duration, :desc)
  end
end
