defmodule Firmowid.Invoicing.RecurringInvoice.DetectionTest do
  @moduledoc "Which clients a cycle is proposed for, and the cycle it gives."
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.InvoicingFixtures

  alias Ash.Error.Invalid
  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.RecurringInvoice.Detection
  alias Firmowid.Invoicing.StripePayment
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias FirmowidWeb.Inbox.Utilities.Decisions
  alias FirmowidWeb.Inbox.Utilities.Queue.RegularInvoices

  setup do
    admin = admin_fixture(%{plan: :mini})
    scope = Scope.new!(admin, admin.member.organization_id)
    organization = Core.get_organization!(scope.tenant, scope: scope)
    Ash.Seed.update!(organization, %{address: "ul. Testowa 1, 00-001 Warszawa"})
    %{scope: scope, organization: organization}
  end

  test "the same invoice in three months in a row is a regular one", %{scope: scope} do
    invoice!(scope, ~D[2026-09-15])
    invoice!(scope, ~D[2026-10-17], buyer_id: "PL 526-104-08-28")
    last = invoice!(scope, ~D[2026-11-15])

    assert [%{issue_day: 15, planned: [~D[2026-12-15] | _]} = suggestion] =
             Detection.suggestions(scope, ~D[2026-12-01])

    assert suggestion.last.id == last.id
    assert length(suggestion.invoices) == 3

    # A whole month without an invoice ends the rhythm.
    assert [_still] = Detection.suggestions(scope, ~D[2026-12-31])
    assert [] = Detection.suggestions(scope, ~D[2027-01-01])
  end

  test "the last day of a month stays the last one", %{scope: scope} do
    for date <- [~D[2026-09-30], ~D[2026-10-31], ~D[2026-11-30]], do: invoice!(scope, date)

    assert [%{issue_day: 31, planned: [~D[2026-12-31], ~D[2027-01-31] | _]}] =
             Detection.suggestions(scope, ~D[2026-12-01])
  end

  test "an uneven client, or one invoiced from elsewhere, is not a regular one", %{scope: scope} do
    regular? = fn nip, last ->
      invoice!(scope, ~D[2026-09-15], buyer_id: nip)
      invoice!(scope, ~D[2026-10-15], buyer_id: nip)
      invoice!(scope, ~D[2026-11-15], [buyer_id: nip] ++ last)

      Enum.any?(Detection.suggestions(scope, ~D[2026-12-01]), &(&1.last.buyer_id == nip))
    end

    assert regular?.("5261040828", [])
    refute regular?.("7010001454", unit_price: Decimal.new("120.00"))
    refute regular?.("5252344078", currency: "EUR")
    refute regular?.("5213017228", external_id: "ORDER-1")
    refute regular?.("1132853869", ksef_number: "KSEF-1")

    for month <- 9..11,
        do:
          invoice!(scope, Date.new!(2026, month, 15),
            buyer_id: "9512417713",
            unit_price: Decimal.new(0)
          )

    invoice!(scope, ~D[2026-11-20], buyer_id: "5261040828")
    assert [] = Detection.suggestions(scope, ~D[2026-12-01])
  end

  test "adding begins one cycle with the last invoice, and the client is not proposed again", %{
    scope: scope,
    organization: organization
  } do
    today = LocalDate.today()
    month = Date.beginning_of_month(today)

    [_, _, last] =
      for back <- 3..1//-1,
          do: invoice!(scope, Date.shift(month, month: -back), name: "Opieka IT")

    assert [] = RegularInvoices.items(scope, %{organization | billing_plan: :free}, today)
    assert [%{decisions: [add, change]}] = RegularInvoices.items(scope, organization, today)

    assert {:done, _message} = Decisions.take(add, scope)
    assert {:settled, _message} = Decisions.take(change, scope)

    assert [cycle] = Invoicing.list_recurring_invoices!(scope: scope)
    assert %{rhythm: :monthly, issue_day: 1, automatic_from: nil, payment_days: 14} = cycle
    assert cycle.issue_date == last.issue_date

    assert [first | forecasts] = Invoicing.list_expected_invoices!(%{}, scope: scope, page: false)
    assert first.sales_invoice_id == last.id
    assert first.issued_automatically == false
    assert forecasts != []
    assert Enum.all?(forecasts, &(not Date.before?(&1.issue_date, today)))
    assert Enum.all?(forecasts, &Money.equal?(&1.amount, cycle.amount))

    assert [] = RegularInvoices.items(scope, organization, today)

    Invoicing.finish_recurring_invoice!(cycle, scope: scope)
    assert [] = RegularInvoices.items(scope, organization, today)
  end

  test "an accountant is not proposed a client who pays through Stripe", %{scope: scope} do
    user = user_fixture(%{role: :accountant, organization_id: scope.tenant})
    accountant = Scope.new!(user, scope.tenant)

    invoices = for month <- 9..11, do: invoice!(scope, Date.new!(2026, month, 15))
    assert [_regular] = Detection.suggestions(accountant, ~D[2026-12-01])

    Ash.Seed.seed!(StripePayment, %{
      id: hd(invoices).id,
      organization_id: scope.tenant,
      payment_intent_id: "pi_1",
      paid_at: ~U[2026-09-15 10:00:00Z],
      amount: Decimal.new("123.00"),
      currency: "PLN",
      status: :invoiced
    })

    assert [] = Detection.suggestions(accountant, ~D[2026-12-01])
  end

  test "the cycle keeps the settlement of a corrected invoice, and no cancelled one repeats", %{
    scope: scope
  } do
    charge = %{
      organization_id: scope.tenant,
      index: 0,
      kind: :charge,
      amount: Decimal.new("10.00"),
      reason: "Przesyłka"
    }

    invoice = invoice!(scope, ~D[2026-11-15], settlement_entries: [charge])

    correct! = fn price, quantity ->
      invoice!(scope, ~D[2026-11-20],
        ksef_invoice_kind: :kor,
        corrected_invoice_id: invoice.id,
        unit_price: Decimal.new(price),
        quantity: quantity
      )
    end

    correct!.("200.00", 1)
    cycle = Invoicing.repeat_invoice!(invoice.id, %{issue_day: 15}, scope: scope)

    current =
      Invoicing.get_sales_invoice!(invoice.id, scope: scope, load: [:effective_amount_due])

    assert Money.equal?(cycle.amount, Money.new(:PLN, "256.00"))
    assert Money.equal?(cycle.amount, current.effective_amount_due)

    cancelled = invoice!(scope, ~D[2026-11-16])

    invoice!(scope, ~D[2026-11-21],
      ksef_invoice_kind: :kor,
      corrected_invoice_id: cancelled.id,
      quantity: 0
    )

    assert {:error, %Invalid{}} =
             Invoicing.repeat_invoice(cancelled.id, %{issue_day: 15}, scope: scope)
  end

  test "another company's invoice cannot begin a cycle", %{scope: scope} do
    invoice = invoice!(scope, ~D[2026-11-15])
    other = admin_fixture(%{plan: :mini})
    other_scope = Scope.new!(other, other.member.organization_id)

    assert {:error, %Invalid{}} =
             Invoicing.repeat_invoice(invoice.id, %{issue_day: 15}, scope: other_scope)
  end

  defp invoice!(scope, date, attributes \\ []) do
    {price, attributes} = Keyword.pop(attributes, :unit_price, Decimal.new("100.00"))
    {name, attributes} = Keyword.pop(attributes, :name, "Hosting")
    {quantity, attributes} = Keyword.pop(attributes, :quantity, 1)

    seed_sales_invoice!(
      Map.merge(
        %{
          invoice_number: "FV/#{System.unique_integer([:positive])}",
          buyer_type: :company,
          buyer_full_name: "Acme Sp. z o.o.",
          buyer_id: "5261040828",
          buyer_country: "PL",
          buyer_address: "ul. Przykładowa 2, 00-002 Warszawa",
          sale_date: date,
          issue_date: date,
          due_date: Date.add(date, 14),
          payment_method: :transfer,
          seller_account_number: "PL61109010140000071219812874",
          currency: "PLN",
          skip_invoicing: true,
          sales_invoice_items: [
            %{name: name, quantity: quantity, unit: "szt.", unit_price: price, vat_rate: "23"}
          ]
        },
        Map.new(attributes)
      ),
      scope: scope
    )
  end
end
