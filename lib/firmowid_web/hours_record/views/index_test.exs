defmodule FirmowidWeb.HoursRecord.Views.IndexTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.TimetrackerFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Blobs.Blob
  alias Firmowid.Core
  alias Firmowid.LocalDate
  alias Firmowid.Payroll
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Timetracker.HoursRecord
  alias FirmowidWeb.HoursRecord.Components.Status, as: HoursRecordStatus

  setup %{conn: conn} do
    admin = admin_fixture()
    # The name is required by hours-record flow guard in LiveView.
    employee =
      user_in_org_fixture(admin.member.organization_id, %{role: :employee, name: "Sable Orin"})

    create_employment_contract(employee)

    project =
      project_fixture(%{organization_id: admin.member.organization_id, name: "Hours Project"})

    user_project_fixture(employee.id, project.id, admin.member.organization_id)

    %{
      conn: log_in_user(conn, employee),
      employee: employee,
      project: project
    }
  end

  test "employee sees month breakdown and can submit signed hours record", %{
    conn: conn,
    employee: employee,
    project: project
  } do
    session_fixture(%{
      organization_id: employee.member.organization_id,
      project_id: project.id,
      user_id: employee.id,
      title: "S22 Session",
      start_datetime: ~U[2026-04-03 09:00:00Z],
      end_datetime: ~U[2026-04-03 11:15:00Z]
    })

    april = ~D[2026-04-01]
    {:ok, lv, html} = live(conn, ~p"/czasosledz/ewidencja?miesiac=#{Date.to_iso8601(april)}")

    assert html =~ "Hours Project"
    assert html =~ "Ewidencja godzin"
    assert html =~ "Do podpisu"

    lv
    |> element("button[phx-click='toggle-project'][phx-value-id='#{project.id}']")
    |> render_click()

    assert render(lv) =~ "S22 Session"

    pdf_path = ~p"/czasosledz/ewidencja/#{Date.to_iso8601(april)}/pdf"
    assert render(lv) =~ pdf_path

    lv
    |> element("a[phx-click='download']")
    |> render_click()

    lv
    |> element("#hours-record-confirm-sign")
    |> render_click()

    upload_fixture = Path.expand("../../../test/fixtures/receipt.png", __DIR__)

    lv
    |> file_input("#upload-form", :hours_record, [
      %{name: "signed-hours.png", content: File.read!(upload_fixture)}
    ])
    |> render_upload("signed-hours.png")

    lv
    |> form("#upload-form", %{})
    |> render_submit()

    refute has_element?(lv, "#upload-form")

    scope = %Scope{actor: employee, tenant: employee.member.organization_id}
    {:ok, submitted_record} = HoursRecord.by_month(employee.member.id, 4, 2026, scope: scope)
    assert submitted_record.number_of_hours == 3
  end

  test "the month in progress opens in the picker and shows the empty state before any session",
       %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/czasosledz/ewidencja")

    this_month = LocalDate.today() |> Date.beginning_of_month() |> Date.to_iso8601()

    assert has_element?(lv, "#selected_date[data-enabled-months*='#{this_month}']")
    assert has_element?(lv, "#hours-record-empty")
    refute has_element?(lv, "#hours-record-idle-projects")
  end

  test "downloading the record of the month in progress opens the sending steps", %{
    conn: conn,
    employee: employee,
    project: project
  } do
    month_start = Date.beginning_of_month(LocalDate.today())

    session_fixture(%{
      organization_id: employee.member.organization_id,
      project_id: project.id,
      user_id: employee.id,
      title: "Early Session",
      start_datetime: DateTime.new!(month_start, ~T[00:05:00]),
      end_datetime: DateTime.new!(month_start, ~T[02:05:00])
    })

    {:ok, lv, _html} = live(conn, ~p"/czasosledz/ewidencja")

    refute has_element?(lv, "#hours-record-empty")
    refute has_element?(lv, "#upload-form")

    render_hook(lv, "open-upload", %{})

    assert has_element?(lv, "#upload-form")
  end

  test "downloads the timesheet of a member with no name and no loaded account" do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id, %{role: :employee})

    member =
      Core.get_member!(employee.member.id,
        scope: %Scope{actor: admin, tenant: admin.member.organization_id}
      )

    html =
      render_component(&HoursRecordStatus.hours_record_status/1,
        hours_record: %{
          id: Ash.UUID.generate(),
          month: 12,
          year: 2026,
          submission_status: :submitted,
          change_requested_at: nil,
          change_request_reason: nil,
          change_request_decision: nil
        },
        member: member
      )

    assert html =~ "Ewidencja_2026_12_"
  end

  defp create_employment_contract(employee) do
    blob =
      Ash.Seed.seed!(Blob, %{
        blob_path: "/test/contracts/#{System.unique_integer([:positive])}.pdf",
        blob_checksum: "contract-#{System.unique_integer([:positive])}",
        original_filename: "contract.pdf",
        organization_id: employee.member.organization_id
      })

    Payroll.create_employment_contract!(
      %{
        starts_at: ~D[2023-01-10],
        salary: Money.new(:PLN, "100"),
        member_id: employee.member.id,
        blob_id: blob.id,
        position: "Software Developer"
      },
      scope: %Scope{
        actor: %SystemActor{
          org_id: employee.member.organization_id,
          role: :document_blob_processor
        },
        tenant: employee.member.organization_id
      }
    )
  end
end
