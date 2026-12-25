defmodule Firmowid.Timetracker do
  @moduledoc """
  Ash domain for time tracking.

  Manages sessions, projects, project memberships, hours records, and leave
  requests. All reads and writes go through Ash actions with policy-based
  authorization and attribute multitenancy via `organization_id`.
  """
  use Ash.Domain,
    extensions: [AshJsonApi.Domain, Ash.Policy.Authorizer, AshAi]

  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.PlanIncludes
  alias Firmowid.Timetracker.DayWorkplace
  alias Firmowid.Timetracker.HoursRecord
  alias Firmowid.Timetracker.LeaveRequest
  alias Firmowid.Timetracker.Project
  alias Firmowid.Timetracker.Session

  require Ash.Query

  json_api do
    routes do
      base_route "/sessions", Session do
        index :list_user_sessions
        get :get_current, route: "/current"
        post(:start)
        post(:stop_current, route: "/current/stop")
        patch(:update, read_action: :current_session)
        delete(:destroy, read_action: :current_session)
      end

      base_route "/projects", Project do
        index :list_current_user, paginate?: false
      end
    end
  end

  resources do
    resource DayWorkplace

    resource HoursRecord do
      define :list_hours_records, action: :list
    end

    resource LeaveRequest do
      define :create_leave_request, action: :create

      define :create_leave_request_with_upload, action: :create_with_upload

      define :get_leave_request, action: :read, get_by: [:id]
      define :list_leave_requests, action: :list
      define :list_current_user_leave_requests, action: :list_current_user
      define :accept_leave_request, action: :accept, get_by: [:id]
      define :decline_leave_request, action: :decline, get_by: [:id]
    end

    resource Project do
      define :list_projects, action: :list
      define :get_project, action: :get
      define :list_current_user_projects, action: :list_current_user
    end

    resource Firmowid.Timetracker.ProjectUser

    resource Session do
      define :list_sessions, action: :list
      define :get_session_by_id, action: :read, get_by: [:id]
    end
  end

  tools do
    tool :list_sessions, Session, :list_user_sessions do
      annotations title: "List work sessions",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Paginated work sessions for the authenticated user, newest first. Default limit is 25 - results are truncated. For whole-month or multi-month analysis paginate with limit+offset (e.g. offset 0, 25, 50) or increase limit. If the returned count equals your limit, fetch the next page with offset+limit. Optionally filter with after_date (UTC, sessions starting on or after that date). Use result_type count to get the total number of matching sessions."
      action_parameters [:sort, :limit, :offset, :filter, :result_type]
      load [:project]

      argument :after_date, :date do
        description "Only return sessions starting on or after this date (UTC)"
      end
    end

    tool :get_current_session, Session, :get_current,
      load: [:project],
      annotations: [
        title: "Get current work session",
        read_only_hint: true,
        destructive_hint: false,
        open_world_hint: false
      ],
      description: "Get the user's currently running session, if any"

    tool :stop_current_session, Session, :stop_current,
      annotations: [
        title: "Stop work session",
        read_only_hint: false,
        destructive_hint: false,
        open_world_hint: false
      ],
      description: "End the authenticated user's currently running work session"

    tool :start_session, Session, :start,
      annotations: [
        title: "Start work session",
        read_only_hint: false,
        destructive_hint: false,
        open_world_hint: false
      ],
      description:
        "Start a work session for the authenticated user now. Optionally pass project_id from list_projects, " <>
          "a title and is_remote. Stops the current session, if any. " <>
          "To log past work use add_sessions instead of stopping the running session."

    tool :edit_session, Session, :edit_current_user_session,
      annotations: [
        title: "Edit work session",
        read_only_hint: false,
        destructive_hint: true,
        open_world_hint: false
      ],
      description:
        "Edit the title, start or end time, project or remote flag of one of the authenticated user's sessions by id. " <>
          "Sessions locked by a submitted hours record cannot be changed."

    tool :add_sessions, Session, :add_completed_sessions,
      annotations: [
        title: "Add past work sessions",
        read_only_hint: false,
        destructive_hint: false,
        open_world_hint: false
      ],
      description:
        "Add one or more completed work sessions of the authenticated user with explicit start and end times, " <>
          "e.g. to fill in a forgotten morning. A running session keeps going untouched; do not stop, edit or restart it. " <>
          "Pass ISO 8601 times with an offset (2026-11-04T08:00:00+01:00 or ...Z); times without one are read as UTC. " <>
          "Times are stored at minute precision. Each session needs a title and a project_id from list_projects, " <>
          "must not end before it starts, last at most 24 hours and must not overlap any other session, including the " <>
          "running one from its start onwards. A session past midnight stays whole on its start day and month. Months with a submitted hours record are locked. " <>
          "All sessions are added or none; an error names the failing item as sessions.<index>."

    tool :mark_workplace, DayWorkplace, :mark,
      annotations: [
        title: "Mark where you work",
        read_only_hint: false,
        destructive_hint: false,
        open_world_hint: false
      ],
      description:
        "Mark whether the authenticated user works in the office (is_remote false) or remotely (is_remote true) " <>
          "on a date, without tracking time, e.g. for staff on a fixed salary. One mark per day; marking the day " <>
          "again replaces it, and a future day can be marked ahead. Teammates see it in the team presence on that " <>
          "day while the user has no running session. It records no working hours. " <>
          "To change the workplace of a session use edit_session instead."

    tool :get_team_presence, Session, :team_presence,
      annotations: [
        title: "Get team presence",
        read_only_hint: true,
        destructive_hint: false,
        open_world_hint: false
      ],
      description:
        "Who in the authenticated user's company works today and where: office, remote, leave (accepted leave) " <>
          "or away. A running work session counts first, then the workplace the person marked for today, then " <>
          "accepted leave. Pass today's date; other days are refused (the day before or after is accepted only " <>
          "for time zones). Returns names (nil for members without one) and states only."

    tool :list_leave_requests, LeaveRequest, :list_current_user do
      annotations title: "List leave requests",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Paginated leave and absence requests for the authenticated user, newest first. Default limit is 25 - results are truncated. Paginate with limit+offset (e.g. offset 0, 25, 50) or increase limit. If returned count equals your limit, fetch next page. Supports start_date (requests ending on/after) and end_date (starting on/before) filters. Use result_type count to get total matching requests."
      action_parameters [:sort, :limit, :offset, :filter, :result_type]

      argument :start_date, :date do
        description "Only return requests ending on or after this date"
      end

      argument :end_date, :date do
        description "Only return requests starting on or before this date"
      end
    end

    tool :create_leave_request, LeaveRequest, :create,
      annotations: [
        title: "Request leave",
        read_only_hint: false,
        destructive_hint: false,
        open_world_hint: false
      ],
      description:
        "Submit an absence request for the authenticated user. Use reason indisposition, rest, or other; this action does not support sick, vacation, or unpaid leave. New requests always start with pending status."

    tool :list_projects, Project, :list_current_user do
      annotations title: "List projects",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List all projects of the authenticated user"
    end

    tool :list_team_sessions, Session, :list do
      annotations title: "List team work sessions",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List work sessions in this company, with the member, project, place and times of each one. " <>
                    "Unlike list_sessions, which covers only the signed-in person, this can cover the whole team " <>
                    "where the caller's role allows it: admins see everyone's sessions, other roles only their own. " <>
                    "duration is in seconds from start to end, and for a running session (end_datetime nil) it is " <>
                    "the elapsed time so far. member_id joins to list_members and project_id to " <>
                    "list_company_projects. Pass member_id, project_id, month and year, running_only, or " <>
                    "started_from and started_to to narrow; started_to is exclusive. month and year mean the month in " <>
                    "Poland when the session started."

      select [
        :id,
        :title,
        :start_datetime,
        :end_datetime,
        :is_remote,
        :member_id,
        :project_id,
        :inserted_at,
        :updated_at
      ]

      load [:duration]
    end

    tool :list_team_leave_requests, LeaveRequest, :list do
      annotations title: "List team leave requests",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List leave and absence requests in this company with dates, category, status and working days, " <>
                    "without the reason or the note. category is leave or absence; the request reason (such as " <>
                    "sick or vacation) and the free text note are deliberately not returned here. status pending " <>
                    "waits for an admin decision, accepted and declined are decided. days_count counts weekdays " <>
                    "only (Monday to Friday) between starts_on and ends_on inclusive. member_id joins to " <>
                    "list_members. Unlike list_leave_requests, which covers only the signed-in person, admins see " <>
                    "the whole team's requests and other roles only their own. Pass member_id, status, start_date " <>
                    "(requests ending on or after) or end_date (starting on or before) to narrow."

      select [
        :id,
        :member_id,
        :starts_on,
        :ends_on,
        :category,
        :status,
        :inserted_at,
        :updated_at
      ]

      load [:days_count]
    end

    tool :accept_leave_request, LeaveRequest, :accept do
      annotations title: "Accept a leave request",
                  read_only_hint: false,
                  destructive_hint: true,
                  open_world_hint: false

      description "Accept a pending leave or absence request of any person in the company. Pass the id from " <>
                    "list_team_leave_requests with status pending. The decision is final: an accepted request " <>
                    "cannot be declined later. The person gets no message about it. The approval card shows the " <>
                    "user the reason and the note, which you do not see. Only an admin can decide."

      select [:id, :member_id, :starts_on, :ends_on, :category, :status]
    end

    tool :decline_leave_request, LeaveRequest, :decline do
      annotations title: "Decline a leave request",
                  read_only_hint: false,
                  destructive_hint: true,
                  open_world_hint: false

      description "Decline a pending request whose category is leave; a request with category absence can only be " <>
                    "accepted. Pass the id from list_team_leave_requests with status pending. The decision is " <>
                    "final: a declined request cannot be accepted later. The person gets no message about it. " <>
                    "Only an admin can decide."

      select [:id, :member_id, :starts_on, :ends_on, :category, :status]
    end

    tool :list_hours_records, HoursRecord, :list do
      annotations title: "List hours records",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List monthly hours records (submitted timesheets) of members, with the hours total, submission " <>
                    "state and any change request. submission_status submitted is a lodged record; withdrawn means " <>
                    "an accepted change request withdrew it. The list action defaults to submitted only, so pass " <>
                    "submission_status withdrawn for withdrawn ones. A pending change request has " <>
                    "change_requested_at set and change_request_decision nil; change_request_kind is correction or " <>
                    "cancellation, change_request_reason is what the employee wrote, and change_reviewer_id names " <>
                    "the admin who decided. member_id joins to list_members. Admins see the team's records, other " <>
                    "roles only their own."

      select [
        :id,
        :member_id,
        :month,
        :year,
        :number_of_hours,
        :submission_status,
        :change_request_kind,
        :change_request_reason,
        :change_requested_at,
        :change_request_decision,
        :change_reviewed_at,
        :change_reviewer_id,
        :inserted_at,
        :updated_at
      ]
    end

    tool :list_workplaces, DayWorkplace, :read do
      annotations title: "List workplace marks",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List members' workplace marks: office or remote for a day, one mark per member per day which " <>
                    "replaces the earlier one. is_remote true means remote work, false means the office, and " <>
                    "member_id joins to list_members. A mark records where someone works that day without tracking " <>
                    "hours. Filter by date to see one day. Admins see the whole team's marks, other roles only " <>
                    "their own."

      select [:id, :date, :is_remote, :member_id, :inserted_at, :updated_at]
    end

    tool :list_company_projects, Project, :list do
      annotations title: "List company projects",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List this company's projects, not only the signed-in person's, with assignment, tag, " <>
                    "counterparty and archive state. archived_at set means the project is archived and no longer " <>
                    "offered for new work, and suspended_by_plan_at is set when a plan limit switched it off; a " <>
                    "higher plan restores it. tag_definition_id is the analysis tag pinned to the project and " <>
                    "counterparty_id the customer it bills, joining to the records of those operations. " <>
                    "members_join_assoc holds one short row per assigned member, naming them in member_id, and " <>
                    "first_session_at is the start of the earliest logged session. Roles invoicing and above " <>
                    "see all projects; an employee sees only projects assigned to them. Pass member_id, " <>
                    "tag_definition_id or status active or archived to narrow."

      select [
        :id,
        :name,
        :archived_at,
        :suspended_by_plan_at,
        :counterparty_id,
        :tag_definition_id,
        :inserted_at,
        :updated_at
      ]

      load [:first_session_at, members_join_assoc: [:member_id]]
      load_strict? true
    end

    tool :create_project, Project, :create do
      annotations title: "Add a project",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Add a project when the user asks for it. The name must be new among this company's projects, archived ones " <>
                    "included, and analysis tags: the project gets a tag of the same name. counterparty_id is the " <>
                    "client it bills, from list_counterparty_records, and member_ids are the people who will log time on " <>
                    "it, from list_members. Requires an administrator."

      select [:id, :name, :counterparty_id]
    end

    tool :edit_project, Project, :edit do
      annotations title: "Change a project",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Rename a project or change its client when the user asks for it. id comes from list_company_projects. List only " <>
                    "the fields that change; a null counterparty_id leaves the project without a client. The project's " <>
                    "analysis tag takes the new name. Members change with add_project_members and " <>
                    "remove_project_members. Requires an administrator."

      select [:id, :name, :counterparty_id]
    end

    tool :add_project_members, Project, :add_members do
      annotations title: "Add people to a project",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Assign people to a project so that they can log time on it. member_ids come from list_members; those already " <>
                    "assigned stay. Requires an administrator."

      select [:id, :name]
    end

    tool :remove_project_members, Project, :remove_members do
      annotations title: "Remove people from a project",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Unassign people from a project: they can no longer log time on it, and the time already logged stays. " <>
                    "member_ids name only the people to remove. Requires an administrator."

      select [:id, :name]
    end

    tool :archive_project, Project, :archive do
      annotations title: "Archive a project",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Move a project to the archive when the user asks for it: it is no longer offered for new work, and its logged " <>
                    "time stays. unarchive_project brings it back. Requires an administrator."

      select [:id, :name, :archived_at]
    end

    tool :unarchive_project, Project, :unarchive do
      annotations title: "Restore a project",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Bring a project back from the archive when the user asks for it. Active projects count towards the plan's " <>
                    "limit. Requires an administrator."

      select [:id, :name, :archived_at]
    end
  end

  policies do
    # Declared before the admin bypass so it binds admins too: the plan gates
    # starting a new leave request, not handling existing ones.
    policy [resource(LeaveRequest), action([:create, :create_with_upload])] do
      forbid_unless {PlanIncludes, feature: :leave_requests}
      authorize_if always()
    end

    bypass {ActorRole, role: :admin} do
      authorize_if always()
    end
  end

  authorization do
    authorize :by_default
    require_actor? true
  end

  @doc "Converts a duration in seconds to whole hours (rounded up)."
  @spec seconds_to_hours(integer()) :: integer()
  def seconds_to_hours(seconds) when is_integer(seconds) do
    ceil(seconds / 3600)
  end

  @doc "Groups sessions with their `duration` loaded by title and sums it, longest first, ties by title."
  @spec group_sessions_by_title([Session.t()]) :: [%{title: String.t(), duration: integer()}]
  def group_sessions_by_title(sessions) do
    sessions
    |> Enum.group_by(& &1.title)
    |> Enum.map(fn {title, ss} ->
      %{title: title, duration: ss |> Enum.map(& &1.duration) |> Enum.sum()}
    end)
    |> Enum.sort_by(&{-&1.duration, &1.title})
  end

  @doc """
  Adds whole `minutes` to tasks with a `duration` in seconds, so that they add up to the exact total
  cut down to whole minutes.

  Each task is cut down to whole minutes, and the minutes this loses in the total go one each to the
  tasks with the largest cut-off seconds, so every task is within a minute of its exact time.
  """
  @spec apportion_minutes([%{duration: non_neg_integer()}]) :: [
          %{duration: non_neg_integer(), minutes: non_neg_integer()}
        ]
  def apportion_minutes(tasks) do
    total = tasks |> Enum.map(& &1.duration) |> Enum.sum() |> div(60)
    missing = total - (tasks |> Enum.map(&div(&1.duration, 60)) |> Enum.sum())

    rounded_up =
      tasks
      |> Enum.with_index()
      |> Enum.sort_by(fn {task, _index} -> -rem(task.duration, 60) end)
      |> Enum.take(missing)
      |> MapSet.new(fn {_task, index} -> index end)

    for {task, index} <- Enum.with_index(tasks) do
      Map.put(task, :minutes, div(task.duration, 60) + if(index in rounded_up, do: 1, else: 0))
    end
  end

  @doc """
  Returns distinct months (as `NaiveDateTime`) that have sessions matching
  the given filters, newest first.

  Used by management views and hours record index to populate month selectors.
  """
  @spec months_with_sessions(map(), Firmowid.Scope.t()) :: [NaiveDateTime.t()]
  def months_with_sessions(filters, scope) do
    query =
      filters
      |> query_to_list_sessions(scope: scope)
      |> Ash.Query.distinct(:month_start)
      |> Ash.Query.distinct_sort(month_start: :desc)
      |> Ash.Query.sort(month_start: :desc)
      |> Ash.Query.load(:month_start)

    filters
    |> list_sessions!(scope: scope, query: query)
    |> Enum.map(& &1.month_start)
  end

  def years_with_leave_requests(member_id, scope) do
    query =
      %{member_id: member_id}
      |> query_to_list_leave_requests(scope: scope)
      |> Ash.Query.filter(status != :pending)
      |> Ash.Query.select([:starts_on, :ends_on])

    %{member_id: member_id}
    |> list_leave_requests!(scope: scope, query: query)
    |> Enum.flat_map(&[&1.starts_on.year, &1.ends_on.year])
    |> Enum.uniq()
    |> Enum.sort(:desc)
  end

  def projects_duration_for_month(member_id, %Date{} = date, scope) do
    query =
      %{member_id: member_id}
      |> query_to_list_projects(scope: scope)
      |> Ash.Query.aggregate(:duration, :sum, :sessions,
        field: :duration,
        default: 0,
        query:
          query_to_list_sessions(
            %{member_id: member_id, month: date.month, year: date.year},
            scope: scope
          )
      )

    %{member_id: member_id}
    |> list_projects!(scope: scope, query: query)
    |> Enum.map(fn project ->
      %{id: project.id, name: project.name, duration: project.aggregates[:duration] || 0}
    end)
    |> Enum.sort_by(& &1.duration, :desc)
  end
end
