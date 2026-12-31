defmodule FirmowidWeb.Management.Views.EmployeePayoutTest do
  @moduledoc "Checks entering the facts of a payout on the employee profile."
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.PayrollFixtures
  import Phoenix.LiveViewTest

  alias Ash.Error.Forbidden
  alias Firmowid.Blobs.Blob
  alias Firmowid.Core
  alias Firmowid.Payroll
  alias Firmowid.Payroll.MemberPayrollInput
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  setup %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    employee = user_in_org_fixture(organization_id, %{name: "Jan Testowy"})
    scope = %Scope{actor: admin, tenant: organization_id}

    Payroll.add_employment_contract_by_hand!(
      %{
        member_id: employee.member.id,
        starts_at: ~D[2025-12-01],
        contract_type: :uop,
        payout_day: 10,
        payout_month_offset: 1,
        hourly_rate: 100
      },
      scope: scope
    )

    declaration_fixture!(employee.member.id, scope)

    Ash.Seed.update!(employee.member, %{bank_account_number: "PL61109010140000071219812874"})

    %{
      conn: log_in_user(conn, admin),
      employee: employee,
      scope: scope,
      card: "#employee-monthly-payout-#{employee.member.id}",
      path: &~p"/zarzadzanie/pracownicy/#{employee.member.id}/profil?miesiac=#{&1}"
    }
  end

  test "saves what is known, then shows the amount once nothing is missing", context do
    %{conn: conn, card: card, path: path} = context
    {:ok, lv, _html} = live(conn, path.("2026-01-01"))
    form = "#{card} form"

    # A contribution amount and its date are needed once the company says it transferred one:
    # one unanswered question becomes two missing facts.
    before = missing_count(lv)
    lv |> form(form, payout: %{ppk: "true"}) |> render_change()
    assert missing_count(lv) == before + 1
    lv |> form(form, payout: %{employer_ppk_income: ""}) |> render_submit()
    assert monthly_input(context, ~D[2026-01-01]) == nil

    lv |> form(form, payout: %{gross: "6000,00", ppk: "false"}) |> render_submit()

    input = monthly_input(context, ~D[2026-01-01])
    assert Decimal.equal?(input.employer_ppk_income, 0)
    assert input.single_payment == nil
    assert input.standard_pay == nil
    assert input.prior_social_base == nil
    refute has_element?(lv, form)

    lv |> element("#{card} button[phx-click=edit]") |> render_click()

    lv
    |> form(form,
      payout: %{
        payout_date: "2026-02-02",
        payout_date_basis: "actual",
        single_payment: "true",
        benefits: "false",
        prior_taxable_income: "0",
        prior_social_base: "0"
      }
    )
    |> render_submit()

    assert has_element?(lv, "#payout-status", "4420,43")
    assert monthly_input(context, ~D[2026-01-01]).standard_pay == true
  end

  test "a declaration saved in its card recalculates the payout card", context do
    %{conn: conn, card: card, path: path} = context
    {:ok, lv, _html} = live(conn, path.("2026-01-01"))

    lv
    |> form("#{card} form",
      payout: %{
        payout_date: "2026-02-02",
        payout_date_basis: "actual",
        gross: "6000",
        single_payment: "true",
        benefits: "false",
        ppk: "false",
        prior_taxable_income: "0",
        prior_social_base: "0"
      }
    )
    |> render_submit()

    assert has_element?(lv, "#payout-status", "4420,43")

    lv |> element("button[phx-click=toggle-tax-editor]") |> render_click()

    lv
    |> form("#employee-tax-declaration-form",
      declaration: %{
        received_on: "2026-01-15",
        applies_from: "2026-02-01",
        pit2: "one_twenty_fourth"
      }
    )
    |> render_submit()

    # The card refreshes through the tab, one message after the save's reply.
    render(lv)
    refute has_element?(lv, "#payout-status", "4420,43")
    assert has_element?(lv, "#payout-status", "4270,43")
  end

  test "clears the year's balances when the payout moves to another year", context do
    %{conn: conn, card: card, path: path} = context
    {:ok, lv, _html} = live(conn, path.("2026-11-01"))
    form = "#{card} form"

    lv |> form(form, payout: %{prior_social_base: "2000"}) |> render_change()
    assert has_element?(lv, ~s(input[name="payout[prior_social_base]"][value="2000"]))

    lv |> form(form, payout: %{payout_date: "2027-01-04"}) |> render_change()
    assert has_element?(lv, ~s(input[name="payout[prior_social_base]"][value=""]))
  end

  test "a person's save is newer than the document, and the next document newer still", context do
    %{conn: conn, card: card, path: path} = context
    import_statement!(context, %{gross: Decimal.new("6000")})

    {:ok, lv, _html} = live(conn, path.("2026-01-01"))
    assert has_element?(lv, card, "Zaktualizowano z dokumentu")

    lv |> element("#{card} button[phx-click=edit]") |> render_click()
    lv |> form("#{card} form", payout: %{gross: "7000"}) |> render_submit()

    input = monthly_input(context, ~D[2026-01-01])
    assert Decimal.equal?(input.gross, 7000)
    assert input.source_blob_id == nil
    refute has_element?(lv, card, "Zaktualizowano z dokumentu")

    import_statement!(context, %{gross: Decimal.new("8000")})
    assert Decimal.equal?(monthly_input(context, ~D[2026-01-01]).gross, 8000)
  end

  test "an open transfer editor keeps what was typed and writes back nothing a document replaced",
       context do
    %{conn: conn, employee: employee, scope: scope, path: path} = context
    typed = "PL27114020040000300201355387"
    {:ok, lv, _html} = live(conn, path.("2026-01-01"))

    lv |> element("button[phx-click=toggle_payout_editor]") |> render_click()

    lv
    |> form("#payout-form", %{bank_account_number: typed})
    |> render_change(%{"_target" => ["bank_account_number"]})

    # A document brings another rate and account while the editor is open.
    Payroll.create_salary!(
      %{member_id: employee.member.id, hourly_rate: 120, starts_at: DateTime.utc_now()},
      scope: scope
    )

    Ash.Seed.update!(employee.member, %{bank_account_number: "DE89370400440532013000"})
    send(lv.pid, {:employee_updated, employee.member})
    render(lv)

    assert has_element?(lv, ~s(input[name="bank_account_number"][value="#{typed}"]))
    assert has_element?(lv, ~s(input[name="hourly_rate"][value^="120"]))

    lv |> form("#payout-form") |> render_submit()

    assert [document_rate, _first_rate] =
             Payroll.list_salaries!(%{member_id: employee.member.id}, scope: scope)

    assert Decimal.equal?(document_rate.hourly_rate, 120)
    assert Ash.reload!(employee.member, scope: scope).bank_account_number == typed
  end

  test "an admin corrects the name and date of birth, and what is shared stays", context do
    %{conn: conn, employee: employee, scope: scope, path: path} = context
    {:ok, lv, _html} = live(conn, path.("2026-01-01"))

    lv |> element("#employee-data button[phx-click=toggle_identity_editor]") |> render_click()

    lv
    |> form("#identity-form", identity: %{name: "Jan Nowy", birthday: "1990-05-05"})
    |> render_submit()

    member = Core.get_member!(employee.member.id, scope: scope)
    assert member.name == "Jan Nowy"
    assert member.birthday == ~D[1990-05-05]
    assert member.birthday_visibility == :not_shared
    assert has_element?(lv, "h2", "Jan Nowy")

    employee_scope = %Scope{actor: employee, tenant: scope.tenant}

    assert {:error, %Forbidden{}} =
             Core.update_member_identity(member, %{name: "Ktoś Inny"}, scope: employee_scope)
  end

  defp missing_count(lv) do
    [count] =
      Regex.run(
        ~r/\d+/,
        lv |> element("p#payout-status") |> render() |> String.replace(~r/<[^>]+>/, "")
      )

    String.to_integer(count)
  end

  defp monthly_input(%{employee: employee, scope: scope}, month) do
    %{member_id: employee.member.id, salary_month: month}
    |> MemberPayrollInput.list!(scope: scope)
    |> List.first()
  end

  defp import_statement!(%{employee: employee, scope: %{tenant: organization_id}}, facts) do
    blob =
      Ash.Seed.seed!(Blob, %{
        blob_path: "/test/payroll/#{System.unique_integer([:positive])}.pdf",
        blob_checksum: "statement-#{System.unique_integer([:positive])}",
        original_filename: "statement.pdf",
        organization_id: organization_id
      })

    MemberPayrollInput.import_from_document!(
      Map.merge(
        %{member_id: employee.member.id, salary_month: ~D[2026-01-01], source_blob_id: blob.id},
        facts
      ),
      scope: %Scope{
        actor: %SystemActor{org_id: organization_id, role: :document_blob_processor},
        tenant: organization_id
      }
    )
  end
end
