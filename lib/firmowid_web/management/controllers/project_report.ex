defmodule FirmowidWeb.Management.Controllers.ProjectReport do
  @moduledoc """
  A project's hours in one month for the client, as a preview page and the PDF to send: tasks, their
  hours and the total, without people, rates or costs.
  """
  use FirmowidWeb, :controller

  alias Firmowid.Invoicing.Services.PdfUtils
  alias Firmowid.LocalDate
  alias Firmowid.TimeFormatter
  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.Project
  alias FirmowidWeb.Infrastructure.Utilities.PdfHelpers
  alias FirmowidWeb.Management.Components.ProjectReportHtml
  alias FirmowidWeb.Management.Utilities.Navigation

  # A4 insets in pixels; the page numbers and the header of the later pages are in them.
  @page_margins %{top: 64, bottom: 64, left: 64, right: 64}

  plug :put_view, html: ProjectReportHtml

  action_fallback FirmowidWeb.Infrastructure.Controllers.Fallback

  def show(conn, params) do
    with {:ok, report} <- report(conn, params) do
      render(
        conn,
        :show,
        [layout: false, page_title: title(report), plain_title?: true] ++ report
      )
    end
  end

  # PDF downloads are Gotenberg-rendered binaries, not user-controlled HTML.
  # sobelow_skip ["XSS.SendResp"]
  def pdf(conn, params) do
    with {:ok, report} <- report(conn, params) do
      if report[:tasks] == [] do
        redirect(conn,
          to: Navigation.project_report_path(report[:project].id, %{miesiac: report[:month]})
        )
      else
        {:ok, pdf} =
          ProjectReportHtml
          |> PdfHelpers.render_pdf_html(:pdf, report,
            page_margins: @page_margins,
            title: title(report)
          )
          |> PdfUtils.render_html_to_pdf(scale: 1)

        send_download(conn, {:binary, pdf},
          filename: filename(report),
          content_type: "application/pdf"
        )
      end
    end
  end

  defp report(conn, %{"id" => project_id} = params) do
    scope = conn.assigns.ash_scope

    with :admin <- conn.assigns.current_user.member.role,
         {:ok, %Project{} = project} <-
           Project.get(project_id, scope: scope, not_found_error?: false) do
      month = Navigation.parse_month(params)

      # A session still running has no hours to report yet.
      {finished, running} =
        %{project_id: project.id, month: month.month, year: month.year}
        |> Timetracker.list_sessions!(scope: scope, load: :duration)
        |> Enum.split_with(& &1.end_datetime)

      tasks = finished |> Timetracker.group_sessions_by_title() |> Timetracker.apportion_minutes()

      {:ok,
       [
         organization: conn.assigns.current_org,
         project: project,
         month: month,
         current_month?: month == Navigation.current_month(),
         prepared_on: LocalDate.today(),
         tasks: tasks,
         total_minutes: tasks |> Enum.map(& &1.minutes) |> Enum.sum(),
         running_sessions: length(running)
       ]}
    else
      _ -> {:error, :unauthorized}
    end
  end

  defp title(report) do
    gettext("Hours report – %{project} – %{month}",
      project: report[:project].name,
      month: TimeFormatter.format_date(report[:month], "LLLL y")
    )
  end

  defp filename(report) do
    project =
      report[:project].name
      |> AnyAscii.transliterate()
      |> IO.iodata_to_binary()
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, "-")
      |> String.trim("-")

    "raport-godzin_#{project}_#{Calendar.strftime(report[:month], "%Y-%m")}.pdf"
  end
end
