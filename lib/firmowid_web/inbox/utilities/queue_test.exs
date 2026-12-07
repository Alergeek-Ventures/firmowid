defmodule FirmowidWeb.Inbox.Utilities.QueueTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.InvoicingFixtures

  alias Firmowid.Core.Member
  alias Firmowid.Scope
  alias Firmowid.Timetracker.LeaveRequest
  alias FirmowidWeb.Inbox.Utilities.Queue

  test "the month shows the income of the whole month, like the analysis" do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    seed_sales_invoice!(
      %{
        invoice_number: "FV/1/11/2026",
        buyer_full_name: "Buyer",
        buyer_display_name: "Buyer",
        seller_display_name: "Our Company",
        sale_date: ~D[2026-11-20],
        issue_date: ~D[2026-11-20],
        due_date: ~D[2026-11-20],
        payment_method: :transfer,
        currency: "PLN",
        buyer_type: :company,
        skip_invoicing: true,
        sales_invoice_items: [
          %{name: "Service", quantity: 1, unit: "pcs", unit_price: Decimal.new("1000.00")}
        ]
      },
      scope: scope
    )

    analysis_month =
      Firmowid.Analysis.get_organization_totals(~D[2026-11-01], ~D[2026-11-30], [], scope)

    assert [%{side: :sales, value: income}, %{side: :cost}] = Queue.month(scope, ~D[2026-11-10])
    refute Decimal.equal?(analysis_month.total_income, 0)

    assert income ==
             Money.to_string!(Money.new(:PLN, analysis_month.total_income),
               fractional_digits: 0,
               minimum_grouping_digits: 1
             )
  end

  test "a leave request from a member without an account still leads to their page" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = Scope.new!(admin, organization_id)
    organization = Firmowid.Core.get_organization!(organization_id, scope: scope)

    member =
      Ash.Seed.seed!(Member, %{
        organization_id: organization_id,
        name: "Jan Kowalski"
      })

    leave_request =
      Ash.Seed.seed!(LeaveRequest, %{
        organization_id: organization_id,
        member_id: member.id,
        starts_on: ~D[2026-03-02],
        ends_on: ~D[2026-03-03],
        category: :leave,
        reason: :vacation,
        status: :pending
      })

    item =
      scope
      |> Queue.attention_items(organization)
      |> Enum.find(&(&1.id == "leave-#{leave_request.id}"))

    assert item.person == "Jan Kowalski"
    assert item.href == "/zarzadzanie/pracownicy/#{member.id}/urlopy"
  end
end
