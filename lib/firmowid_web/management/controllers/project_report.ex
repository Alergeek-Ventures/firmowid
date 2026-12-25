defmodule FirmowidWeb.Management.Controllers.ProjectReport do
  @moduledoc """
  A project's hours in one month as a page to print and send to the client: tasks, their hours
  and the total, without people, rates or costs.
  """
  use FirmowidWeb, :controller

  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.Project
  alias FirmowidWeb.Management.Utilities.Navigation

  plug :put_view, html: FirmowidWeb.Management.Components.ProjectReportHtml

  action_fallback FirmowidWeb.Infrastructure.Controllers.Fallback

  def show(conn, %{"id" => project_id} = params) do
    scope = conn.assigns.ash_scope

    with :admin <- conn.assigns.current_user.member.role,
         {:ok, %Project{} = project} <-
           Project.get(project_id, scope: scope, not_found_error?: false) do
      month = Navigation.parse_month(params)

      # A session still running has no hours to report yet.
      tasks =
        %{project_id: project.id, month: month.month, year: month.year}
        |> Timetracker.list_sessions!(scope: scope, load: :duration)
        |> Enum.filter(& &1.end_datetime)
        |> Timetracker.group_sessions_by_title()

      render(conn, :show,
        layout: false,
        page_title: project.name,
        project: project,
        month: month,
        tasks: tasks,
        total: tasks |> Enum.map(& &1.duration) |> Enum.sum()
      )
    else
      _ -> {:error, :unauthorized}
    end
  end
end
