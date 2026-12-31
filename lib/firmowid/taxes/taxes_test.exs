defmodule Firmowid.TaxesTest do
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias Firmowid.Analysis.EntityTag
  alias Firmowid.Analysis.EntryCategory
  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.InvoicingFixtures
  alias Firmowid.SystemActor
  alias Firmowid.Taxes
  alias Firmowid.Taxes.Forecast.Vat
  alias Firmowid.Taxes.Partner
  alias Firmowid.Taxes.TaxYear

  # A made-up tax micro-account: the NBP part 10100071222 after the check digits.
  @tax_account "PL12101000712222000123456789"
  # A made-up ZUS account: the NBP part 60000002026 after the check digits.
  @zus_account "PL12600000020262000123456789"

  setup do
    admin = admin_fixture()
    org_id = admin.member.organization_id
    scope = %Firmowid.Scope{actor: admin, tenant: org_id}

    %{admin: admin, org_id: org_id, scope: scope}
  end

  defp set_legal_form(scope, legal_form, is_vat_payer \\ true) do
    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Core.update_organization!(%{legal_form: legal_form, is_vat_payer: is_vat_payer},
      scope: scope
    )
  end

  defp partner(member_id, profit_share) do
    %{
      member_id: member_id,
      profit_share: profit_share,
      income_tax: :flat_tax,
      pit_advances: :monthly,
      social_insurance: :full,
      voluntary_sickness: false
    }
  end

  describe "saving a tax year" do
    test "only an admin saves it", %{admin: admin, org_id: org_id, scope: scope} do
      set_legal_form(scope, :sole_proprietorship)
      accountant = user_in_org_fixture(org_id, %{role: :accountant})
      accountant_scope = %Firmowid.Scope{actor: accountant, tenant: org_id}

      assert {:error, %Forbidden{}} =
               Taxes.create_tax_year(
                 %{year: 2026, vat_period: :monthly, partners: [partner(admin.member.id, 100)]},
                 scope: accountant_scope
               )

      assert {:ok, _tax_year} =
               Taxes.create_tax_year(
                 %{year: 2026, vat_period: :monthly, partners: [partner(admin.member.id, 100)]},
                 scope: scope
               )
    end

    test "rejects a partner from another organization", %{scope: scope} do
      set_legal_form(scope, :sole_proprietorship)
      outsider = admin_fixture()

      assert {:error, %Invalid{}} =
               Taxes.create_tax_year(
                 %{
                   year: 2026,
                   vat_period: :monthly,
                   partners: [partner(outsider.member.id, 100)]
                 },
                 scope: scope
               )

      assert Taxes.list_tax_years!(%{}, scope: scope) == []
    end

    test "requires the partners of the legal form to share the whole profit", %{
      admin: admin,
      org_id: org_id,
      scope: scope
    } do
      set_legal_form(scope, :civil_partnership)
      other = user_in_org_fixture(org_id)

      assert {:error, %Invalid{} = error} =
               Taxes.create_tax_year(
                 %{
                   year: 2026,
                   vat_period: :monthly,
                   partners: [partner(admin.member.id, 60), partner(other.member.id, 30)]
                 },
                 scope: scope
               )

      assert Exception.message(error) =~ "add up to 100%"

      assert {:error, %Invalid{}} =
               Taxes.create_tax_year(
                 %{year: 2026, vat_period: :monthly, partners: [partner(admin.member.id, 100)]},
                 scope: scope
               )

      # The failed saves leave neither the year nor its partners behind.
      assert Taxes.list_tax_years!(%{}, scope: scope) == []
      assert Partner.read!(scope: scope) == []

      assert {:ok, _tax_year} =
               Taxes.create_tax_year(
                 %{
                   year: 2026,
                   vat_period: :monthly,
                   partners: [partner(admin.member.id, 60), partner(other.member.id, 40)]
                 },
                 scope: scope
               )
    end
  end

  describe "suggest_tax_settings/2" do
    test "reads the period and form of the transfers to the tax micro-account", %{
      org_id: org_id,
      scope: scope
    } do
      bank_account = bank_account_fixture_for_organization!(org_id)

      transfer = fn creditor_account, title ->
        Ash.Seed.seed!(Transaction, %{
          organization_id: org_id,
          bank_account_id: bank_account.id,
          creditor_account: creditor_account,
          remittance_information_unstructured: title,
          amount: Money.new(:PLN, "-500"),
          booking_date: ~D[2026-03-20],
          value_date: ~D[2026-03-20]
        })
      end

      transfer.(@tax_account, "1234567890 26M01 PPE")
      transfer.(@tax_account, "/TI/N1234567890/OKR/26M02/SFP/PPE/")
      transfer.(@tax_account, "1234567890 26K01 VAT-7K")
      # The company's withholding for its employees, not the owner's income tax.
      transfer.(@tax_account, "PIT-4 26M02")
      # Not the tax micro-account.
      transfer.("PL61109010140000071219812874", "1234567890 26M02 PPL")

      suggestions = Map.new(Taxes.suggest_tax_settings!(2026, scope: scope), &{&1.setting, &1})

      assert %{
               vat_period: %{value: :quarterly},
               income_tax: %{value: :lump_sum, transfers: 2},
               pit_advances: %{value: :monthly}
             } = suggestions

      refute Map.has_key?(suggestions, :cit_advances)
    end

    test "reads periods that banks write out in the title", %{org_id: org_id, scope: scope} do
      bank_account = bank_account_fixture_for_organization!(org_id)

      for title <- [
            "CIT-8 K 02 2026",
            "CIT-8 K 03 2026",
            "VAT M 09 2026",
            "PIT-4 M 09 2026",
            "urząd skarbowy, CIT-8 04 K - NIP 1234567890 - Kwartał 2025"
          ] do
        Ash.Seed.seed!(Transaction, %{
          organization_id: org_id,
          bank_account_id: bank_account.id,
          creditor_account: @tax_account,
          remittance_information_unstructured: title,
          amount: Money.new(:PLN, "-500"),
          booking_date: ~D[2026-10-20],
          value_date: ~D[2026-10-20]
        })
      end

      assert [
               %{setting: :vat_period, value: :monthly, year: 2026, transfers: 1},
               %{setting: :cit_advances, value: :quarterly, year: 2026, transfers: 2}
             ] =
               Enum.sort_by(
                 Taxes.suggest_tax_settings!(2026, scope: scope),
                 &(&1.setting != :vat_period)
               )

      assert [%{setting: :cit_advances, value: :quarterly, year: 2025, transfers: 1}] =
               Taxes.suggest_tax_settings!(2025, scope: scope)
    end
  end

  describe "forecast_taxes/2" do
    defp seed_sales(scope, attrs, unit_price) do
      InvoicingFixtures.seed_sales_invoice!(
        Map.merge(
          %{
            invoice_type: :poland,
            invoice_number: "FV/#{System.unique_integer([:positive])}",
            sale_date: ~D[2026-01-10],
            issue_date: ~D[2026-01-10],
            due_date: ~D[2026-01-24],
            payment_method: :transfer,
            currency: "PLN",
            seller_nip: "1234567890",
            seller_display_name: "Acme Sp. z o.o.",
            seller_address: "ul. Testowa 1, 00-001 Warszawa",
            buyer_type: :company,
            buyer_id: "1234567890",
            buyer_full_name: "Buyer Sp. z o.o.",
            buyer_address: "ul. Testowa 2, 00-002 Warszawa",
            buyer_country: "PL",
            ksef_invoice_kind: :vat,
            sales_invoice_items: [
              %{
                name: "Programming service",
                quantity: Decimal.new(1),
                unit: "szt.",
                unit_price: unit_price
              }
            ]
          },
          attrs
        ),
        scope: scope
      )
    end

    defp create_company_tax_year(scope) do
      set_legal_form(scope, :limited_company)

      Taxes.create_tax_year!(
        %{
          year: 2026,
          vat_period: :monthly,
          cit_rate: :reduced,
          cit_advances: :quarterly,
          partners: []
        },
        scope: scope
      )
    end

    # The forecast as of a day after the year, which has no running period, unless a test says otherwise.
    defp forecast(scope, year \\ 2026, today \\ ~D[2027-01-01]),
      do: Taxes.forecast_taxes(year, scope: scope, private_arguments: %{today: today})

    defp seed_cost_invoice(scope, date, gross, vat) do
      Ash.Seed.seed!(
        CostInvoice,
        %{
          seller: "Supplier Sp. z o.o.",
          seller_display_name: "Supplier Sp. z o.o.",
          sale_date: date,
          issue_date: date,
          due_date: Date.add(date, 14),
          amount: Money.new!(:PLN, "-#{gross}"),
          vat_amount: Decimal.new(vat),
          description: "Services",
          invoice_identifier: "FV/#{System.unique_integer([:positive])}",
          organization_id: scope.tenant
        },
        tenant: scope.tenant
      )
    end

    test "counts invoices, corrections and cost invoices in their months, per organization", %{
      scope: scope
    } do
      create_company_tax_year(scope)

      invoice = seed_sales(scope, %{}, Decimal.new("1000"))

      seed_sales(
        scope,
        %{
          ksef_invoice_kind: :kor,
          corrected_invoice_id: invoice.id,
          sale_date: ~D[2026-02-10],
          issue_date: ~D[2026-02-10]
        },
        Decimal.new("600")
      )

      Ash.Seed.seed!(
        CostInvoice,
        %{
          seller: "Supplier Sp. z o.o.",
          seller_display_name: "Supplier Sp. z o.o.",
          sale_date: ~D[2026-01-12],
          issue_date: ~D[2026-01-12],
          due_date: ~D[2026-01-26],
          amount: Money.new!(:PLN, "-123.00"),
          vat_amount: Decimal.new("23"),
          description: "Services",
          invoice_identifier: "FV/1/2026",
          organization_id: scope.tenant
        },
        tenant: scope.tenant
      )

      # Another organization's invoice must not change this forecast.
      other = admin_fixture()
      other_scope = %Firmowid.Scope{actor: other, tenant: other.member.organization_id}
      seed_sales(other_scope, %{}, Decimal.new("5000"))

      assert {:ok, forecasts} = forecast(scope)
      vat = Enum.filter(forecasts, &(&1.kind == :vat))
      assert length(vat) == 12

      [january, february | _] = vat

      # 1000 net at 23% less 23 of input VAT.
      assert %{kind: :vat, period: "2026-01", due_date: ~D[2026-02-25]} = january
      assert Decimal.equal?(january.amount, 207)
      assert Decimal.equal?(january.details.output_vat, 230)
      assert Decimal.equal?(january.details.input_vat, 23)

      # The correction lowers the VAT from 230 to 138 in the month it is issued: 92 less.
      assert %{kind: :vat, period: "2026-02", due_date: ~D[2026-03-25]} = february
      assert Decimal.equal?(february.amount, 0)
      assert Decimal.equal?(february.details.output_vat, -92)
      assert Decimal.equal?(february.details.input_vat, 0)
    end

    test "says that the VAT leaves out sales under the margin scheme, and counts them gross as revenue",
         %{
           scope: scope
         } do
      create_company_tax_year(scope)
      seed_sales(scope, %{}, Decimal.new("1000"))

      seed_sales(
        scope,
        %{
          margin_scheme: :travel_agency,
          sales_invoice_items: [
            %{
              name: "Trip",
              quantity: Decimal.new(1),
              unit: "szt.",
              unit_price: Decimal.new("500"),
              vat_rate: nil
            }
          ]
        },
        Decimal.new("500")
      )

      assert {:ok, forecasts} = forecast(scope)
      assert [january, february | _] = Enum.filter(forecasts, &(&1.kind == :vat))

      assert Decimal.equal?(january.amount, 230)
      assert january.details.margin_scheme_invoices == 1
      period = &%{first: &1, last: Date.end_of_month(&1)}

      assert january.description ==
               Vat.without_margin_scheme(Vat.description(period.(~D[2026-01-01])))

      assert february.details.margin_scheme_invoices == 0
      assert february.description == Vat.description(period.(~D[2026-02-01]))

      # In mid-January February is projected from the months before January.
      assert {:ok, running} = forecast(scope, 2026, ~D[2026-01-15])

      assert [1, 0, 0 | _] =
               for(%{kind: :vat} = vat <- running, do: vat.details.margin_scheme_invoices)

      assert Decimal.equal?(Enum.find(forecasts, &(&1.kind == :cit)).details.income, 1500)
    end

    test "counts a correction that takes effect on its invoice's date in that invoice's month", %{
      scope: scope
    } do
      create_company_tax_year(scope)

      invoice = seed_sales(scope, %{}, Decimal.new("1000"))

      seed_sales(
        scope,
        %{
          ksef_invoice_kind: :kor,
          corrected_invoice_id: invoice.id,
          correction_effect: :original_date,
          sale_date: ~D[2026-02-10],
          issue_date: ~D[2026-02-10]
        },
        Decimal.new("600")
      )

      # A December invoice is out of this year's forecast, so its January correction stays there.
      december =
        seed_sales(
          scope,
          %{sale_date: ~D[2025-12-10], issue_date: ~D[2025-12-10]},
          Decimal.new("1000")
        )

      seed_sales(
        scope,
        %{
          ksef_invoice_kind: :kor,
          corrected_invoice_id: december.id,
          correction_effect: :original_date,
          sale_date: ~D[2026-01-15],
          issue_date: ~D[2026-01-15]
        },
        Decimal.new("600")
      )

      assert {:ok, forecasts} = forecast(scope)
      [january, february | _] = Enum.filter(forecasts, &(&1.kind == :vat))

      # Both corrections lower January's VAT by 92 each, from 230 to 46; February stays empty.
      assert Decimal.equal?(january.details.output_vat, 46)
      assert Decimal.equal?(february.details.output_vat, 0)
    end

    test "adds the typical rest of the running month from the three months before it", %{
      scope: scope
    } do
      create_company_tax_year(scope)

      # Invoices at the end of the month, 230 of output VAT each, and an invoice of 460 booked in
      # November before the 10th. The cost invoices bring 23 of input VAT, after the 10th too.
      for date <- [~D[2026-08-28], ~D[2026-09-29], ~D[2026-10-30]],
          do: seed_sales(scope, %{sale_date: date, issue_date: date}, Decimal.new("1000"))

      seed_sales(
        scope,
        %{sale_date: ~D[2026-11-05], issue_date: ~D[2026-11-05]},
        Decimal.new("2000")
      )

      seed_cost_invoice(scope, ~D[2026-09-15], "123.00", "23")
      seed_cost_invoice(scope, ~D[2026-10-20], "123.00", "23")

      {:ok, forecasts} = forecast(scope, 2026, ~D[2026-11-10])

      [october, november, december] =
        Enum.filter(forecasts, &(&1.kind == :vat and &1.period >= "2026-10"))

      # Booked 460 and the typical rest, the median of 230 in each of 3 months; input VAT: the median
      # of 0, 23 and 23 is 23.
      assert Decimal.equal?(november.details.output_vat, 690)
      assert Decimal.equal?(november.details.projected_output_vat, 230)
      assert Decimal.equal?(november.details.input_vat, 23)
      assert Decimal.equal?(november.details.projected_input_vat, 23)
      assert Decimal.equal?(november.amount, 667)

      # A month that ended counts the documents only; the one ahead gets the typical month: 230 of
      # output VAT less 23 of input VAT.
      assert Decimal.equal?(october.amount, 207)
      assert Decimal.equal?(october.details.projected_output_vat, 0)
      assert Decimal.equal?(december.amount, 207)
      assert Decimal.equal?(december.details.projected_output_vat, 230)

      {:ok, later} = forecast(scope)
      assert Enum.find(later, &(&1.kind == :vat and &1.period == "2026-10")) == october
      later_november = Enum.find(later, &(&1.kind == :vat and &1.period == "2026-11"))
      assert Decimal.equal?(later_november.details.projected_output_vat, 0)
      assert Decimal.equal?(later_november.amount, 460)
    end

    test "projects the typical month into the periods ahead, also in the next year", %{
      scope: scope
    } do
      create_company_tax_year(scope)

      Taxes.create_tax_year!(
        %{
          year: 2027,
          vat_period: :monthly,
          cit_rate: :reduced,
          cit_advances: :quarterly,
          partners: []
        },
        scope: scope
      )

      for date <- [~D[2026-08-28], ~D[2026-09-29], ~D[2026-10-30]],
          do: seed_sales(scope, %{sale_date: date, issue_date: date}, Decimal.new("1000"))

      today = ~D[2026-11-27]
      {:ok, this_year} = forecast(scope, 2026, today)
      {:ok, next_year} = forecast(scope, 2027, today)

      december = Enum.find(this_year, &(&1.kind == :vat and &1.period == "2026-12"))
      january = Enum.find(next_year, &(&1.kind == :vat and &1.period == "2027-01"))
      february = Enum.find(next_year, &(&1.kind == :vat and &1.period == "2027-02"))

      # The typical month: 230 of output VAT in each of the three months before November.
      for forecast <- [december, january] do
        assert Decimal.equal?(forecast.amount, 230)
        assert Decimal.equal?(forecast.details.projected_output_vat, 230)
      end

      # February is beyond the horizon, which ends on 31 January.
      assert Decimal.equal?(february.amount, 0)
      assert Decimal.equal?(february.details.projected_output_vat, 0)
    end

    test "falls back to the median payment when a sole proprietorship issues no sales invoices",
         %{
           admin: admin,
           org_id: org_id,
           scope: scope
         } do
      set_legal_form(scope, :sole_proprietorship)

      Taxes.create_tax_year!(
        %{year: 2026, vat_period: :monthly, partners: [partner(admin.member.id, 100)]},
        scope: scope
      )

      bank_account = bank_account_fixture_for_organization!(org_id)

      for {number, date, amount} <- [
            {"07", ~D[2026-08-20], "-900"},
            {"08", ~D[2026-09-21], "-1100"},
            {"09", ~D[2026-10-22], "-1000"}
          ] do
        Ash.Seed.seed!(Transaction, %{
          organization_id: org_id,
          bank_account_id: bank_account.id,
          creditor_account: @tax_account,
          remittance_information_unstructured: "1234567890 26M#{number} VAT",
          amount: Money.new!(:PLN, amount),
          booking_date: date,
          value_date: date
        })
      end

      today = ~D[2026-11-10]
      {:ok, forecasts} = forecast(scope, 2026, today)
      november = Enum.find(forecasts, &(&1.kind == :vat and &1.period == "2026-11"))

      assert Decimal.equal?(november.amount, 1000)
      assert Decimal.equal?(november.details.documents_amount, 0)
      assert Decimal.equal?(november.details.typical_payment, 1000)

      # The forecaster that saves the expectations reads the transfers as well.
      forecaster_forecasts =
        Taxes.forecast_taxes!(2026, scope: forecaster(org_id), private_arguments: %{today: today})

      assert november ==
               Enum.find(forecaster_forecasts, &(&1.kind == :vat and &1.period == "2026-11"))
    end

    defp seed_transfer(org_id, account, title, date, amount) do
      Ash.Seed.seed!(Transaction, %{
        organization_id: org_id,
        bank_account_id: bank_account_fixture_for_organization!(org_id).id,
        creditor_account: account,
        remittance_information_unstructured: title,
        amount: Money.new!(:PLN, amount),
        booking_date: date,
        value_date: date
      })
    end

    # VAT of July to September and ZUS booked in August to October, as paid by a company without settings.
    defp seed_payments(org_id) do
      for {number, date, amount} <- [
            {"07", ~D[2026-08-20], "-900"},
            {"08", ~D[2026-09-21], "-1100"},
            {"09", ~D[2026-10-22], "-1000"}
          ] do
        seed_transfer(org_id, @tax_account, "1234567890 26M#{number} VAT", date, amount)
        seed_transfer(org_id, @zus_account, nil, Date.add(date, -10), "-500")
      end
    end

    test "uses the settings of the latest saved year before a year without any", %{scope: scope} do
      create_company_tax_year(scope)

      assert {:ok, forecasts} = forecast(scope, 2027)
      vat = Enum.filter(forecasts, &(&1.kind == :vat))
      assert length(vat) == 12

      assert Enum.map(Enum.filter(forecasts, &(&1.kind == :cit)), & &1.period) ==
               ~w(2027-Q1 2027-Q2 2027-Q3 2027-Q4)

      assert %{due_date: ~D[2027-02-25], period_start: ~D[2027-01-01]} = hd(vat)

      # An earlier year has no settings to carry.
      assert {:ok, []} = forecast(scope, 2025)
    end

    test "forecasts VAT and ZUS from the payments of an organization without a tax year, and saves them",
         %{org_id: org_id, scope: scope} do
      seed_payments(org_id)
      today = ~D[2026-11-10]

      assert {:ok, forecasts} = forecast(scope, 2026, today)
      assert [:vat, :zus] = forecasts |> Enum.map(& &1.kind) |> Enum.uniq()

      # The suggested VAT period forecasts VAT from the (empty) documents, which do not track the
      # payments: October to December, not past due, take the typical payment; earlier months stay.
      corrected = Enum.filter(forecasts, &is_map_key(&1.details, :typical_payment))

      assert Enum.all?(
               corrected,
               &(&1.member_id == nil and Decimal.equal?(&1.details.typical_payment, &1.amount))
             )

      assert ~w(2026-10 2026-11 2026-12) ==
               for(%{kind: :vat} = forecast <- corrected, do: forecast.period)

      assert Decimal.equal?(hd(corrected).amount, 1000)
      assert Decimal.equal?(List.last(corrected).amount, 500)

      # The horizon reaches January 2027 too: four VAT and four ZUS payments.
      assert {:ok, 8} =
               Taxes.save_tax_forecasts(%{},
                 scope: forecaster(org_id),
                 private_arguments: %{today: today}
               )

      assert %{"vat:2026-11" => vat, "zus:2027-01" => zus} = saved(scope)
      assert Money.equal?(vat.amount, Money.new!(:PLN, "-1000"))
      assert Money.equal?(zus.amount, Money.new!(:PLN, "-500"))

      # Settings that forecast the kinds replace the expectations keyed without an owner.
      set_legal_form(scope, :sole_proprietorship)
      owner = scope.actor.member.id

      Taxes.create_tax_year!(%{year: 2026, vat_period: :monthly, partners: [partner(owner, 100)]},
        scope: scope
      )

      assert {:ok, _changes} =
               Taxes.save_tax_forecasts(%{},
                 scope: forecaster(org_id),
                 private_arguments: %{today: today}
               )

      keys = scope |> saved() |> Map.keys()
      assert "vat:2026-11" in keys
      assert "zus:2026-11:#{owner}" in keys
      refute "zus:2026-11" in keys
    end

    # VAT transfers of July to September, 920 each, as paid by a company without any saved tax year.
    defp seed_vat_transfers(org_id) do
      for {number, date} <- [
            {"07", ~D[2026-08-20]},
            {"08", ~D[2026-09-21]},
            {"09", ~D[2026-10-22]}
          ] do
        seed_transfer(org_id, @tax_account, "1234567890 26M#{number} VAT", date, "-920")
      end
    end

    defp november_vat(scope) do
      assert {:ok, forecasts} = forecast(scope, 2026, ~D[2026-11-10])
      Enum.find(forecasts, &(&1.kind == :vat and &1.period == "2026-11"))
    end

    test "forecasts VAT from the documents with the suggested period when they track the payments",
         %{
           org_id: org_id,
           scope: scope
         } do
      seed_vat_transfers(org_id)

      # 4000 net at 23% is the 920 paid, in each reference month.
      for date <- [~D[2026-07-10], ~D[2026-08-10], ~D[2026-09-10], ~D[2026-11-03]] do
        seed_sales(scope, %{sale_date: date, issue_date: date}, Decimal.new("4000"))
      end

      november = november_vat(scope)

      refute is_map_key(november.details, :typical_payment)
      assert Decimal.compare(november.details.output_vat, 920) in [:gt, :eq]
    end

    test "takes the typical payment where the documents do not track the suggested period's payments",
         %{
           org_id: org_id,
           scope: scope
         } do
      seed_vat_transfers(org_id)

      seed_sales(
        scope,
        %{sale_date: ~D[2026-11-03], issue_date: ~D[2026-11-03]},
        Decimal.new("100")
      )

      november = november_vat(scope)

      assert Decimal.equal?(november.amount, 920)
      assert Decimal.equal?(november.details.typical_payment, 920)
      assert Decimal.equal?(november.details.documents_amount, 23)
    end

    test "forecasts from the one quarterly payment of a history of 90 days", %{
      org_id: org_id,
      scope: scope
    } do
      # The history starts on 12 August: the third quarter, due on 26 October, is the only known one
      # of the three before 10 November (the second was due on 27 July).
      seed_transfer(org_id, "PL12100000000000000000000001", "Coffee", ~D[2026-08-12], "-10")
      seed_transfer(org_id, @tax_account, "/OKR/26K03/SFP/VAT/", ~D[2026-10-20], "-1500")

      assert {:ok, forecasts} = forecast(scope, 2026, ~D[2026-11-10])

      assert %{amount: amount} =
               Enum.find(forecasts, &(&1.kind == :vat and &1.period == "2026-Q4"))

      assert Decimal.equal?(amount, 1500)
    end

    test "is due on the 15th for the ZUS of a limited company forecast from payments", %{
      org_id: org_id,
      scope: scope
    } do
      create_company_tax_year(scope)
      seed_payments(org_id)

      assert {:ok, forecasts} = forecast(scope, 2026, ~D[2026-11-10])
      zus = Enum.filter(forecasts, &(&1.kind == :zus))

      assert %{due_date: ~D[2026-12-15], period: "2026-11"} =
               Enum.find(zus, &(&1.period == "2026-11"))
    end

    test "forecasts the CIT advance of a limited company from net revenue and costs", %{
      scope: scope
    } do
      create_company_tax_year(scope)

      seed_sales(scope, %{}, Decimal.new("10000"))

      Ash.Seed.seed!(
        CostInvoice,
        %{
          seller: "Supplier Sp. z o.o.",
          seller_display_name: "Supplier Sp. z o.o.",
          sale_date: ~D[2026-01-12],
          issue_date: ~D[2026-01-12],
          due_date: ~D[2026-01-26],
          amount: Money.new!(:PLN, "-1230.00"),
          vat_amount: Decimal.new("230"),
          description: "Services",
          invoice_identifier: "FV/2/2026",
          organization_id: scope.tenant
        },
        tenant: scope.tenant
      )

      assert {:ok, forecasts} = forecast(scope)
      assert [first_quarter | _] = cit = Enum.filter(forecasts, &(&1.kind == :cit))
      assert length(cit) == 4

      # 10 000 of revenue less 1 000 of costs is taxed at 9%.
      assert %{period: "2026-Q1", due_date: ~D[2026-04-20]} = first_quarter
      assert Decimal.equal?(first_quarter.amount, 810)
      assert Decimal.equal?(first_quarter.details.income, 9000)
      assert first_quarter.details.cost_invoices_without_vat == 0
    end

    test "counts a skipped outgoing transfer as a CIT cost only when the analysis categorized it",
         %{
           org_id: org_id,
           scope: scope
         } do
      create_company_tax_year(scope)
      seed_sales(scope, %{}, Decimal.new("10000"))
      bank_account = bank_account_fixture_for_organization!(org_id)

      transfer = fn name ->
        Ash.Seed.seed!(Transaction, %{
          organization_id: org_id,
          bank_account_id: bank_account.id,
          creditor_name: name,
          remittance_information_unstructured: "Payment",
          amount: Money.new!(:PLN, "-1000"),
          booking_date: ~D[2026-01-15],
          value_date: ~D[2026-01-15],
          skip_invoicing: true
        })
      end

      first_quarter = fn ->
        {:ok, forecasts} = forecast(scope)
        Enum.find(forecasts, &(&1.kind == :cit and &1.period == "2026-Q1"))
      end

      classified = transfer.("Acme Hosting")
      catch_all = transfer.("Acme Misc")
      transfer.("Acme Exchange")

      # Neither transfer is classified: no costs.
      assert Decimal.equal?(first_quarter.().details.costs, 0)

      Ash.Seed.seed!(
        EntryCategory,
        %{
          organization_id: org_id,
          entity_type: :transaction,
          resource_id: classified.id,
          category: :software,
          probability: 0.9,
          probabilities: %{"software" => 0.9}
        },
        tenant: org_id
      )

      # A transfer in the catch-all category `other` is not a cost either.
      Ash.Seed.seed!(
        EntryCategory,
        %{
          organization_id: org_id,
          entity_type: :transaction,
          resource_id: catch_all.id,
          category: :other,
          probability: 0.9,
          probabilities: %{"other" => 0.9}
        },
        tenant: org_id
      )

      # Only the classified one lowers the income: 9% of 9 000.
      forecast = first_quarter.()
      assert Decimal.equal?(forecast.details.costs, 1000)
      assert Decimal.equal?(forecast.amount, 810)
    end

    test "counts a categorized incoming skipped transfer as PIT revenue and tells that part", %{
      admin: admin,
      org_id: org_id,
      scope: scope
    } do
      set_legal_form(scope, :sole_proprietorship)

      Taxes.create_tax_year!(
        %{
          year: 2026,
          vat_period: :monthly,
          partners: [%{partner(admin.member.id, 100) | income_tax: :tax_scale}]
        },
        scope: scope
      )

      bank_account = bank_account_fixture_for_organization!(org_id)

      payout = fn debtor_name ->
        Ash.Seed.seed!(Transaction, %{
          organization_id: org_id,
          bank_account_id: bank_account.id,
          debtor_name: debtor_name,
          remittance_information_unstructured: "Payout",
          amount: Money.new!(:PLN, "1000"),
          booking_date: ~D[2026-01-15],
          value_date: ~D[2026-01-15],
          skip_invoicing: true
        })
      end

      categorize = fn transaction, category ->
        Ash.Seed.seed!(
          EntryCategory,
          %{
            organization_id: org_id,
            entity_type: :transaction,
            resource_id: transaction.id,
            category: category,
            probability: 0.9,
            probabilities: %{Atom.to_string(category) => 0.9}
          },
          tenant: org_id
        )
      end

      january = fn ->
        {:ok, forecasts} = forecast(scope)
        Enum.find(forecasts, &(&1.kind == :pit and &1.period == "2026-01"))
      end

      counted = payout.("Acme Terminals")
      payout.("Acme Terminals")
      tax_office = payout.("Urząd Skarbowy w Testowie")
      zus = payout.("Zakład Ubezpieczeń Społecznych")
      grant = payout.("Acme Fund")
      internal = payout.("Acme Cash")

      EntityTag.set_entity_category!(
        %{entity_type: :transaction, resource_id: internal.id, kind: :internal},
        scope: scope
      )

      # Nothing is classified: no revenue.
      assert Decimal.equal?(january.().details.revenue, 0)

      categorize.(counted, :sales)
      categorize.(tax_office, :sales)
      categorize.(zus, :sales)
      categorize.(grant, :other_income)
      categorize.(internal, :sales)

      # Only the payout classified as sales counts, and the details tell it came from a transfer.
      details = january.().details
      assert Decimal.equal?(details.revenue, 1000)
      assert Decimal.equal?(details.transfer_revenue, 1000)
    end

    test "forecasts the owner's PIT advances and ZUS, and nothing of the kind for a limited company",
         %{
           admin: admin,
           scope: scope
         } do
      set_legal_form(scope, :sole_proprietorship)

      Taxes.create_tax_year!(
        %{
          year: 2026,
          vat_period: :monthly,
          partners: [
            Map.put(
              %{partner(admin.member.id, 100) | income_tax: :tax_scale},
              :voluntary_sickness,
              true
            )
          ]
        },
        scope: scope
      )

      seed_sales(scope, %{}, Decimal.new("1000"))

      assert {:ok, forecasts} = forecast(scope)
      assert [:vat, :pit, :zus] = forecasts |> Enum.map(& &1.kind) |> Enum.uniq()

      pit = Enum.filter(forecasts, &(&1.kind == :pit))
      zus = Enum.filter(forecasts, &(&1.kind == :zus))
      assert length(pit) == 12
      assert length(zus) == 12
      assert Enum.all?(pit ++ zus, &(&1.member_id == admin.member.id))

      # 1 926,76 of social contributions with sickness and the Labour Fund, and the January minimum
      # of health, as December had no income.
      assert %{period: "2026-01", due_date: ~D[2026-02-20]} = january = hd(zus)
      assert Decimal.equal?(january.amount, "2241.72")

      # The contributions exceed the income, so no tax is due.
      assert Decimal.equal?(hd(pit).details.revenue, 1000)
      assert Decimal.equal?(hd(pit).amount, 0)

      other = admin_fixture()
      other_scope = %Firmowid.Scope{actor: other, tenant: other.member.organization_id}
      create_company_tax_year(other_scope)

      assert {:ok, company_forecasts} = forecast(other_scope)
      assert Enum.all?(company_forecasts, &(&1.kind in [:vat, :cit]))
    end

    test "is for admins only, and empty for a year that was not saved", %{
      org_id: org_id,
      scope: scope
    } do
      create_company_tax_year(scope)
      accountant = user_in_org_fixture(org_id, %{role: :accountant})
      accountant_scope = %Firmowid.Scope{actor: accountant, tenant: org_id}

      assert {:error, %Forbidden{}} = Taxes.forecast_taxes(2026, scope: accountant_scope)
      assert {:error, %Forbidden{}} = Taxes.suggest_tax_settings(2026, scope: accountant_scope)
      assert {:ok, []} = Taxes.list_tax_years(%{}, scope: accountant_scope)
      assert {:ok, []} = Partner.read(scope: accountant_scope)

      assert {:ok, []} = forecast(scope, 2025)
    end
  end

  describe "save_tax_forecasts/2" do
    @today ~D[2026-02-05]

    defp forecaster(org_id),
      do: %Firmowid.Scope{actor: %SystemActor{org_id: org_id, role: :tax_forecaster}, tenant: org_id}

    defp save_forecasts(org_id),
      do: Taxes.save_tax_forecasts(%{}, scope: forecaster(org_id), private_arguments: %{today: @today})

    defp saved(scope) do
      %{forecast: true}
      |> Finances.list_expected_transactions!(scope: scope, load: [:is_fulfilled])
      |> Map.new(&{&1.forecast_key, &1})
    end

    test "leaves an amount a person saved alone until they undo the edit", %{
      org_id: org_id,
      scope: scope
    } do
      create_company_tax_year(scope)
      seed_sales(scope, %{}, Decimal.new("10000"))
      save_forecasts(org_id)
      vat = saved(scope)["vat:2026-01"]

      accountant = user_in_org_fixture(org_id, %{role: :accountant})
      accountant_scope = %Firmowid.Scope{actor: accountant, tenant: org_id}

      edit =
        &Finances.update_manual_expected_transaction(vat, %{amount: Money.new!(:PLN, &1)}, scope: accountant_scope)

      assert {:error, %{errors: [%{message: message}]}} = edit.("4031")
      assert message =~ "sign"
      assert {:ok, _edited} = edit.("0")
      assert {:ok, _edited} = edit.("-4031")

      # The forecast changes and drops the payment altogether; the saved amount stays, only once.
      seed_sales(scope, %{}, Decimal.new("50000"))
      save_forecasts(org_id)
      edited = saved(scope)["vat:2026-01"]
      assert Money.equal?(edited.amount, Money.new!(:PLN, "-4031"))
      assert Money.equal?(edited.automatic_amount, vat.amount)
      assert edited.automatic_date == vat.date
      assert edited.edited_at

      for operation <- [
            &Finances.update_expected_transaction_forecast(&1, %{description: "x"}, scope: forecaster(org_id)),
            &Finances.destroy_expected_transaction(&1, scope: forecaster(org_id))
          ],
          do: assert({:error, %Forbidden{}} = operation.(edited))

      viewer = user_in_org_fixture(org_id, %{role: :invoicing})

      assert {:error, %Forbidden{}} =
               Finances.restore_automatic_expected_transaction(edited,
                 scope: %Firmowid.Scope{actor: viewer, tenant: org_id}
               )

      restored = Finances.restore_automatic_expected_transaction!(edited, scope: accountant_scope)
      assert Money.equal?(restored.amount, vat.amount)
      assert restored.edited_at == nil

      save_forecasts(org_id)
      recalculated = saved(scope)["vat:2026-01"]
      assert Money.equal?(recalculated.amount, Money.new!(:PLN, "-13800"))

      # The same amount as calculated is an answer too, also when the forecast changed it meanwhile.
      seed_sales(scope, %{}, Decimal.new("50000"))
      save_forecasts(org_id)
      refute Money.equal?(saved(scope)["vat:2026-01"].amount, recalculated.amount)

      Finances.update_manual_expected_transaction!(recalculated, %{amount: recalculated.amount}, scope: accountant_scope)

      save_forecasts(org_id)
      assert Money.equal?(saved(scope)["vat:2026-01"].amount, recalculated.amount)
    end

    test "keeps one expectation per payment that is due, for its organization only", %{
      org_id: org_id,
      scope: scope
    } do
      create_company_tax_year(scope)
      seed_sales(scope, %{}, Decimal.new("10000"))

      other = admin_fixture()
      other_id = other.member.organization_id
      other_scope = %Firmowid.Scope{actor: other, tenant: other_id}

      Finances.create_expected_transaction!(
        %{
          date: ~D[2026-02-25],
          amount: Money.new!(:PLN, "-1"),
          description: "Other company's VAT"
        },
        scope: forecaster(other_id),
        private_arguments: %{forecast_key: "vat:2026-01"}
      )

      # The horizon of 5 February ends on 30 April: four VAT months and the first two CIT quarters.
      assert {:ok, 6} = save_forecasts(org_id)

      # January's VAT is due soon, the running February's VAT is its typical rest (the one
      # invoice of January comes after the 5th too), March and April the typical month and the
      # first quarter's CIT advance later.
      assert %{"vat:2026-01" => vat, "vat:2026-02" => february, "cit:2026-Q1" => cit} =
               expected = saved(scope)

      assert map_size(expected) == 6

      assert Enum.sort(Map.keys(expected) -- ["vat:2026-01", "vat:2026-02", "cit:2026-Q1"]) ==
               ["cit:2026-Q2", "vat:2026-03", "vat:2026-04"]

      assert vat.date == ~D[2026-02-25]
      assert Money.equal?(vat.amount, Money.new!(:PLN, "-2300"))
      assert vat.counterparty_name == "Urząd Skarbowy"
      assert vat.description =~ "01/2026"
      assert february.date == ~D[2026-03-25]
      assert Money.equal?(february.amount, Money.new!(:PLN, "-2300"))
      assert cit.date == ~D[2026-04-20]

      # 10 000 booked, and the same for the rest of February and for March: 9% of 30 000.
      assert Money.equal?(cit.amount, Money.new!(:PLN, "-2700"))

      # Running it again changes nothing.
      assert {:ok, 0} = save_forecasts(org_id)
      assert saved(scope) == expected

      # The other organization's expectation is not recalculated or removed.
      assert [%{amount: amount, description: "Other company's VAT"}] =
               Finances.list_expected_transactions!(%{}, scope: other_scope)

      assert Money.equal?(amount, Money.new!(:PLN, "-1"))

      # Nobody runs it by hand, and the job of one organization cannot be pointed at another.
      assert {:error, %Forbidden{}} = Taxes.save_tax_forecasts(%{}, scope: scope)

      assert {:error, %Forbidden{}} =
               Taxes.save_tax_forecasts(%{}, scope: %{forecaster(other_id) | tenant: org_id})
    end

    test "recalculates an expectation until a bank transaction fulfils it", %{
      org_id: org_id,
      scope: scope
    } do
      create_company_tax_year(scope)
      seed_sales(scope, %{}, Decimal.new("10000"))
      assert {:ok, 6} = save_forecasts(org_id)

      %{"vat:2026-01" => vat, "cit:2026-Q1" => cit} = saved(scope)

      payment =
        Ash.Seed.seed!(Transaction, %{
          organization_id: org_id,
          bank_account_id: bank_account_fixture_for_organization!(org_id).id,
          creditor_name: "Urząd Skarbowy",
          amount: Money.new!(:PLN, "-2300"),
          booking_date: ~D[2026-02-03],
          value_date: ~D[2026-02-03]
        })

      Finances.connect_expected_transaction_transactions!(vat, [payment.id], scope: scope)

      seed_sales(
        scope,
        %{sale_date: ~D[2026-01-20], issue_date: ~D[2026-01-20]},
        Decimal.new("5000")
      )

      # The VAT of February to April and the CIT advances of both quarters follow the new invoice.
      assert {:ok, 5} = save_forecasts(org_id)

      # The fulfilled expectation keeps its amount, the others follow the forecast.
      assert %{"vat:2026-01" => fulfilled, "vat:2026-02" => february, "cit:2026-Q1" => followed} =
               saved(scope)

      assert fulfilled.id == vat.id
      assert Money.equal?(fulfilled.amount, Money.new!(:PLN, "-2300"))
      assert Money.equal?(february.amount, Money.new!(:PLN, "-3450"))
      assert followed.id == cit.id
      assert Money.equal?(followed.amount, Money.new!(:PLN, "-4050"))

      # The job cannot remove what a bank transaction fulfils.
      assert {:error, %Forbidden{}} =
               Finances.destroy_expected_transaction(vat, scope: forecaster(org_id))
    end

    test "follows a saved tax year at once, without the daily run", %{scope: scope} do
      # The job that saving queues runs as the daily one does, on the real today: the periods are
      # the ones around it, so the keys are built from it instead of a fixed date.
      today = Firmowid.LocalDate.today()
      month = "vat:#{Calendar.strftime(today, "%Y-%m")}"
      quarter = "vat:#{today.year}-Q#{div(today.month - 1, 3) + 1}"

      set_legal_form(scope, :limited_company)
      seed_sales(scope, %{sale_date: Date.beginning_of_month(today)}, Decimal.new("10000"))

      tax_year =
        Taxes.create_tax_year!(
          %{
            year: today.year,
            vat_period: :monthly,
            cit_rate: :reduced,
            cit_advances: :quarterly,
            partners: []
          },
          scope: scope
        )

      assert %{^month => _} = saved = saved(scope)
      refute is_map_key(saved, quarter)

      Taxes.update_tax_year!(tax_year, %{vat_period: :quarterly, partners: []}, scope: scope)

      assert %{^quarter => _} = saved = saved(scope)
      refute is_map_key(saved, month)
    end
  end

  describe "list_tax_payments/2" do
    alias Firmowid.Finances.BankAccount
    alias Firmowid.Finances.ExpectedTransaction

    defp seed_expected(org_id, key, date, amount) do
      Ash.Seed.seed!(ExpectedTransaction, %{
        organization_id: org_id,
        forecast_key: key,
        date: date,
        amount: Money.new!(:PLN, amount),
        description: key
      })
    end

    defp seed_connected_account(org_id, synced_at) do
      account =
        Ash.Seed.seed!(BankAccount, %{
          organization_id: org_id,
          gocardless_id: Ash.UUID.generate(),
          name: "Rachunek firmowy",
          iban: "PL61109010140000071219812874",
          currency: "PLN"
        })

      Ash.Seed.seed!(Firmowid.Events.Event, %{
        organization_id: org_id,
        record_id: account.id,
        resource: BankAccount,
        action: :sync_from_gocardless,
        action_type: :update,
        occurred_at: synced_at,
        data: %{},
        metadata: %{}
      })

      account
    end

    defp tax_payments(scope, today) do
      result = Taxes.list_tax_payments!(%{}, scope: scope, private_arguments: %{today: today})
      {result, Map.new(result.payments, &{&1.period, &1})}
    end

    test "tells a payment by its transfer, and says it is unpaid only as far as the bank was fetched",
         %{
           org_id: org_id,
           scope: scope
         } do
      vat = seed_expected(org_id, "vat:2026-10", ~D[2026-11-25], "-3240")
      seed_expected(org_id, "cit:2026-Q3", ~D[2026-11-20], "-950")
      seed_expected(org_id, "vat:2026-11", ~D[2026-12-28], "-100")
      seed_expected(admin_fixture().member.organization_id, "zus:2026-10", ~D[2026-11-20], "-1")

      account = seed_connected_account(org_id, ~U[2026-11-18 12:00:00Z])

      for {title, amount} <- [
            {"/OKR/26K03/SFP/CIT-8/", "-936.50"},
            {"/OKR/26M10/SFP/PIT4/", "-400"}
          ] do
        Ash.Seed.seed!(Transaction, %{
          organization_id: org_id,
          bank_account_id: account.id,
          creditor_account: @tax_account,
          remittance_information_unstructured: title,
          amount: Money.new!(:PLN, amount),
          booking_date: ~D[2026-11-17],
          value_date: ~D[2026-11-17]
        })
      end

      {result, payments} = tax_payments(scope, ~D[2026-11-19])

      assert %{month: ~D[2026-11-01], bank_fetched_on: ~D[2026-11-18], accounts_behind: []} =
               result

      assert Map.keys(payments) == ["2026-10", "2026-Q3"]

      assert %{transfer: :seen, paid_on: ~D[2026-11-17]} = cit = payments["2026-Q3"]
      assert Decimal.eq?(cit.expected_amount, 950)
      assert Decimal.eq?(cit.paid_amount, "936.50")
      assert %{transfer: :not_seen, paid_amount: nil} = payments["2026-10"]

      # A withholding tax is no payment of the forecast's, but may be the one a person looks for.
      assert [%{to: :tax_office, pays: nil, title: "/OKR/26M10/SFP/PIT4/"}] =
               result.other_transfers

      # The accountant's amount is exact, and zero means that there is nothing to pay.
      accountant = %Firmowid.Scope{
        actor: user_in_org_fixture(org_id, %{role: :accountant}),
        tenant: org_id
      }

      edit =
        &Finances.update_manual_expected_transaction!(&1, %{amount: Money.new!(:PLN, &2)}, scope: accountant)

      vat = edit.(vat, "-3310.55")
      {_result, payments} = tax_payments(scope, ~D[2026-11-19])
      assert %{amount_from: :entered_by_hand} = payments["2026-10"]
      assert Decimal.eq?(payments["2026-10"].expected_amount, "3310.55")
      assert Decimal.eq?(payments["2026-10"].automatic_amount, 3240)

      vat = edit.(vat, "0")
      assert {_result, payments} = tax_payments(scope, ~D[2026-11-19])
      assert Map.keys(payments) == ["2026-Q3"]
      vat = Finances.restore_automatic_expected_transaction!(vat, scope: accountant)

      # Put off by months, a payment still sees the transfer made around its first date.
      cit =
        %{forecast: true}
        |> Finances.list_expected_transactions!(scope: scope)
        |> Enum.find(&(&1.id != vat.id and &1.date == ~D[2026-11-20]))

      moved =
        Finances.update_manual_expected_transaction!(cit, %{date: ~D[2027-02-20]}, scope: accountant)

      later =
        Taxes.list_tax_payments!(%{month: ~D[2027-02-01]},
          scope: scope,
          private_arguments: %{today: ~D[2027-02-10]}
        )

      assert [%{transfer: :seen, paid_on: ~D[2026-11-17]}] = later.payments
      Finances.restore_automatic_expected_transaction!(moved, scope: accountant)

      # A week later without a newer sync, a missing transfer tells nothing.
      {result, payments} = tax_payments(scope, ~D[2026-11-26])
      assert result.accounts_behind == ["Rachunek firmowy"]
      assert %{transfer: :unknown} = payments["2026-10"]
      assert %{transfer: :seen} = payments["2026-Q3"]

      # Neither does one missing from an account that stopped, however recent its last sync is.
      Ash.Seed.update!(account, %{suspended_by_plan_at: ~U[2026-11-18 13:00:00.000000Z]})
      {result, payments} = tax_payments(scope, ~D[2026-11-19])
      assert result.accounts_behind == ["Rachunek firmowy"]
      assert %{transfer: :unknown} = payments["2026-10"]
    end

    test "keeps a paid ZUS that the forecast dropped once its transfer arrived", %{
      org_id: org_id,
      scope: scope
    } do
      set_legal_form(scope, :limited_company)
      account = seed_connected_account(org_id, ~U[2026-11-11 08:00:00Z])

      pay = fn date ->
        Ash.Seed.seed!(Transaction, %{
          organization_id: org_id,
          bank_account_id: account.id,
          creditor_account: @zus_account,
          amount: Money.new!(:PLN, "-3000"),
          booking_date: date,
          value_date: date
        })
      end

      save = fn today ->
        Taxes.save_tax_forecasts!(%{},
          scope: forecaster(org_id),
          private_arguments: %{today: today}
        )
      end

      Enum.each([~D[2026-08-10], ~D[2026-09-10], ~D[2026-10-10]], pay)
      save.(~D[2026-11-01])
      pay.(~D[2026-11-10])
      save.(~D[2026-11-11])

      {result, payments} = tax_payments(scope, ~D[2026-11-11])

      assert %{kind: :zus, transfer: :seen, paid_on: ~D[2026-11-10], expected_amount: nil} =
               payments["2026-10"]

      assert result.other_transfers == []
    end

    test "tells a tax paid before its month, and takes any period in a title", %{
      org_id: org_id,
      scope: scope
    } do
      account = seed_connected_account(org_id, ~U[2027-01-05 08:00:00Z])

      for {title, date} <- [
            {"/OKR/26M12/SFP/PPE/", ~D[2026-12-30]},
            {"/OKR/26M11/SFP/PPE/", ~D[2026-12-18]},
            {"/OKR/26M13/SFP/VAT-7/", ~D[2027-01-04]},
            {"/OKR/26K03/SFP/VAT-7K/", ~D[2027-01-03]}
          ] do
        Ash.Seed.seed!(Transaction, %{
          organization_id: org_id,
          bank_account_id: account.id,
          creditor_account: @tax_account,
          remittance_information_unstructured: title,
          amount: Money.new!(:PLN, "-100"),
          booking_date: date,
          value_date: date
        })
      end

      {result, payments} = tax_payments(scope, ~D[2027-01-05])

      assert Map.keys(payments) == ["2026-12"]
      assert %{kind: :pit, transfer: :seen, paid_on: ~D[2026-12-30]} = payments["2026-12"]
      # One that is not due in the month is still told.
      assert [%{booking_date: ~D[2027-01-03]}, %{booking_date: ~D[2027-01-04]}] =
               result.other_transfers
    end

    test "is for admins only, also through a company key", %{org_id: org_id} do
      key = Ash.Seed.seed!(Core.ServiceAccount, %{organization_id: org_id, role: :admin})

      assert {:ok, _result} =
               Taxes.list_tax_payments(%{}, scope: %Firmowid.Scope{actor: key, tenant: org_id})

      accountant = user_in_org_fixture(org_id, %{role: :accountant})

      assert {:error, %Forbidden{}} =
               Taxes.list_tax_payments(%{},
                 scope: %Firmowid.Scope{actor: accountant, tenant: org_id}
               )
    end
  end

  describe "pending_suggestions/3" do
    test "asks again only when transfers synced after the save contradict it" do
      organization = %Core.Organization{legal_form: :sole_proprietorship, is_vat_payer: true}
      saved_at = ~U[2026-05-01 12:00:00Z]

      tax_year = %TaxYear{
        vat_period: :monthly,
        updated_at: saved_at,
        partners: [%Partner{income_tax: :flat_tax, pit_advances: :monthly}]
      }

      suggestion = fn setting, value, synced_at ->
        %{setting: setting, value: value, year: 2026, transfers: 3, latest_transfer_at: synced_at}
      end

      before_save = DateTime.shift(saved_at, day: -1)
      after_save = DateTime.shift(saved_at, day: 1)

      # The admin saved a different form than older transfers suggest.
      assert Taxes.pending_suggestions(
               [suggestion.(:income_tax, :lump_sum, before_save)],
               tax_year,
               organization
             ) ==
               []

      assert [%{setting: :income_tax}] =
               Taxes.pending_suggestions(
                 [suggestion.(:income_tax, :lump_sum, after_save)],
                 tax_year,
                 organization
               )

      # What agrees with the saved year, or does not apply to the legal form, waits for nothing.
      assert Taxes.pending_suggestions(
               [
                 suggestion.(:vat_period, :monthly, after_save),
                 suggestion.(:cit_advances, :quarterly, after_save)
               ],
               tax_year,
               organization
             ) == []

      # A year not saved yet takes every suggestion that applies.
      assert [%{setting: :vat_period}] =
               Taxes.pending_suggestions(
                 [suggestion.(:vat_period, :quarterly, before_save)],
                 nil,
                 organization
               )
    end
  end
end
