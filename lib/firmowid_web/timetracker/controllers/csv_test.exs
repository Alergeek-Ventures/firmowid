defmodule FirmowidWeb.Timetracker.Controllers.CsvTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.TimetrackerFixtures

  alias Firmowid.Core.Member
  alias Firmowid.Scope
  alias Firmowid.Timetracker.Session

  test "project csv exports session rows with expected columns", %{conn: conn} do
    admin = admin_fixture()
    employee = user_fixture(%{organization_id: admin.member.organization_id})

    project =
      project_fixture(%{organization_id: admin.member.organization_id, name: "CSV Project"})

    user_project_fixture(employee.id, project.id, admin.member.organization_id)

    Session.create!(
      %{
        project_id: project.id,
        member_id: employee.member.id,
        title: "=1+1",
        start_datetime: ~U[2026-04-02 09:00:00Z],
        end_datetime: ~U[2026-04-02 11:30:00Z]
      },
      scope: Scope.new!(employee, employee.member.organization_id)
    )

    conn = log_in_user(conn, admin)

    conn = get(conn, ~p"/czasosledz/projekty/#{project.id}/csv?miesiac=4&rok=2026")

    assert conn.status == 200
    assert conn |> get_resp_header("content-type") |> Enum.join(";") =~ "text/csv"
    assert conn.resp_body =~ "Użytkownik,Data,Czas trwania,Tytuł"
    assert conn.resp_body =~ "'=1+1"
    assert conn.resp_body =~ "2026-04-02"
  end

  test "project csv exports a member whose account was closed", %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    project = project_fixture(%{organization_id: organization_id, name: "Detached CSV Project"})
    member = Ash.Seed.seed!(Member, %{organization_id: organization_id, name: "Jan Kowalski"})

    Ash.Seed.seed!(Session, %{
      organization_id: organization_id,
      project_id: project.id,
      member_id: member.id,
      title: "Praca",
      start_datetime: ~U[2026-04-03 09:00:00Z],
      end_datetime: ~U[2026-04-03 10:00:00Z]
    })

    conn = log_in_user(conn, admin)
    conn = get(conn, ~p"/czasosledz/projekty/#{project.id}/csv?miesiac=4&rok=2026")

    assert conn.status == 200
    assert conn.resp_body =~ "Jan Kowalski"
    assert conn.resp_body =~ "2026-04-03"
  end

  # The owner admin's 200 with the same project and session rows is proven by
  # "project csv exports session rows with expected columns" above.
  test "project csv refuses a foreign admin and a same-organization employee" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    employee = user_fixture(%{organization_id: organization_id})
    project = project_fixture(%{organization_id: organization_id, name: "Csv Marker Project"})

    user_project_fixture(employee.id, project.id, organization_id)

    Session.create!(
      %{
        project_id: project.id,
        member_id: employee.member.id,
        title: "Csv Refused Marker",
        start_datetime: ~U[2026-04-02 09:00:00Z],
        end_datetime: ~U[2026-04-02 10:00:00Z]
      },
      scope: Scope.new!(employee, organization_id)
    )

    cases = [{"foreign admin", admin_fixture()}, {"same-organization employee", employee}]

    for {label, actor} <- cases do
      conn =
        build_conn()
        |> log_in_user(actor)
        |> get(~p"/czasosledz/projekty/#{project.id}/csv?miesiac=4&rok=2026")

      assert conn.status == 401, label
      refute conn.resp_body =~ "Csv Refused Marker", label
      refute conn.resp_body =~ "Csv Marker Project", label
    end
  end
end
