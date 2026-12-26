# credo:disable-for-this-file Credo.Check.Readability.Specs
defmodule Firmowid.Seeds.Transfers do
  @moduledoc """
  Data for the transfer batches: cost invoices to pay (two of one seller, one for split payment, one
  in euro, and one sold to a factor, paid in part before it was issued and added twice) and this
  month's complete payouts of Kinga and Tomasz; the other employees' lack details.
  """

  alias Firmowid.Payroll
  alias Firmowid.Payroll.MemberPayrollInput
  alias Firmowid.Scope
  alias Firmowid.Seeds.Helpers

  def seed!(%{bytecraft: organization, users: %{kira: admin, tomek: tomek}}) do
    prefix = Helpers.month_prefix(0)

    electrician = %{
      seller: "Zakład Elektryczny „Żarówka” Łukasz Gęślą-Jaźń Spółka z ograniczoną odpowiedzialnością",
      seller_display_name: "Żarówka",
      seller_nip: "4444444444",
      seller_address: "ul. Świętokrzyska 12/4, 00-044 Warszawa",
      account_number: "PL93102000030000777788889999"
    }

    printer = %{
      seller: "Drukarnia Przykładowa sp. z o.o.",
      seller_display_name: "Drukarnia Przykładowa",
      seller_nip: "1111111111",
      seller_address: "ul. Papierowa 7, 90-001 Łódź",
      account_number: "PL98124000010000111122224444",
      account_is_factors: true,
      paid_before_issue: Decimal.new("200.00"),
      description: "Druk katalogów"
    }

    invoices = [
      {"ZAR/1/#{prefix}", electrician, "PLN", "1234.56", %{description: "Wymiana oświetlenia w biurze"}},
      {"ZAR/2/#{prefix}", electrician, "PLN", "98.70", %{description: "Żarówki LED"}},
      {"BUD/#{prefix}",
       %{
         seller: "Budowa Przykładowa sp. z o.o.",
         seller_display_name: "Budowa Przykładowa",
         seller_nip: "7010000009",
         seller_address: "ul. Betonowa 3, 30-001 Kraków",
         account_number: "PL25124000010000111122223333"
       }, "PLN", "18450.00", %{description: "Prace remontowe", split_payment: true}},
      {"HOST/#{prefix}",
       %{
         seller: "Hosting Przykład GmbH",
         seller_display_name: "Hosting Przykład",
         seller_address: "Musterstraße 1, 10115 Berlin",
         account_number: "DE89370400440532013000"
       }, "EUR", "49.00", %{description: "Hosting"}},
      {"DRUK/#{prefix}", printer, "PLN", "860.00", %{}},
      {"druk/#{prefix}", printer, "PLN", "860.00", %{}}
    ]

    for {number, seller, currency, amount, attrs} <- invoices do
      Helpers.get_or_create_cost_invoice(
        number,
        organization.id,
        seller
        |> Map.merge(attrs)
        |> Map.merge(%{
          sale_date: Helpers.date_this_month(2),
          issue_date: Helpers.date_this_month(2),
          due_date: Date.add(Helpers.today(), 7),
          amount: Helpers.money!(currency, Decimal.negate(Decimal.new(amount))),
          vat_amount: Helpers.vat_from_gross(0),
          skip_invoicing: false
        })
      )
    end

    for {user, gross} <- [{admin, "12000"}, {tomek, "8000"}],
        do: seed_payout!(user.member.id, gross, Scope.new!(admin, organization.id))
  end

  defp seed_payout!(member_id, gross, scope) do
    month = Date.beginning_of_month(Helpers.today())

    Payroll.create_tax_declaration!(
      %{
        member_id: member_id,
        received_on: Date.shift(month, month: -1),
        applies_from: Date.shift(month, month: -1),
        tax_residency: :poland,
        pit2: :one_twelfth,
        employee_costs: :standard,
        youth_relief: :waived,
        pit0: :none,
        tax_mode: :standard,
        preferential: :none,
        copyright_costs: false,
        ppk: :none
      },
      scope: scope
    )

    MemberPayrollInput.create!(
      %{
        member_id: member_id,
        salary_month: month,
        payout_date: Date.end_of_month(month),
        payout_date_basis: :planned,
        gross: Decimal.new(gross),
        prior_taxable_income: Decimal.new(0),
        prior_social_base: Decimal.new(0),
        prior_exempt_income: Decimal.new(0),
        employer_ppk_income: Decimal.new(0),
        single_payment: true,
        standard_pay: true
      },
      scope: scope
    )
  end
end
