defmodule FirmowidWeb.Management.Controllers.ProjectReportTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.TimetrackerFixtures

  alias Firmowid.Timetracker.Session

  setup do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    project = project_fixture(%{organization_id: organization_id, name: "Sklep internetowy"})

    %{admin: admin, organization_id: organization_id, project: project}
  end

  test "lists the month's finished tasks and their total, without people or rates", %{
    conn: conn,
    admin: admin,
    organization_id: organization_id,
    project: project
  } do
    jan = employee!(organization_id, "Jan Kowalski")
    anna = employee!(organization_id, "Anna Nowak")

    session!(project, jan, "Koszyk", ~U[2026-04-02 09:00:00Z], ~U[2026-04-02 11:30:00Z])
    session!(project, anna, "Koszyk", ~U[2026-04-03 09:00:00Z], ~U[2026-04-03 10:00:00Z])
    session!(project, anna, "Płatności", ~U[2026-04-04 09:00:00Z], ~U[2026-04-04 09:45:00Z])
    session!(project, jan, "W toku", ~U[2026-04-05 09:00:00Z], nil)
    session!(project, jan, "Marzec", ~U[2026-03-31 09:00:00Z], ~U[2026-03-31 10:00:00Z])

    text =
      conn
      |> log_in_user(admin)
      |> get(report_path(project))
      |> html_response(200)
      |> report_text()

    assert text =~ "Koszyk 3 h 30 min Płatności 45 min Suma 4 h 15 min"

    for hidden <- [
          "W toku",
          "Marzec",
          "Kowalski",
          "Nowak",
          to_string(jan.email),
          to_string(anna.email),
          "137"
        ],
        do: refute(text =~ hidden, hidden)
  end

  test "refuses a foreign admin and an employee of the same company", %{
    organization_id: organization_id,
    project: project
  } do
    employee = employee!(organization_id, "Jan Kowalski")
    session!(project, employee, "Koszyk", ~U[2026-04-02 09:00:00Z], ~U[2026-04-02 10:00:00Z])

    for {label, actor} <- [{"foreign admin", admin_fixture()}, {"employee", employee}] do
      conn = build_conn() |> log_in_user(actor) |> get(report_path(project))

      assert conn.status == 401, label
      refute conn.resp_body =~ "Koszyk", label
    end
  end

  defp report_path(project), do: ~p"/zarzadzanie/projekty/#{project.id}/raport?miesiac=2026-04-01"

  defp report_text(html) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query("#project-report")
    |> LazyHTML.text()
    |> String.split()
    |> Enum.join(" ")
  end

  defp employee!(organization_id, name) do
    employee = user_in_org_fixture(organization_id, %{name: name, role: :employee})

    user_salary_fixture(%{
      user_id: employee.id,
      organization_id: organization_id,
      hourly_rate: Decimal.new("137.00")
    })

    employee
  end

  defp session!(project, user, title, start_datetime, end_datetime) do
    Ash.Seed.seed!(Session, %{
      organization_id: project.organization_id,
      project_id: project.id,
      member_id: user.member.id,
      title: title,
      start_datetime: start_datetime,
      end_datetime: end_datetime
    })
  end
end
