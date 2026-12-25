defmodule FirmowidWeb.Management.Controllers.ProjectReportTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.TimetrackerFixtures

  alias Firmowid.Timetracker.Session

  # Gotenberg is not available in CI, so rendering is stubbed with a fixed PDF body.
  setup do
    config = Application.fetch_env!(:firmowid, :gotenberg)
    Application.put_env(:firmowid, :gotenberg, Keyword.put(config, :plug, {Req.Test, :gotenberg}))
    on_exit(fn -> Application.put_env(:firmowid, :gotenberg, config) end)

    Req.Test.stub(:gotenberg, fn conn -> Plug.Conn.send_resp(conn, 200, "%PDF-1.4 report") end)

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
      |> document_text()

    assert text =~ "Koszyk 3 h 30 min Płatności 45 min Suma 4 h 15 min (4,25"

    for hidden <- [
          "W toku",
          "Marzec",
          "Kowalski",
          "Nowak",
          to_string(jan.email),
          to_string(anna.email)
        ],
        do: refute(text =~ hidden, hidden)

    # The hourly rate as a number of its own: the company's random NIP may contain these digits.
    refute text =~ ~r/(?<!\d)137(?!\d)/
  end

  test "the PDF downloads for the company's admin; other roles and a foreign admin are refused",
       %{
         admin: admin,
         organization_id: organization_id,
         project: project
       } do
    employee = employee!(organization_id, "Jan Kowalski")
    session!(project, employee, "Koszyk", ~U[2026-04-02 09:00:00Z], ~U[2026-04-02 10:00:00Z])

    # The invoicing role may read the project, so only the report itself refuses it.
    invoicing = user_in_org_fixture(organization_id, %{role: :invoicing})

    for {label, actor} <- [
          {"foreign admin", admin_fixture()},
          {"employee", employee},
          {"invoicing", invoicing}
        ],
        path <- [report_path(project), pdf_path(project)] do
      conn = build_conn() |> log_in_user(actor) |> get(path)

      assert conn.status == 401, "#{label} #{path}"
      refute conn.resp_body =~ "Koszyk", label
      refute conn.resp_body =~ "%PDF", label
    end

    conn = build_conn() |> log_in_user(admin) |> get(pdf_path(project))

    assert response(conn, 200) == "%PDF-1.4 report"
    assert get_resp_header(conn, "content-type") == ["application/pdf"]
    assert [disposition] = get_resp_header(conn, "content-disposition")
    assert disposition =~ "raport-godzin_sklep-internetowy_2026-04.pdf"
  end

  defp report_path(project), do: ~p"/zarzadzanie/projekty/#{project.id}/raport?miesiac=2026-04-01"

  defp pdf_path(project), do: ~p"/zarzadzanie/projekty/#{project.id}/raport/pdf?miesiac=2026-04-01"

  defp document_text(html) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query("#project-report-document")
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
