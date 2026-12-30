defmodule Firmowid.Invoicing.SalesInvoiceTest do
  @moduledoc false
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.Ksef.KsefTestHelpers, only: [compile_ksef_schema!: 0, validate_xml: 2]

  alias Ash.Error.Changes.InvalidAttribute
  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.Numbering
  alias Firmowid.Invoicing.SalesInvoiceEmailDelivery
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.Services.SalesInvoiceSharing
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Services.InvoiceRenderer
  alias Firmowid.Ksef.Workers.SubmissionWorker
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query

  describe "invoice number uniqueness" do
    test "allows multiple unnumbered drafts in the same organization" do
      user = admin_fixture()

      attrs =
        Map.merge(base_invoice_attrs(), %{
          invoice_number: nil,
          sales_invoice_items: [base_item_attrs(%{})]
        })

      first = create_sales_invoice!(user, attrs)
      second = create_sales_invoice!(user, attrs)

      assert first.id != second.id
      assert is_nil(first.invoice_number)
      assert is_nil(second.invoice_number)
      assert is_nil(first.locked_at)
      assert is_nil(second.locked_at)
    end

    test "rejects issuing a draft with a number already used in the organization" do
      user = invoicing_admin_fixture()
      InvoicingFixtures.connect_ksef!(user.member.organization_id)
      attrs = Map.put(base_invoice_attrs(), :sales_invoice_items, [base_item_attrs(%{})])
      issued = create_sales_invoice!(user, attrs)
      draft = create_sales_invoice!(user, %{attrs | invoice_number: nil})

      assert {:error, %Invalid{errors: errors}} =
               Oban.Testing.with_testing_mode(:manual, fn ->
                 Invoicing.finalize_sales_invoice_draft(
                   draft,
                   %{invoice_number: issued.invoice_number},
                   scope: scope_for(user)
                 )
               end)

      assert Enum.any?(
               errors,
               &match?(%InvalidAttribute{field: :invoice_number}, &1)
             )
    end
  end

  describe "invoice numbering" do
    test "derives organization initials without legal-form words" do
      assert Numbering.organization_initials("Bytecraft Collective spółka z ograniczoną odpowiedzialnością") == "BC"

      assert Numbering.organization_initials("Łąka Ślusarska S.A.") == "LS"
      assert Numbering.organization_initials("sp. z o.o.") == nil
    end

    test "suggests the next number of every sequence, counting only its own format" do
      user = admin_fixture()
      scope = scope_for(user)

      for number <- ["01/01/2026", "1/2026", "2/2026", "TO/1/2026", "TO/1/2025"] do
        create_sales_invoice!(user, %{base_invoice_attrs() | invoice_number: number})
      end

      # The latest invoice's format comes first.
      assert ["TO/2/2026" | others] =
               Invoicing.get_next_numbers_for_series(~D[2026-01-10], scope: scope)

      assert Enum.sort(others) == ["01/01/2026/A", "02/01/2026", "3/2026"]

      omitted = create_sales_invoice!(user, %{base_invoice_attrs() | invoice_number: "3/2026"})

      assert {:ok, "3/2026"} =
               SalesInvoice.get_next_number(~D[2026-12-31], nil, omitted.id, %{format: :yearly}, scope: scope)
    end

    test "validates yearly numbers for duplicates and gaps" do
      user = admin_fixture()
      scope = scope_for(user)
      create_sales_invoice!(user, %{base_invoice_attrs() | invoice_number: "TO/1/2026"})

      assert SalesInvoice.validate_number!("TO/2/2026", ~D[2026-03-01], nil, scope: scope) == []
      assert SalesInvoice.validate_number!("1/2026", ~D[2026-03-01], nil, scope: scope) == []

      assert [{:gap, "TO/2/2026"}] =
               SalesInvoice.validate_number!("TO/5/2026", ~D[2026-03-01], nil, scope: scope)

      assert [{:duplicate, suggestions}] =
               SalesInvoice.validate_number!("TO/1/2026", ~D[2026-03-01], nil, scope: scope)

      assert suggestions == ["TO/2/2026", "01/03/2026", "01/03/2026/A", "1/2026"]
    end

    test "continues the format of the latest invoice, whatever program it came from" do
      for {latest, next} <- [
            {"10/11/2026", "01/12/2026"},
            {"FV 7/11/2026", "FV 1/12/2026"},
            {"FV/2026/11/004", "FV/2026/12/001"},
            {"KZ/01/11/2026", "KZ/01/12/2026"},
            {"FV-12-2026", "FV-13-2026"},
            {"2026/0007", "2026/0008"},
            {"not a number", "01/12/2026"}
          ] do
        scope = scope_for(admin_fixture())
        issued!(scope, latest, ~D[2026-11-30])
        assert {latest, next_number(scope, :company)} == {latest, next}
      end
    end

    test "continues private persons and companies apart, unless the company numbers them together" do
      scope = scope_for(admin_fixture())
      assert next_number(scope, :individual) == "01/12/2026"

      issued!(scope, "FV/11/12/2026", ~D[2026-12-10])
      assert next_number(scope, :individual) == "FV/12/12/2026"

      issued!(scope, "04/12/2026/FIZ", ~D[2026-12-11], buyer_type: :individual)

      # Neither a correction nor an integration's own series decides how the next invoice is numbered.
      issued!(scope, "01/12/2026/FK", ~D[2026-12-12], ksef_invoice_kind: :kor)
      issued!(scope, "SHOP/9/2026", ~D[2026-12-12], external_id: "order-9")

      assert next_number(scope, :individual) == "05/12/2026/FIZ"
      assert next_number(scope, :company) == "FV/12/12/2026"

      numbering!(scope, %{separate_individual_numbering: false})
      assert next_number(scope, :company) == "05/12/2026/FIZ"
      assert next_number(scope, :individual) == "05/12/2026/FIZ"
    end

    test "a chosen format wins over the latest invoice, and Stripe's stays its own" do
      scope = scope_for(admin_fixture())
      issued!(scope, "3/2026", ~D[2026-12-10])
      issued!(scope, "ST/7/2026", ~D[2026-12-12], buyer_type: :individual)

      numbering!(scope, %{
        invoice_number_example: "FV/1/1/2026",
        individual_invoice_number_example: "1/1/2026/FIZ",
        stripe_invoice_number_example: "ST/1/2026"
      })

      assert next_number(scope, :company) == "FV/1/12/2026"
      assert next_number(scope, :individual) == "1/12/2026/FIZ"

      # What is offered instead starts with this buyer's number and never continues Stripe's.
      assert [{:duplicate, ["1/12/2026/FIZ" | others]}] =
               SalesInvoice.validate_number!(
                 "3/2026",
                 ~D[2026-12-23],
                 nil,
                 %{buyer_type: :individual},
                 scope: scope
               )

      assert "4/2026" in others
      refute "ST/8/2026" in others

      numbering!(scope, %{individual_invoice_number_example: nil})
      assert next_number(scope, :individual) == "FV/1/12/2026"

      # The payment's invoice is numbered by the system, not by a person.
      processor =
        Scope.new!(
          %SystemActor{org_id: scope.tenant, role: :sales_invoice_processor},
          scope.tenant
        )

      assert Invoicing.next_sales_invoice_number(~D[2026-12-23], [scope: processor],
               buyer_type: :company,
               stripe?: true
             ) == "ST/8/2026"
    end

    test "simulates the next months, where a monthly format starts anew and a yearly one in January" do
      scope = scope_for(admin_fixture())
      issued!(scope, "FV/4/11/2026", ~D[2026-11-10])
      issued!(scope, "7/2026/FIZ", ~D[2026-11-11], buyer_type: :individual)
      settings = Core.get_organization!(scope.tenant, scope: scope)

      upcoming = fn buyer_type ->
        ~D[2026-11-30]
        |> Invoicing.upcoming_sales_invoice_numbers(settings, [scope: scope], buyer_type: buyer_type)
        |> Enum.map(fn {date, numbers} -> {date.month, numbers} end)
      end

      assert upcoming.(:company) == [
               {11, ["FV/5/11/2026", "FV/6/11/2026"]},
               {12, ["FV/1/12/2026", "FV/2/12/2026"]},
               {1, ["FV/1/01/2027", "FV/2/01/2027"]}
             ]

      assert upcoming.(:individual) == [
               {11, ["8/2026/FIZ", "9/2026/FIZ"]},
               {12, ["10/2026/FIZ", "11/2026/FIZ"]},
               {1, ["1/2027/FIZ", "2/2027/FIZ"]}
             ]
    end

    test "only an admin chooses the format, and only one with a number and a year" do
      admin = admin_fixture()
      scope = scope_for(admin)
      organization = Core.get_organization!(scope.tenant, scope: scope)

      assert {:error, %Invalid{errors: [%InvalidAttribute{field: :invoice_number_example}]}} =
               Core.set_organization_invoice_numbering(
                 organization,
                 %{invoice_number_example: "FV"},
                 scope: scope
               )

      accountant = user_in_org_fixture(scope.tenant, %{role: :accountant})

      assert {:error, %Forbidden{}} =
               Core.set_organization_invoice_numbering(
                 organization,
                 %{invoice_number_example: "FV/1/2026"},
                 scope: scope_for(accountant)
               )
    end

    defp next_number(scope, buyer_type),
      do: SalesInvoice.get_next_number!(~D[2026-12-23], nil, nil, %{buyer_type: buyer_type}, scope: scope)

    defp numbering!(scope, choices) do
      scope.tenant
      |> Core.get_organization!(scope: scope)
      |> Core.set_organization_invoice_numbering!(choices, scope: scope)
    end

    defp issued!(scope, number, issue_date, overrides \\ []) do
      base_invoice_attrs()
      |> Map.merge(%{invoice_number: number, issue_date: issue_date})
      |> Map.merge(Map.new(overrides))
      |> InvoicingFixtures.seed_sales_invoice!(scope: scope)
    end
  end

  describe "Money amounts" do
    test "read action filters invoice amounts through Money" do
      user = admin_fixture()
      scope = scope_for(user)

      eur_invoice =
        create_sales_invoice!(
          user,
          Map.put(base_invoice_attrs(), :sales_invoice_items, [base_item_attrs(%{})])
        )

      _pln_invoice =
        create_sales_invoice!(
          user,
          Map.merge(base_invoice_attrs(), %{
            invoice_number: "FV/#{System.unique_integer([:positive])}",
            currency: "PLN",
            sales_invoice_items: [base_item_attrs(%{unit_price: Decimal.new("200.00")})]
          })
        )

      invoices =
        Invoicing.list_sales_invoices!(
          %{
            currency: "EUR",
            amount_from: Decimal.new("100.00"),
            amount_to: Decimal.new("150.00")
          },
          scope: scope
        )

      assert Enum.map(invoices, & &1.id) == [eur_invoice.id]
    end

    test "derives the invoice amount from its Decimal item total and currency" do
      user = admin_fixture()

      invoice =
        create_sales_invoice!(
          user,
          Map.put(base_invoice_attrs(), :sales_invoice_items, [base_item_attrs(%{})])
        )

      invoice = Ash.load!(invoice, [:gross_value, :amount], scope: scope_for(user))

      assert Decimal.equal?(invoice.gross_value, Decimal.new("123.00"))
      assert Decimal.equal?(Money.to_decimal(invoice.amount), Decimal.new("123.00"))
      assert Money.to_currency_code(invoice.amount) == :EUR
    end

    test "an invoice with several VAT rates totals what its rate groups add up to" do
      user = admin_fixture()
      scope = scope_for(user)

      # 10.80 at 23% and at 8% carry 2.484 and 0.864 of VAT: 2.48 and 0.86 as rate groups, which
      # add up to 24.94, while the lines' unrounded gross would round to 24.95.
      items =
        for {rate, index} <- [{"23", 0}, {"8", 1}] do
          base_item_attrs(%{index: index, unit_price: Decimal.new("10.80"), vat_rate: rate})
        end

      invoice =
        user
        |> create_sales_invoice!(Map.merge(base_invoice_attrs(), %{currency: "PLN", sales_invoice_items: items}))
        |> Ash.load!(
          [
            :net_value,
            :vat_value,
            :gross_value,
            :amount,
            :amount_due,
            sales_invoice_items: [:net_value, :vat_value, :gross_value]
          ],
          scope: scope
        )

      assert Decimal.equal?(invoice.net_value, Decimal.new("21.60"))
      assert Decimal.equal?(invoice.vat_value, Decimal.new("3.34"))
      assert Decimal.equal?(invoice.gross_value, Decimal.new("24.94"))
      assert Decimal.equal?(Money.to_decimal(invoice.amount), Decimal.new("24.94"))
      assert Decimal.equal?(Money.to_decimal(invoice.amount_due), Decimal.new("24.94"))

      # A document that is not saved (the preview, a pro forma) totals the same.
      unsaved = SalesInvoiceItem.totals(invoice.sales_invoice_items)
      assert Decimal.equal?(unsaved.vat_value, invoice.vat_value)
      assert Decimal.equal?(unsaved.gross_value, invoice.gross_value)

      xml = IO.iodata_to_binary(InvoiceRenderer.render_fa3(invoice))
      assert xml =~ "<P_14_1>2.48</P_14_1>"
      assert xml =~ "<P_14_2>0.86</P_14_2>"
      assert xml =~ "<P_15>24.94</P_15>"
    end

    test "the preview of a saved draft's unsaved changes asks for the new total, not the saved one" do
      user = invoicing_admin_fixture()
      scope = scope_for(user)
      deduction = %{index: 0, kind: "deduction", amount: "23.00", reason: "Prepaid"}

      draft =
        create_draft!(
          user,
          Map.merge(draft_attrs(), %{
            sales_invoice_items: [base_item_attrs(%{})],
            settlement_entries: [deduction]
          })
        )

      preview = fn changes ->
        Invoicing.preview_sales_invoice!(%{invoice_id: draft.id, invoice: changes}, scope: scope)
      end

      unchanged = preview.(%{})
      assert Money.equal?(unchanged.amount, Money.new!(:EUR, "123.00"))
      assert Money.equal?(unchanged.amount_due, Money.new!(:EUR, "100.00"))

      changed =
        preview.(%{sales_invoice_items: [base_item_attrs(%{unit_price: Decimal.new("200.00")})]})

      assert Decimal.equal?(changed.gross_value, Decimal.new("246.00"))
      assert Money.equal?(changed.amount, Money.new!(:EUR, "246.00"))
      assert Money.equal?(changed.amount_due, Money.new!(:EUR, "223.00"))
    end

    test "an invoice priced in gross totals the gross its lines state" do
      user = admin_fixture()

      # 1.17 at 4% is 1.125 of net and 0.045 of VAT, which would both round up, and the nets of
      # 1.00 at 23% and 4.00 at 8% add up to 4.5167 while their groups state 0.81 and 3.70.
      items =
        for {{rate, gross}, index} <-
              Enum.with_index([{"4", "1.17"}, {"23", "1.00"}, {"8", "4.00"}]) do
          base_item_attrs(%{
            index: index,
            vat_rate: rate,
            unit_price: Decimal.new(gross),
            stated_gross_value: Decimal.new(gross)
          })
        end

      invoice =
        user
        |> create_sales_invoice!(Map.merge(base_invoice_attrs(), %{currency: "PLN", sales_invoice_items: items}))
        |> Ash.load!([:net_value, :vat_value, :gross_value], scope: scope_for(user))

      assert Decimal.equal?(invoice.gross_value, Decimal.new("6.17"))
      assert Decimal.equal?(invoice.vat_value, Decimal.new("0.54"))
      assert Decimal.equal?(invoice.net_value, Decimal.new("5.63"))
    end

    test "a draft saves none of the amounts its items state" do
      user = invoicing_admin_fixture()

      draft =
        create_draft!(
          user,
          Map.put(draft_attrs(), :sales_invoice_items, [
            base_item_attrs(%{
              stated_net_value: Decimal.new("1.85"),
              stated_vat_value: Decimal.new("0.43"),
              stated_gross_value: Decimal.new("2.28")
            })
          ])
        )

      assert [item] = draft.sales_invoice_items
      assert is_nil(item.stated_net_value)
      assert is_nil(item.stated_vat_value)
      assert is_nil(item.stated_gross_value)
    end

    test "a correction of an imported invoice keeps the amounts its document states" do
      user = admin_fixture()
      scope = scope_for(user)
      InvoicingFixtures.connect_ksef!(user.member.organization_id)

      # 1.5 × 1.23 is 1.845, which Firmowid would compute a net of 1.85, a VAT of 0.4255 and a
      # gross of 2.2755 for, while the document states 1.85, 0.43 and 2.28.
      imported =
        create_sales_invoice!(
          user,
          Map.merge(base_invoice_attrs(), %{
            ksef_number: "5261040828-20260110-ABCDEF123456-AB",
            sales_invoice_items: [
              base_item_attrs(%{
                quantity: Decimal.new("1.5"),
                unit_price: Decimal.new("1.23"),
                stated_net_value: Decimal.new("1.85"),
                stated_vat_value: Decimal.new("0.43"),
                stated_gross_value: Decimal.new("2.28")
              })
            ]
          })
        )

      # The correction changes only the buyer's address, repeating the line as it was.
      correction =
        Oban.Testing.with_testing_mode(:manual, fn ->
          Invoicing.correct_sales_invoice!(
            %{
              original_invoice_id: imported.id,
              invoice_number: "FK/#{System.unique_integer([:positive])}",
              buyer_address: "Neue Straße 2, 10115 Berlin",
              sales_invoice_items: [
                base_item_attrs(%{quantity: Decimal.new("1.5"), unit_price: Decimal.new("1.23")})
              ]
            },
            scope: scope
          )
        end)

      correction =
        Ash.load!(
          correction,
          [:gross_value, sales_invoice_items: [:net_value, :vat_value, :gross_value]],
          scope: scope
        )

      imported = Ash.load!(imported, [:gross_value], scope: scope)

      assert [item] = correction.sales_invoice_items
      assert Decimal.equal?(item.net_value, Decimal.new("1.85"))
      assert Decimal.equal?(item.vat_value, Decimal.new("0.43"))
      assert Decimal.equal?(item.gross_value, Decimal.new("2.28"))

      # Repeating the amounts leaves the correction showing no change of its own.
      assert Decimal.equal?(correction.gross_value, Decimal.new("2.28"))

      assert Decimal.equal?(
               Decimal.sub(correction.gross_value, imported.gross_value),
               Decimal.new(0)
             )

      # A correction that makes the invoice a reverse-charge one issues every line at 0% VAT, and
      # its preview shows the same.
      reverse_charge_imported =
        create_sales_invoice!(
          user,
          Map.merge(base_invoice_attrs(), %{
            ksef_number: "5261040828-20260110-ABCDEF123457-AB",
            sales_invoice_items: [
              base_item_attrs(%{
                quantity: Decimal.new("1.5"),
                unit_price: Decimal.new("1.23"),
                stated_net_value: Decimal.new("1.85"),
                stated_vat_value: Decimal.new("0.43"),
                stated_gross_value: Decimal.new("2.28")
              })
            ]
          })
        )

      reverse_charge_input = %{
        invoice_number: "FK/#{System.unique_integer([:positive])}",
        buyer_address: "Neue Straße 2, 10115 Berlin",
        is_reverse_charge: true,
        sales_invoice_items: [
          base_item_attrs(%{quantity: Decimal.new("1.5"), unit_price: Decimal.new("1.23")})
        ]
      }

      assert {:ok, preview} =
               Invoicing.preview_sales_invoice_correction(
                 %{
                   invoice: reverse_charge_input,
                   original_invoice_id: reverse_charge_imported.id
                 },
                 scope: scope
               )

      assert Decimal.equal?(preview.vat_value, Decimal.new(0))

      reverse_charge =
        :manual
        |> Oban.Testing.with_testing_mode(fn ->
          Invoicing.correct_sales_invoice!(
            Map.put(reverse_charge_input, :original_invoice_id, reverse_charge_imported.id),
            scope: scope
          )
        end)
        |> Ash.load!([:vat_value], scope: scope)

      assert Decimal.equal?(reverse_charge.vat_value, Decimal.new(0))
    end

    test "a correction takes the stated amounts of a distinct corrected line" do
      user = admin_fixture()
      scope = scope_for(user)
      InvoicingFixtures.connect_ksef!(user.member.organization_id)

      source_line = fn index ->
        base_item_attrs(%{
          index: index,
          quantity: Decimal.new("1.5"),
          unit_price: Decimal.new("1.23"),
          stated_net_value: Decimal.new("1.85"),
          stated_vat_value: Decimal.new("0.43"),
          stated_gross_value: Decimal.new("2.28")
        })
      end

      form_line = fn index ->
        base_item_attrs(%{
          index: index,
          quantity: Decimal.new("1.5"),
          unit_price: Decimal.new("1.23")
        })
      end

      repeat = fn imported, items ->
        Oban.Testing.with_testing_mode(:manual, fn ->
          Invoicing.correct_sales_invoice!(
            %{
              original_invoice_id: imported.id,
              invoice_number: "FK/#{System.unique_integer([:positive])}",
              buyer_address: "Neue Straße 2, 10115 Berlin",
              sales_invoice_items: items
            },
            scope: scope
          )
        end)
      end

      # Each corrected line answers for one line of the document, so both keep their amounts.
      repeated =
        create_sales_invoice!(
          user,
          Map.merge(base_invoice_attrs(), %{
            ksef_number: "5261040828-20260110-ABCDEF123456-AB",
            sales_invoice_items: [source_line.(0), source_line.(1)]
          })
        )

      correction =
        repeated
        |> then(fn invoice -> repeat.(invoice, [form_line.(0), form_line.(1)]) end)
        |> Ash.load!([:gross_value, sales_invoice_items: [:stated_gross_value]], scope: scope)

      assert Enum.all?(
               correction.sales_invoice_items,
               &Decimal.equal?(&1.stated_gross_value, Decimal.new("2.28"))
             )

      assert Decimal.equal?(correction.gross_value, Decimal.new("4.56"))

      # A line the document does not have states no amount, even when it repeats one it does.
      single =
        create_sales_invoice!(
          user,
          Map.merge(base_invoice_attrs(), %{
            ksef_number: "5261040828-20260110-ABCDEF123457-AB",
            sales_invoice_items: [source_line.(0)]
          })
        )

      correction =
        single
        |> then(fn invoice -> repeat.(invoice, [form_line.(0), form_line.(1)]) end)
        |> Ash.load!([sales_invoice_items: [:stated_gross_value]], scope: scope)

      assert [%{stated_gross_value: stated}, %{stated_gross_value: nil}] =
               Enum.sort_by(correction.sales_invoice_items, & &1.index)

      assert Decimal.equal?(stated, Decimal.new("2.28"))

      # The form repeats the document's lines in their order, so the line at the second position
      # takes the document's second line before the repeated line without a counterpart does.
      mixed =
        create_sales_invoice!(
          user,
          Map.merge(base_invoice_attrs(), %{
            ksef_number: "5261040828-20260110-ABCDEF123458-AB",
            sales_invoice_items: [base_item_attrs(%{index: 0}), source_line.(1)]
          })
        )

      correction =
        mixed
        |> then(fn invoice -> repeat.(invoice, [form_line.(0), form_line.(1)]) end)
        |> Ash.load!([sales_invoice_items: [:stated_gross_value]], scope: scope)

      assert [%{stated_gross_value: nil}, %{stated_gross_value: stated}] =
               Enum.sort_by(correction.sales_invoice_items, & &1.index)

      assert Decimal.equal?(stated, Decimal.new("2.28"))
    end

    test "takes the effective amount from the latest correction once KSeF numbers it" do
      user = admin_fixture()
      scope = scope_for(user)

      invoice =
        create_sales_invoice!(
          user,
          Map.merge(base_invoice_attrs(), %{
            seller_account_swift: "WBKPPLPP",
            seller_account_own_bank: 2,
            seller_account_bank_name: "Bank Przykładowy",
            seller_account_description: "Rachunek VAT",
            sales_invoice_items: [base_item_attrs(%{})]
          })
        )

      InvoicingFixtures.connect_ksef!(user.member.organization_id)

      correction_attrs = %{
        original_invoice_id: invoice.id,
        invoice_number: "FK/#{System.unique_integer([:positive])}",
        issue_date: ~D[2026-01-11],
        sales_invoice_items: [base_item_attrs(%{unit_price: Decimal.new("50")})]
      }

      assert {:ok, correction} =
               Oban.Testing.with_testing_mode(:manual, fn ->
                 Ash.Seed.update!(
                   invoice,
                   %{ksef_number: "5261040828-20260110-ABCDEF123456-AB"}
                 )

                 SalesInvoice.correct(correction_attrs, scope: scope)
               end)

      # On its way to KSeF, the correction does not change the state KSeF holds yet.
      invoice = Ash.load!(invoice, [:effective_amount], scope: scope)
      assert Decimal.equal?(Money.to_decimal(invoice.effective_amount), Decimal.new("123.00"))

      Ash.Seed.update!(correction, %{ksef_number: "5261040828-20260111-ABCDEF123457-AB"})
      invoice = Ash.load!(invoice, [:effective_amount], scope: scope)

      assert correction.seller_account_swift == "WBKPPLPP"
      assert correction.seller_account_own_bank == 2
      assert correction.seller_account_bank_name == "Bank Przykładowy"
      assert correction.seller_account_description == "Rachunek VAT"
      assert Decimal.equal?(Money.to_decimal(invoice.effective_amount), Decimal.new("61.50"))
      assert Money.to_currency_code(invoice.effective_amount) == :EUR
    end

    test "a correction converts at the corrected invoice's exchange rates, in its currency" do
      user = admin_fixture()
      scope = scope_for(user)
      InvoicingFixtures.connect_ksef!(user.member.organization_id)

      invoice =
        create_sales_invoice!(
          user,
          Map.merge(base_invoice_attrs(), %{
            ksef_number: "5261040828-20260110-ABCDEF123456-AB",
            currency_rate_source: :document,
            sales_invoice_items: [
              base_item_attrs(%{currency_rate: Decimal.new("4.25")}),
              base_item_attrs(%{index: 1, name: "Hosting", currency_rate: Decimal.new("4.30")})
            ]
          })
        )

      correct = fn attrs ->
        Oban.Testing.with_testing_mode(:manual, fn ->
          attrs
          |> Map.merge(%{
            original_invoice_id: invoice.id,
            invoice_number: "FK/#{System.unique_integer([:positive])}"
          })
          |> SalesInvoice.correct(scope: scope, load: [:sales_invoice_items])
        end)
      end

      corrected_items = [
        base_item_attrs(%{index: 0, name: "Hosting", unit_price: Decimal.new("50")}),
        base_item_attrs(%{index: 1})
      ]

      assert {:error, %Invalid{errors: [%{field: :sales_invoice_items}]}} =
               correct.(%{
                 sales_invoice_items: corrected_items ++ [base_item_attrs(%{index: 2, name: "Support"})]
               })

      for currency <- ["USD", "PLN"] do
        assert {:error, %Invalid{errors: [%{field: :currency}]}} =
                 correct.(%{currency: currency, sales_invoice_items: corrected_items})
      end

      # A later sale date does not change the rates (art. 31b of the VAT Act).
      assert {:ok, correction} =
               correct.(%{sale_date: ~D[2026-02-10], sales_invoice_items: corrected_items})

      assert correction.currency_rate_source == :document

      assert correction.sales_invoice_items
             |> Enum.sort_by(& &1.index)
             |> Enum.map(&Decimal.to_string(&1.currency_rate)) ==
               ["4.30", "4.25"]
    end

    test "lists an invoice once in its state after corrections, its documents on request" do
      user = admin_fixture()
      scope = scope_for(user)
      InvoicingFixtures.connect_ksef!(user.member.organization_id)

      invoice =
        user
        |> create_sales_invoice!(Map.put(base_invoice_attrs(), :sales_invoice_items, [base_item_attrs(%{})]))
        |> Ash.Seed.update!(%{ksef_number: "5261040828-20260110-ABCDEF123456-AB"})

      # Sent to KSeF when issued, numbered by KSeF before the next one is issued.
      correct = fn sale_date, price, locked_at, ksef_number ->
        {:ok, correction} =
          Oban.Testing.with_testing_mode(:manual, fn ->
            SalesInvoice.correct(
              %{
                original_invoice_id: invoice.id,
                invoice_number: "FK/#{System.unique_integer([:positive])}",
                sale_date: sale_date,
                sales_invoice_items: [base_item_attrs(%{unit_price: Decimal.new(price)})]
              },
              scope: scope
            )
          end)

        Ash.Seed.update!(correction, %{locked_at: locked_at, ksef_number: ksef_number})
      end

      first =
        correct.(
          ~D[2026-01-20],
          "50",
          ~U[2026-01-20 10:00:00Z],
          "5261040828-20260111-ABCDEF123457-AB"
        )

      latest =
        correct.(
          ~D[2026-02-15],
          "40",
          ~U[2026-02-15 10:00:00Z],
          "5261040828-20260112-ABCDEF123458-AB"
        )

      listed = fn arguments ->
        arguments |> SalesInvoice.list!(scope: scope) |> Enum.map(& &1.id) |> Enum.sort()
      end

      # Once, in the latest correction's state: 49.20 sold in February, not the first's 61.50 of January.
      assert listed.(%{}) == [invoice.id]

      assert listed.(%{amount_from: Decimal.new("49"), amount_to: Decimal.new("50")}) == [
               invoice.id
             ]

      assert listed.(%{amount_from: Decimal.new("61"), amount_to: Decimal.new("62")}) == []

      assert listed.(%{
               date_field: :sale_date,
               date_from: ~D[2026-02-01],
               date_to: ~D[2026-02-28]
             }) == [invoice.id]

      assert listed.(%{
               date_field: :sale_date,
               date_from: ~D[2026-01-01],
               date_to: ~D[2026-01-31]
             }) == []

      assert listed.(%{documents: true}) == Enum.sort([invoice.id, first.id, latest.id])

      assert listed.(%{
               documents: true,
               amount_from: Decimal.new("61"),
               amount_to: Decimal.new("62")
             }) == [first.id]

      assert listed.(%{kind: :kor}) == Enum.sort([first.id, latest.id])
    end

    test "cancels an invoice once, and its chain belongs to the buyer after corrections" do
      user = invoicing_admin_fixture()
      scope = scope_for(user)
      organization_id = user.member.organization_id
      InvoicingFixtures.connect_ksef!(organization_id)

      [first_buyer, later_buyer] =
        for name <- ["Acme Sp. z o.o.", "Beta Sp. z o.o."] do
          Ash.Seed.seed!(
            Counterparty,
            %{organization_id: organization_id, country: "PL", full_name: name},
            tenant: organization_id
          )
        end

      original =
        user
        |> create_sales_invoice!(Map.put(base_invoice_attrs(), :sales_invoice_items, [base_item_attrs(%{})]))
        |> Ash.Seed.update!(%{
          counterparty_id: first_buyer.id,
          ksef_number: "5261040828-20260110-ABCDEF123456-AB"
        })

      {:ok, cancellation} =
        Oban.Testing.with_testing_mode(:manual, fn ->
          SalesInvoice.cancel(original.id, scope: scope)
        end)

      # Imported from KSeF, a correction may name another buyer.
      Ash.Seed.update!(cancellation, %{
        counterparty_id: later_buyer.id,
        locked_at: ~U[2026-01-11 10:00:00Z],
        ksef_number: "5261040828-20260111-ABCDEF123457-AB"
      })

      original =
        Ash.load!(original, [:is_cancelled, :is_cancellable, :effective_counterparty_id], scope: scope)

      assert original.is_cancelled
      refute original.is_cancellable
      assert original.effective_counterparty_id == later_buyer.id
      assert {:error, _} = SalesInvoice.cancel(original.id, scope: scope)

      of_buyer = fn buyer ->
        Enum.map(
          Invoicing.list_sales_invoices!(
            scope: scope,
            query: [filter: [effective_counterparty_id: buyer.id]]
          ),
          & &1.id
        )
      end

      assert of_buyer.(later_buyer) == [original.id]
      assert of_buyer.(first_buyer) == []
    end

    test "keeps an invoice linked to its buyer after a correction issued before the link" do
      user = invoicing_admin_fixture()
      scope = scope_for(user)
      organization_id = user.member.organization_id
      InvoicingFixtures.connect_ksef!(organization_id)

      buyer =
        Ash.Seed.seed!(
          Counterparty,
          %{organization_id: organization_id, country: "PL", full_name: "Acme Sp. z o.o."},
          tenant: organization_id
        )

      original =
        user
        |> create_sales_invoice!(Map.put(base_invoice_attrs(), :sales_invoice_items, [base_item_attrs(%{})]))
        |> Ash.Seed.update!(%{
          counterparty_id: nil,
          ksef_number: "5261040828-20260110-ABCDEF123456-AB"
        })

      {:ok, correction} =
        Oban.Testing.with_testing_mode(:manual, fn ->
          SalesInvoice.correct(
            %{
              original_invoice_id: original.id,
              invoice_number: "FK/#{System.unique_integer([:positive])}",
              sales_invoice_items: [base_item_attrs(%{unit_price: Decimal.new("50")})]
            },
            scope: scope
          )
        end)

      Ash.Seed.update!(correction, %{
        locked_at: ~U[2026-01-11 10:00:00Z],
        ksef_number: "5261040828-20260111-ABCDEF123457-AB"
      })

      Ash.Seed.update!(original, %{counterparty_id: buyer.id})

      uncorrected =
        user
        |> create_sales_invoice!(Map.put(base_invoice_attrs(), :sales_invoice_items, [base_item_attrs(%{})]))
        |> Ash.Seed.update!(%{counterparty_id: buyer.id})

      assert Ash.load!(original, :effective_counterparty_id, scope: scope).effective_counterparty_id ==
               buyer.id

      listed =
        Invoicing.list_sales_invoices!(
          scope: scope,
          query: [filter: [effective_counterparty_id: buyer.id]]
        )

      assert listed |> Enum.map(& &1.id) |> Enum.sort() ==
               Enum.sort([original.id, uncorrected.id])

      # The paid invoice counts once, at its total after the correction.
      expected =
        Ash.Seed.seed!(Firmowid.Finances.ExpectedTransaction, %{
          date: ~D[2026-01-24],
          amount: Money.new!("EUR", "61.50"),
          description: "Payment",
          organization_id: organization_id
        })

      Ash.Seed.seed!(Firmowid.Invoicing.SalesInvoiceExpectedTransaction, %{
        sales_invoice_id: original.id,
        expected_transaction_id: expected.id,
        organization_id: organization_id
      })

      assert %{cooperation_value: %{total: total, currency: "EUR"}} =
               Ash.load!(buyer, :cooperation_value, scope: scope)

      assert Decimal.equal?(total, Decimal.new("61.50"))
    end

    test "waits with the next correction until KSeF numbers the previous one" do
      user = admin_fixture()
      scope = scope_for(user)
      InvoicingFixtures.connect_ksef!(user.member.organization_id)

      invoice =
        user
        |> create_sales_invoice!(Map.put(base_invoice_attrs(), :sales_invoice_items, [base_item_attrs(%{})]))
        |> Ash.Seed.update!(%{ksef_number: "5261040828-20260110-ABCDEF123456-AB"})

      correction_attrs = fn price ->
        %{
          original_invoice_id: invoice.id,
          invoice_number: "FK/#{System.unique_integer([:positive])}",
          sales_invoice_items: [base_item_attrs(%{unit_price: Decimal.new(price)})]
        }
      end

      Oban.Testing.with_testing_mode(:manual, fn ->
        assert {:ok, correction} = SalesInvoice.correct(correction_attrs.("50"), scope: scope)

        assert {:error, %Invalid{errors: errors}} =
                 SalesInvoice.correct(correction_attrs.("40"), scope: scope)

        assert Enum.any?(errors, &match?(%InvalidAttribute{field: :original_invoice_id}, &1))

        Ash.Seed.update!(correction, %{ksef_number: "5261040828-20260111-ABCDEF123457-AB"})
        assert {:ok, _next} = SalesInvoice.correct(correction_attrs.("40"), scope: scope)
      end)
    end

    test "drops the SWIFT code, bank name, own-bank marker and description when a correction pays to another account" do
      user = admin_fixture()
      InvoicingFixtures.connect_ksef!(user.member.organization_id)

      invoice =
        create_sales_invoice!(
          user,
          Map.merge(base_invoice_attrs(), %{
            seller_account_swift: "WBKPPLPP",
            seller_account_own_bank: 2,
            seller_account_bank_name: "Bank Przykładowy",
            seller_account_description: "Rachunek VAT",
            sales_invoice_items: [base_item_attrs(%{})]
          })
        )

      Ash.Seed.update!(invoice, %{ksef_number: "5261040828-20260110-ABCDEF123456-AB"})

      assert {:ok, correction} =
               Oban.Testing.with_testing_mode(:manual, fn ->
                 SalesInvoice.correct(
                   %{
                     original_invoice_id: invoice.id,
                     invoice_number: "FK/#{System.unique_integer([:positive])}",
                     issue_date: ~D[2026-01-11],
                     seller_account_number: "PL27114020040000300201355387",
                     sales_invoice_items: [base_item_attrs(%{})]
                   },
                   scope: scope_for(user)
                 )
               end)

      assert correction.seller_account_number == "PL27114020040000300201355387"
      assert correction.seller_account_swift == nil
      assert correction.seller_account_own_bank == nil
      assert correction.seller_account_bank_name == nil
      assert correction.seller_account_description == nil
    end

    test "keeps a zero-value invoice as Money" do
      user = admin_fixture()

      invoice =
        create_sales_invoice!(
          user,
          Map.put(base_invoice_attrs(), :sales_invoice_items, [
            base_item_attrs(%{quantity: Decimal.new(0)})
          ])
        )

      invoice = Ash.load!(invoice, [:amount], scope: scope_for(user))

      assert Decimal.equal?(Money.to_decimal(invoice.amount), Decimal.new(0))
      assert Money.to_currency_code(invoice.amount) == :EUR
    end

    test "filters and sorts derived Money amounts in PostgreSQL" do
      user = admin_fixture()
      scope = scope_for(user)

      lower_amount_invoice =
        create_sales_invoice!(
          user,
          Map.put(base_invoice_attrs(), :sales_invoice_items, [base_item_attrs(%{})])
        )

      higher_amount_invoice =
        create_sales_invoice!(
          user,
          Map.put(
            base_invoice_attrs(),
            :sales_invoice_items,
            [base_item_attrs(%{unit_price: Decimal.new("200")})]
          )
        )

      invoices =
        SalesInvoice
        |> Ash.Query.filter(amount > ^Money.new!("EUR", Decimal.new("100")))
        |> Ash.Query.sort(amount: :desc)
        |> Ash.Query.load(:amount)
        |> then(&SalesInvoice.list!(query: &1, scope: scope))

      assert Enum.map(invoices, & &1.id) == [higher_amount_invoice.id, lower_amount_invoice.id]

      assert Enum.all?(Enum.zip(invoices, ["246.00", "123.00"]), fn {invoice, expected_amount} ->
               Decimal.equal?(Money.to_decimal(invoice.amount), Decimal.new(expected_amount))
             end)
    end
  end

  describe "list filters" do
    test "query searches the buyer and item names of the organization's invoices only" do
      user = admin_fixture()

      attrs =
        Map.merge(base_invoice_attrs(), %{
          buyer_full_name: "Acme Corp",
          sales_invoice_items: [
            base_item_attrs(%{name: "Consulting Services for Project X"}),
            base_item_attrs(%{index: 1, name: "Software License Fee"})
          ]
        })

      invoice = create_sales_invoice!(user, attrs)
      create_sales_invoice!(user, base_invoice_attrs())
      create_sales_invoice!(admin_fixture(), attrs)

      for query <- ["Acme", "Project X", "Software License"] do
        invoices = Invoicing.list_sales_invoices!(%{query: query}, scope: scope_for(user))
        assert Enum.map(invoices, & &1.id) == [invoice.id]
      end

      assert Invoicing.list_sales_invoices!(%{query: "Hardware"}, scope: scope_for(user)) == []
    end

    test "buyer_type returns only invoices for that type of buyer" do
      user = admin_fixture()
      company = create_sales_invoice!(user, base_invoice_attrs())

      individual =
        create_sales_invoice!(
          user,
          Map.merge(base_invoice_attrs(), %{
            buyer_type: :individual,
            buyer_full_name: nil,
            buyer_given_name: "Jan",
            buyer_surname: "Kowalski"
          })
        )

      for {buyer_type, invoice} <- [company: company, individual: individual] do
        invoices =
          Invoicing.list_sales_invoices!(%{buyer_type: buyer_type}, scope: scope_for(user))

        assert Enum.map(invoices, & &1.id) == [invoice.id]
      end
    end
  end

  # Both requests read the invoice before either made a link, as two at the same moment do.
  test "simultaneous first requests for the client link get the same link, also through a correction" do
    user = admin_fixture()
    scope = scope_for(user)
    invoice = locked_sales_invoice_fixture(user.member.organization_id)

    correction =
      Ash.Seed.seed!(SalesInvoice, %{
        invoice_number: "KOR/01/2026",
        ksef_invoice_kind: :kor,
        corrected_invoice_id: invoice.id,
        currency: "PLN",
        seller_display_name: "Test Seller",
        organization_id: user.member.organization_id
      })

    correction = %{correction | corrected_invoice: invoice}

    assert {:ok, link} = SalesInvoiceSharing.get_share_url_for_sales_invoice(invoice, scope)
    assert {:ok, ^link} = SalesInvoiceSharing.get_share_url_for_sales_invoice(invoice, scope)
    assert {:ok, ^link} = SalesInvoiceSharing.get_share_url_for_sales_invoice(correction, scope)

    assert String.ends_with?(
             link,
             "/" <> Invoicing.get_sales_invoice!(invoice.id, scope: scope).share_token
           )

    # A revoked link stays dead: the next request makes a new one.
    assert {:ok, _invoice} =
             SalesInvoiceSharing.revoke_share_url_for_sales_invoice(invoice, scope)

    assert {:ok, new_link} = SalesInvoiceSharing.get_share_url_for_sales_invoice(invoice, scope)
    assert new_link != link
  end

  describe "by_share_token/2" do
    test "reads a shared invoice with the anonymous actor" do
      user = admin_fixture()
      token = "shared-#{System.unique_integer([:positive])}"

      invoice = locked_sales_invoice_fixture(user.member.organization_id, token)

      anonymous_scope = %Scope{
        actor: %SystemActor{org_id: nil, role: :anonymous},
        tenant: nil
      }

      assert {:ok, %{invoice: %SalesInvoice{id: invoice_id}, show_vat: true, logo_url: nil}} =
               SalesInvoice.by_share_token(token, scope: anonymous_scope)

      assert invoice_id == invoice.id
    end

    test "the anonymous actor reads a shared invoice's amounts after its correction" do
      user = admin_fixture()
      organization_id = user.member.organization_id
      token = "shared-#{System.unique_integer([:positive])}"

      seed = fn number, price, attrs ->
        InvoicingFixtures.seed_sales_invoice!(
          Map.merge(attrs, %{
            invoice_type: :poland,
            invoice_number: number,
            ksef_number: "KSEF-#{number}",
            currency: "PLN",
            locked_at: ~U[2026-01-10 10:00:00Z],
            sales_invoice_items: [
              %{
                name: "Usługa",
                quantity: Decimal.new(1),
                unit: "szt.",
                unit_price: Decimal.new(price),
                vat_rate: "23"
              }
            ]
          }),
          scope: scope_for(user)
        )
      end

      invoice = seed.("FV/1/2026", 100, %{ksef_invoice_kind: :vat, share_token: token})
      seed.("KOR/1/2026", 50, %{ksef_invoice_kind: :kor, corrected_invoice_id: invoice.id})

      chain =
        SalesInvoice.public_shared_chain!(invoice.id, token,
          load: [:effective_amount, :effective_amount_due],
          scope: %Scope{
            actor: %SystemActor{org_id: organization_id, role: :anonymous},
            tenant: organization_id
          }
        )

      shared = Enum.find(chain, &(&1.id == invoice.id))
      assert Money.equal?(shared.effective_amount, Money.new!(:PLN, "61.50"))
      assert Money.equal?(shared.effective_amount_due, Money.new!(:PLN, "61.50"))
    end
  end

  describe "reverse charge VAT normalization" do
    test "normalizes item vat_rate to the foreign buyer's rate on create when reverse charge is enabled" do
      user = invoicing_admin_fixture()

      attrs =
        Map.merge(draft_attrs(), %{
          is_reverse_charge: true,
          sales_invoice_items: [
            base_item_attrs(%{index: 0, vat_rate: "23"}),
            base_item_attrs(%{index: 1, name: "Second item", vat_rate: "8"})
          ]
        })

      invoice = create_draft!(user, attrs)

      assert Enum.all?(invoice.sales_invoice_items, &(&1.vat_rate == "np II"))
    end

    test "normalizes item vat_rate to the foreign buyer's rate on update when reverse charge is enabled" do
      user = invoicing_admin_fixture()

      create_attrs =
        Map.put(draft_attrs(), :sales_invoice_items, [base_item_attrs(%{vat_rate: "23"})])

      invoice = create_draft!(user, create_attrs)

      [existing_item] = invoice.sales_invoice_items

      update_attrs = %{
        is_reverse_charge: true,
        sales_invoice_items: [
          %{
            id: existing_item.id,
            name: "Updated item",
            vat_rate: "5",
            quantity: 1,
            unit: "szt.",
            unit_price: 100
          }
        ]
      }

      updated_invoice = update_sales_invoice!(user, invoice, update_attrs)

      assert Enum.all?(updated_invoice.sales_invoice_items, &(&1.vat_rate == "np II"))
    end

    test "normalizes preloaded item vat_rate when reverse charge flag is enabled via update" do
      user = invoicing_admin_fixture()

      create_attrs =
        Map.put(draft_attrs(), :sales_invoice_items, [base_item_attrs(%{vat_rate: "23"})])

      invoice = create_draft!(user, create_attrs)

      [existing_item] = invoice.sales_invoice_items

      updated =
        update_sales_invoice!(user, invoice, %{
          is_reverse_charge: true,
          sales_invoice_items: [
            %{
              id: existing_item.id,
              name: existing_item.name,
              quantity: existing_item.quantity,
              unit: existing_item.unit,
              unit_price: existing_item.unit_price,
              vat_rate: existing_item.vat_rate
            }
          ]
        })

      assert Enum.all?(updated.sales_invoice_items, &(&1.vat_rate == "np II"))
    end

    test "normalizes oo back to buyer-context rate when reverse charge is disabled" do
      user = invoicing_admin_fixture()

      invoice =
        create_draft!(
          user,
          Map.put(draft_attrs(), :sales_invoice_items, [base_item_attrs(%{})])
        )

      [existing_item] = invoice.sales_invoice_items

      # A draft saved when reverse charge meant `oo` for every buyer.
      Ash.Seed.update!(invoice, %{is_reverse_charge: true})
      Ash.Seed.update!(existing_item, %{vat_rate: "oo"})

      updated =
        update_sales_invoice!(user, invoice, %{
          is_reverse_charge: false,
          sales_invoice_items: [
            %{
              id: existing_item.id,
              name: existing_item.name,
              quantity: existing_item.quantity,
              unit: existing_item.unit,
              unit_price: existing_item.unit_price,
              vat_rate: "oo"
            }
          ]
        })

      # DE company maps to EU VAT context, so fallback is fixed "np II"
      assert Enum.all?(updated.sales_invoice_items, &(&1.vat_rate == "np II"))
    end

    test "a reverse-charge invoice reaches KSeF with the rate and the total of its buyer" do
      user = invoicing_admin_fixture()
      InvoicingFixtures.connect_ksef!(user.member.organization_id)
      model = compile_ksef_schema!()

      for {buyer, rate, total_field} <- [
            {%{buyer_country: "DE", buyer_id: "123456789"}, "np II", "P_13_9"},
            {%{buyer_country: "CH", buyer_id: "CHE123456789"}, "np I", "P_13_8"},
            {%{
               buyer_country: "PL",
               buyer_id: "1111111111",
               invoice_type: :poland,
               currency: "PLN"
             }, "oo", "P_13_10"}
          ] do
        input =
          Map.merge(issue_input(), %{
            invoice_number: "FV/#{System.unique_integer([:positive])}",
            is_reverse_charge: true
          })

        xml = input |> Map.merge(buyer) |> issue_xml!(user)

        assert states(xml) == %{
                 rates: [rate],
                 totals: [{total_field, "100.00"}],
                 reverse_charge: "1"
               }

        assert xml =~ "<P_15>100.00</P_15>"
        assert :ok = validate_xml(xml, model)
      end
    end

    test "a draft saved with oo for a business abroad is issued with the buyer's rate" do
      user = invoicing_admin_fixture()
      InvoicingFixtures.connect_ksef!(user.member.organization_id)

      draft =
        create_draft!(user, Map.put(draft_attrs(), :sales_invoice_items, [base_item_attrs(%{})]))

      draft = Ash.Seed.update!(draft, %{is_reverse_charge: true})
      for item <- draft.sales_invoice_items, do: Ash.Seed.update!(item, %{vat_rate: "oo"})

      # Issued without giving its lines again, as from a card in ChatGPT.
      {:ok, invoice} =
        Oban.Testing.with_testing_mode(:manual, fn ->
          Invoicing.finalize_sales_invoice_draft(draft, %{invoice_number: "FV/1/2026"}, scope: scope_for(user))
        end)

      assert %{rates: ["np II"], totals: [{"P_13_9", "100.00"}]} =
               invoice |> issued_invoice_xml(scope_for(user)) |> states()
    end

    test "a correction of an invoice issued with oo to a business abroad changes the rate only when told to" do
      user = invoicing_admin_fixture()
      InvoicingFixtures.connect_ksef!(user.member.organization_id)
      model = compile_ksef_schema!()

      correct = fn items ->
        original =
          create_sales_invoice!(
            user,
            Map.merge(base_invoice_attrs(), %{
              ksef_number: "5261040828-20260110-#{System.unique_integer([:positive])}-AB",
              is_reverse_charge: true,
              sales_invoice_items: [
                base_item_attrs(%{vat_rate: "oo"}),
                base_item_attrs(%{index: 1, name: "Hosting", vat_rate: "oo"})
              ]
            })
          )

        xml =
          :manual
          |> Oban.Testing.with_testing_mode(fn ->
            Invoicing.correct_sales_invoice!(
              %{
                original_invoice_id: original.id,
                invoice_number: "FK/#{System.unique_integer([:positive])}",
                sales_invoice_items: items
              },
              scope: scope_for(user)
            )
          end)
          |> InvoiceRenderer.render_fa3(scope: scope_for(user))

        assert :ok = validate_xml(xml, model)
        states(xml)
      end

      # Only the price of the first line changes; the lines state `oo` or no rate at all.
      for rate <- ["oo", nil] do
        assert %{rates: rates, totals: [{"P_13_10", "50.00"}], reverse_charge: "1"} =
                 correct.([
                   base_item_attrs(%{unit_price: Decimal.new("150.00"), vat_rate: rate}),
                   base_item_attrs(%{index: 1, name: "Hosting", vat_rate: rate})
                 ])

        assert Enum.uniq(rates) == ["oo"]
      end

      # Lines without a rate keep `oo` also when their names match no single corrected line.
      assert %{rates: rates} =
               correct.([
                 base_item_attrs(%{vat_rate: nil}),
                 base_item_attrs(%{index: 1, name: "Hosting 2026", vat_rate: nil})
               ])

      assert Enum.uniq(rates) == ["oo"]

      # The user corrects the rate itself: the total moves between the fields.
      assert %{rates: rates, totals: totals, reverse_charge: "1"} =
               correct.([
                 base_item_attrs(%{vat_rate: "np II"}),
                 base_item_attrs(%{index: 1, name: "Hosting", vat_rate: "np II"})
               ])

      assert Enum.sort(rates) == ["np II", "np II", "oo", "oo"]
      assert totals == [{"P_13_9", "200.00"}, {"P_13_10", "-200.00"}]
    end
  end

  # What an FA(3) document states on its VAT: the rates of its rows, the net totals and P_18.
  defp states(xml) do
    %{
      rates: ~r|<P_12>(.+?)</P_12>| |> Regex.scan(xml, capture: :all_but_first) |> List.flatten(),
      totals:
        ~r|<(P_13_\d+)>(.+?)</P_13_\d+>|
        |> Regex.scan(xml, capture: :all_but_first)
        |> Enum.map(&List.to_tuple/1),
      reverse_charge: ~r|<P_18>(.)</P_18>| |> Regex.run(xml, capture: :all_but_first) |> hd()
    }
  end

  defp issue_xml!(input, user) do
    {:ok, invoice} =
      Oban.Testing.with_testing_mode(:manual, fn ->
        Invoicing.issue_sales_invoice(%{input: input}, scope: scope_for(user))
      end)

    InvoiceRenderer.render_fa3(invoice, scope: scope_for(user))
  end

  describe "skip_sales_invoice/1" do
    test "allows skipping locked invoices" do
      user = admin_fixture()
      invoice = locked_sales_invoice_fixture(user.member.organization_id)
      scope = scope_for(user)

      assert invoice.skip_invoicing == false

      updated_invoice = Invoicing.skip_sales_invoice!(invoice, scope: scope)

      assert updated_invoice.skip_invoicing == true

      refetched = Invoicing.get_sales_invoice!(invoice.id, scope: scope)
      assert refetched.skip_invoicing == true
    end
  end

  test "the sales invoice processor runs only the actions of its jobs" do
    organization_id = admin_fixture().member.organization_id
    invoice = locked_sales_invoice_fixture(organization_id)
    actor = %SystemActor{org_id: organization_id, role: :sales_invoice_processor}
    opts = [tenant: organization_id]

    assert Ash.can?({invoice, :record_ksef_submission}, actor, opts)
    assert Ash.can?({invoice, :generate_share_token}, actor, opts)
    refute Ash.can?({invoice, :skip_for_matching}, actor, opts)
    refute Ash.can?({invoice, :update_internal_note}, actor, opts)
    refute Ash.can?({SalesInvoice, :draft, %{}}, actor, opts)
  end

  # The mark describes one buyer's number (FA(3) NrID), so it must not outlive it.
  test "clears the other tax ID mark when the buyer's number changes without it" do
    user = invoicing_admin_fixture()

    invoice =
      create_draft!(
        user,
        Map.merge(draft_attrs(), %{
          buyer_id: "12345678",
          buyer_country: "CZ",
          buyer_other_tax_id: true,
          sales_invoice_items: [base_item_attrs(%{})]
        })
      )

    assert invoice.buyer_other_tax_id

    assert update_sales_invoice!(user, invoice, %{input: %{buyer_full_name: "Acme s.r.o."}}).buyer_other_tax_id

    refute update_sales_invoice!(user, invoice, %{input: %{buyer_id: "699001234"}}).buyer_other_tax_id
  end

  describe "persisted KSeF lock" do
    test "rejects updates and item changes from a record read before locking" do
      user = invoicing_admin_fixture()
      scope = scope_for(user)

      invoice =
        create_draft!(user, Map.put(draft_attrs(), :sales_invoice_items, [base_item_attrs(%{})]))

      [item] = invoice.sales_invoice_items
      Invoicing.start_sales_invoice_ksef_submission!(invoice, scope: scope)

      assert {:error, %Invalid{}} =
               Invoicing.revise_sales_invoice_draft(invoice, %{buyer_full_name: "Changed buyer"}, scope: scope)

      assert {:error, %Invalid{}} =
               invoice
               |> Ash.Changeset.for_update(
                 :denormalize_item_names,
                 %{item_names: "Changed item names"},
                 scope: scope
               )
               |> Ash.update(scope: scope)

      assert {:error, %Invalid{}} =
               Invoicing.revise_sales_invoice_draft(
                 invoice,
                 %{sales_invoice_items: [%{id: item.id, name: "Changed item", unit_price: 500}]},
                 scope: scope
               )

      refetched =
        Invoicing.get_sales_invoice!(invoice.id, load: [:sales_invoice_items], scope: scope)

      assert refetched.buyer_full_name == invoice.buyer_full_name
      assert [%{name: name, unit_price: price}] = refetched.sales_invoice_items
      assert name == item.name
      assert Decimal.equal?(price, item.unit_price)
    end

    test "rejects deletion from a record read before locking" do
      user = admin_fixture()
      scope = scope_for(user)

      invoice =
        create_sales_invoice!(
          user,
          Map.put(base_invoice_attrs(), :sales_invoice_items, [base_item_attrs(%{})])
        )

      Invoicing.start_sales_invoice_ksef_submission!(invoice, scope: scope)

      assert {:error, %Invalid{}} = Invoicing.destroy_sales_invoice(invoice, scope: scope)
      assert Invoicing.get_sales_invoice!(invoice.id, scope: scope).locked_at
    end

    test "rejects deletion from a record read before receiving a KSeF number" do
      user = admin_fixture()
      scope = scope_for(user)

      invoice =
        create_sales_invoice!(
          user,
          Map.put(base_invoice_attrs(), :sales_invoice_items, [base_item_attrs(%{})])
        )

      Invoicing.confirm_sales_invoice_in_ksef!(
        invoice,
        %{ksef_number: "5261040828-20260110-ABCDEF123456-AB"},
        scope: scope
      )

      assert {:error, %Invalid{}} = Invoicing.destroy_sales_invoice(invoice, scope: scope)
      assert Invoicing.get_sales_invoice!(invoice.id, scope: scope).ksef_number
    end
  end

  describe "EU VAT number guard" do
    # Synthetic Swedish buyer: 1234567897 is a Luhn-valid organisation number; the VAT number appends 01.
    defp swedish_input(buyer_id) do
      issue_input()
      |> Map.merge(%{buyer_id: buyer_id, buyer_country: "SE", buyer_full_name: "Testbolaget AB"})
      |> Map.put(:invoice_number, "FV/#{System.unique_integer([:positive])}")
    end

    defp issue(user, input) do
      Oban.Testing.with_testing_mode(:manual, fn ->
        Invoicing.issue_sales_invoice(%{input: input}, scope: scope_for(user))
      end)
    end

    test "issues a Swedish VAT number and blocks the organisation number alone" do
      user = invoicing_admin_fixture()
      InvoicingFixtures.connect_ksef!(user.member.organization_id)

      assert {:ok, _invoice} = issue(user, swedish_input("123456789701"))

      assert {:error, %Invalid{errors: errors}} = issue(user, swedish_input("1234567897"))
      assert Enum.any?(errors, &match?(%InvalidAttribute{field: :buyer_id}, &1))

      assert {:error, %Invalid{}} = issue(user, swedish_input("123456789101"))
    end

    test "blocks a number carrying its country prefix for another member state" do
      user = invoicing_admin_fixture()
      InvoicingFixtures.connect_ksef!(user.member.organization_id)

      assert {:error, %Invalid{}} =
               issue(
                 user,
                 "x"
                 |> swedish_input()
                 |> Map.put(:buyer_id, "DE123456789")
                 |> Map.put(:buyer_country, "DE")
               )
    end

    test "cancels an invoice issued with a broken number only after confirmation" do
      user = invoicing_admin_fixture()
      InvoicingFixtures.connect_ksef!(user.member.organization_id)

      original =
        create_sales_invoice!(
          user,
          Map.merge(base_invoice_attrs(), %{
            buyer_id: "1234567897",
            buyer_country: "SE",
            seller_account_swift: "WBKPPLPP",
            seller_account_bank_name: "Bank Przykładowy",
            seller_account_description: "Rachunek VAT",
            sales_invoice_items: [base_item_attrs(%{})]
          })
        )

      Ash.Seed.update!(original, %{ksef_number: "5261040828-20260110-ABCDEF123456-AB"})

      Oban.Testing.with_testing_mode(:manual, fn ->
        assert {:error, %Invalid{errors: errors}} =
                 SalesInvoice.cancel(original.id, scope: scope_for(user))

        assert Enum.any?(errors, &match?(%{field: :confirm_corrected_buyer_vat_id}, &1))

        assert {:ok, correction} =
                 SalesInvoice.cancel(original.id, %{confirm_corrected_buyer_vat_id: true}, scope: scope_for(user))

        assert correction.buyer_id == "1234567897"
        assert correction.seller_account_swift == "WBKPPLPP"
      end)
    end

    test "previews a correction of an invoice issued with a broken number" do
      user = invoicing_admin_fixture()

      original =
        create_sales_invoice!(
          user,
          Map.merge(base_invoice_attrs(), %{
            buyer_id: "1234567897",
            buyer_country: "SE",
            sales_invoice_items: [base_item_attrs(%{})]
          })
        )

      Ash.Seed.update!(original, %{ksef_number: "5261040828-20260110-ABCDEF123456-AB"})

      assert {:ok, %SalesInvoice{buyer_id: "1234567897"}} =
               Invoicing.preview_sales_invoice_correction(
                 %{invoice: swedish_input("1234567897"), original_invoice_id: original.id},
                 scope: scope_for(user)
               )
    end
  end

  describe "issuance" do
    for role <- [:admin, :accountant, :sales_invoicing] do
      @role role
      test "#{role} issues an earlier draft with today's date and queues KSeF using connection metadata" do
        admin = invoicing_admin_fixture()
        user = user_in_org_fixture(admin.member.organization_id, %{role: @role})
        scope = scope_for(user)
        InvoicingFixtures.connect_ksef!(scope.tenant)

        draft =
          create_sales_invoice!(
            user,
            Map.merge(base_invoice_attrs(), %{
              invoice_number: nil,
              issue_date: Date.add(Date.utc_today(), -30),
              sales_invoice_items: [base_item_attrs(%{})]
            })
          )

        # Manual mode keeps the queued KSeF job from running against the API.
        assert {:ok, issued} =
                 Oban.Testing.with_testing_mode(:manual, fn ->
                   Invoicing.finalize_sales_invoice_draft(
                     draft,
                     %{invoice_number: "FV/#{System.unique_integer([:positive])}"},
                     scope: scope
                   )
                 end)

        assert issued.id == draft.id
        assert issued.issue_date == LocalDate.today()
        assert issued.ksef_submission_status == :submitting

        assert Invoicing.get_sales_invoice!(draft.id, scope: scope).invoice_number ==
                 issued.invoice_number

        assert_enqueued(
          worker: SubmissionWorker,
          args: %{
            "action" => "submit",
            "organization_id" => scope.tenant,
            "sales_invoice_id" => issued.id
          }
        )

        if @role != :admin do
          assert {:error, %Forbidden{}} = Ksef.get_credential(scope: scope)
        end
      end
    end

    for role <- [:invoicing, :employee] do
      @role role
      test "#{role} cannot issue a draft or enqueue a standalone submission" do
        admin = invoicing_admin_fixture()
        InvoicingFixtures.connect_ksef!(admin.member.organization_id)
        user = user_in_org_fixture(admin.member.organization_id, %{role: @role})
        draft = create_draft!(admin, %{input: issue_input()})
        numbered = create_sales_invoice!(admin, base_invoice_attrs())

        Oban.Testing.with_testing_mode(:manual, fn ->
          assert {:error, _error} =
                   Invoicing.finalize_sales_invoice_draft(draft, %{invoice_number: "FV/1/2026"}, scope: scope_for(user))

          assert {:error, %Forbidden{}} =
                   Ksef.submit_sales_invoice(numbered.id, scope_for(user))
        end)

        assert Invoicing.get_sales_invoice!(draft.id, scope: scope_for(admin)).invoice_number ==
                 nil

        refute_enqueued(worker: SubmissionWorker)
      end
    end

    test "sales_invoicing issues and deletes drafts but neither corrects, matches nor sees payments" do
      admin = invoicing_admin_fixture()
      organization_id = admin.member.organization_id
      user = user_in_org_fixture(organization_id, %{role: :sales_invoicing})
      scope = scope_for(user)
      opts = [tenant: organization_id]
      draft = create_draft!(user, %{input: issue_input()})
      numbered = create_sales_invoice!(admin, base_invoice_attrs())

      assert Ash.can?({SalesInvoice, :issue, %{}}, user, opts)
      assert Ash.can?({draft, :destroy}, user, opts)
      refute Ash.can?({numbered, :destroy}, user, opts)
      refute Ash.can?({SalesInvoice, :correct, %{}}, user, opts)
      refute Ash.can?({SalesInvoice, :cancel, %{}}, user, opts)
      refute Ash.can?({numbered, :skip_for_matching}, user, opts)
      refute Ash.can?({numbered, :connect_transactions}, user, opts)
      refute Ash.can?({SalesInvoice, :transaction_suggestions, %{}}, user, opts)

      # Skipping an invoice settles it outside the bank, which is payment matching.
      assert {:error, %Forbidden{}} =
               Invoicing.draft_sales_invoice(
                 %{input: Map.put(issue_input(), :skip_invoicing, true)},
                 scope: scope
               )

      assert [_draft, _numbered] = Invoicing.list_sales_invoices!(scope: scope)
      assert [] = Invoicing.list_sales_invoices!(%{reconciliation: :pending}, scope: scope)
      assert [] = Invoicing.list_sales_invoices!(%{overdue_on: LocalDate.today()}, scope: scope)

      assert %{
               reconciliation_status: %Ash.ForbiddenField{},
               skip_invoicing: %Ash.ForbiddenField{}
             } =
               Invoicing.get_sales_invoice!(numbered.id,
                 load: [:reconciliation_status],
                 scope: scope
               )
    end

    test "sales_invoicing issues an invoice paid on issue, whose payment the system expects" do
      admin = invoicing_admin_fixture()
      user = user_in_org_fixture(admin.member.organization_id, %{role: :sales_invoicing})
      InvoicingFixtures.connect_ksef!(admin.member.organization_id)
      paid_on = Date.add(LocalDate.today(), -1)

      input =
        Map.merge(issue_input(), %{
          invoice_number: "FV/#{System.unique_integer([:positive])}",
          payment_method: :card,
          paid_on: paid_on,
          due_date: Date.add(paid_on, 14)
        })

      assert {:ok, invoice} =
               Oban.Testing.with_testing_mode(:manual, fn ->
                 Invoicing.issue_sales_invoice(%{input: input}, scope: scope_for(user))
               end)

      assert %{expected_transactions: [%{date: ^paid_on}]} =
               Ash.load!(invoice, :expected_transactions, scope: scope_for(admin))
    end

    test "sales_invoicing issues an order's invoice through the API action, once per order" do
      admin = invoicing_admin_fixture()
      organization_id = admin.member.organization_id
      user = user_in_org_fixture(organization_id, %{role: :sales_invoicing})
      InvoicingFixtures.connect_ksef!(organization_id)
      today = LocalDate.today()

      order = %{
        external_id: "order-#{System.unique_integer([:positive])}",
        buyer_type: :individual,
        buyer_given_name: "Anna",
        buyer_surname: "Nowak",
        buyer_address: "ul. Polna 1, 00-001 Warszawa",
        items: [%{name: "Mug", quantity: "2", unit: "szt.", unit_price: "49.00", vat_rate: "23"}],
        paid_on: today,
        payment_method: :card
      }

      issue = fn ->
        Oban.Testing.with_testing_mode(:manual, fn ->
          Invoicing.issue_sales_invoice_from_api(order, scope: scope_for(user))
        end)
      end

      assert {:ok, %SalesInvoice{id: id, invoice_number: number}} = issue.()
      assert number
      assert {:ok, %SalesInvoice{id: ^id}} = issue.()

      assert %{expected_transactions: [%{date: ^today}]} =
               id
               |> Invoicing.get_sales_invoice!(scope: scope_for(admin))
               |> Ash.load!(:expected_transactions, scope: scope_for(admin))
    end

    test "sales_invoicing does not see the payment reminders sent for an invoice" do
      admin = invoicing_admin_fixture()
      organization_id = admin.member.organization_id
      user = user_in_org_fixture(organization_id, %{role: :sales_invoicing})
      invoice = create_sales_invoice!(admin, base_invoice_attrs())

      for delivery_type <- [:basic, :reminder] do
        Ash.Seed.seed!(SalesInvoiceEmailDelivery, %{
          delivery_type: delivery_type,
          status: :sent,
          sales_invoice_id: invoice.id,
          organization_id: organization_id
        })
      end

      deliveries = fn actor ->
        invoice.id
        |> Invoicing.get_sales_invoice!(load: [:email_deliveries], scope: scope_for(actor))
        |> Map.fetch!(:email_deliveries)
        |> Enum.map(& &1.delivery_type)
        |> Enum.sort()
      end

      assert deliveries.(admin) == [:basic, :reminder]
      assert deliveries.(user) == [:basic]
    end

    test "rejects foreign invoices and a tenant that does not belong to the actor" do
      owner = invoicing_admin_fixture()
      foreign = invoicing_admin_fixture()
      user = user_in_org_fixture(owner.member.organization_id, %{role: :accountant})
      InvoicingFixtures.connect_ksef!(owner.member.organization_id)
      InvoicingFixtures.connect_ksef!(foreign.member.organization_id)
      draft = create_draft!(foreign, %{input: issue_input()})
      numbered = create_sales_invoice!(foreign, base_invoice_attrs())

      Oban.Testing.with_testing_mode(:manual, fn ->
        for actor <- [user, owner],
            tenant <- [owner.member.organization_id, foreign.member.organization_id] do
          scope = %Scope{actor: actor, tenant: tenant}

          assert {:error, _error} =
                   Invoicing.finalize_sales_invoice_draft(draft, %{invoice_number: "FV/1/2026"}, scope: scope)

          assert {:error, _error} = Ksef.submit_sales_invoice(numbered.id, scope)
        end
      end)

      assert Invoicing.get_sales_invoice!(draft.id, scope: scope_for(foreign)).invoice_number ==
               nil

      refute_enqueued(worker: SubmissionWorker)
    end

    for connection <- [:missing, :connecting, :expired] do
      @connection connection
      test "accountant cannot issue or enqueue with a #{@connection} KSeF connection" do
        admin = invoicing_admin_fixture()
        user = user_in_org_fixture(admin.member.organization_id, %{role: :accountant})

        if @connection != :missing do
          InvoicingFixtures.connect_ksef!(admin.member.organization_id)

          [scope: scope_for(admin)]
          |> Ksef.get_credential!()
          |> Ash.Seed.update!(
            if @connection == :expired,
              do: %{expires_on: Date.add(Date.utc_today(), -1)},
              else: %{status: :authenticating}
          )
        end

        draft = create_draft!(admin, %{input: issue_input()})
        numbered = create_sales_invoice!(admin, base_invoice_attrs())

        Oban.Testing.with_testing_mode(:manual, fn ->
          assert {:error, %Invalid{}} =
                   Invoicing.finalize_sales_invoice_draft(draft, %{invoice_number: "FV/1/2026"}, scope: scope_for(user))

          assert {:error, :not_authenticated} =
                   Ksef.submit_sales_invoice(numbered.id, scope_for(user))
        end)

        assert Invoicing.get_sales_invoice!(draft.id, scope: scope_for(admin)).invoice_number ==
                 nil

        refute_enqueued(worker: SubmissionWorker)
      end
    end

    test "issues nothing without a KSeF connection" do
      user = invoicing_admin_fixture()

      assert {:error, %Invalid{}} =
               Invoicing.issue_sales_invoice(
                 %{input: Map.put(issue_input(), :invoice_number, "FV/1/2026")},
                 scope: scope_for(user)
               )

      assert [] = Invoicing.list_sales_invoices!(scope: scope_for(user))
    end

    test "issues each confirmation only once" do
      user = invoicing_admin_fixture()
      InvoicingFixtures.connect_ksef!(user.member.organization_id)
      confirmation_id = Ash.UUIDv7.generate()

      attrs = %{
        input: Map.put(issue_input(), :invoice_number, "FV/#{System.unique_integer([:positive])}"),
        confirmation_id: confirmation_id
      }

      {first_attempt, second_attempt} =
        Oban.Testing.with_testing_mode(:manual, fn ->
          {Invoicing.issue_sales_invoice(attrs, scope: scope_for(user)),
           Invoicing.issue_sales_invoice(
             put_in(attrs.input.invoice_number, "FV/#{System.unique_integer([:positive])}"),
             scope: scope_for(user)
           )}
        end)

      assert {:ok, %{id: ^confirmation_id}} = first_attempt

      assert {:error, %Invalid{}} = second_attempt
      assert [_issued] = Invoicing.list_sales_invoices!(scope: scope_for(user))
    end

    test "issues an advance invoice as paid for good and queues its KSeF submission" do
      user = invoicing_admin_fixture()
      scope = scope_for(user)
      InvoicingFixtures.connect_ksef!(scope.tenant)
      payment_date = Date.add(LocalDate.today(), -2)

      input =
        Map.merge(issue_input(), %{
          ksef_invoice_kind: :advance,
          invoice_number: "FZ/#{System.unique_integer([:positive])}",
          payment_method: :card,
          sale_date: payment_date,
          due_date: Date.add(payment_date, 30),
          skip_invoicing: false
        })

      assert {:ok, invoice} =
               Oban.Testing.with_testing_mode(:manual, fn ->
                 Invoicing.issue_sales_invoice(%{input: input}, scope: scope)
               end)

      assert %{ksef_invoice_kind: :advance, skip_invoicing: false, due_date: nil} = invoice

      # Its payment is expected until the bank transaction arrives, so it is matched already.
      invoice_id = invoice.id

      invoice =
        Ash.load!(invoice, [:amount, expected_transactions: [:sales_invoices]], scope: scope)

      assert [
               %{
                 date: ^payment_date,
                 amount: amount,
                 description: number,
                 sales_invoices: [%{id: ^invoice_id}]
               }
             ] = invoice.expected_transactions

      assert Money.equal?(amount, invoice.amount)
      assert number == invoice.invoice_number

      assert [%{id: ^invoice_id, reconciliation_status: :matched}] =
               Invoicing.list_sales_invoices!(%{reconciliation: :matched},
                 load: [:reconciliation_status],
                 scope: scope
               )

      # An unnumbered advance draft is not issued yet, so it expects no payment.
      draft =
        Invoicing.draft_sales_invoice!(
          %{input: Map.put(issue_input(), :ksef_invoice_kind, :advance)},
          scope: scope
        )

      assert [%{id: draft_id, reconciliation_status: :pending}] =
               Invoicing.list_sales_invoices!(%{reconciliation: :pending},
                 load: [:reconciliation_status],
                 scope: scope
               )

      assert draft_id == draft.id

      assert_enqueued(
        worker: SubmissionWorker,
        args: %{
          "action" => "submit",
          "organization_id" => scope.tenant,
          "sales_invoice_id" => invoice.id
        }
      )

      # Deleted before KSeF has it, the invoice takes its expected payment along.
      :ok = Invoicing.destroy_sales_invoice(invoice, scope: scope)
      assert [] = Firmowid.Finances.list_expected_transactions!(scope: scope)
    end

    test "issues a VAT invoice paid before issue as paid, stating the payment in its XML" do
      user = invoicing_admin_fixture()
      scope = scope_for(user)
      InvoicingFixtures.connect_ksef!(scope.tenant)
      paid_on = Date.add(LocalDate.today(), -1)

      input =
        Map.merge(issue_input(), %{
          invoice_number: "FV/#{System.unique_integer([:positive])}",
          payment_method: :card,
          paid_on: paid_on,
          due_date: Date.add(paid_on, 14),
          skip_invoicing: false
        })

      assert {:ok, invoice} =
               Oban.Testing.with_testing_mode(:manual, fn ->
                 Invoicing.issue_sales_invoice(%{input: input}, scope: scope)
               end)

      # Nothing is due: its payment is expected until the bank transaction arrives.
      assert %{
               ksef_invoice_kind: :vat,
               paid_on: ^paid_on,
               due_date: nil,
               skip_invoicing: false
             } =
               invoice

      assert %{reconciliation_status: :matched, expected_transactions: [%{date: ^paid_on}]} =
               Ash.load!(invoice, [:reconciliation_status, :expected_transactions], scope: scope)

      xml = issued_invoice_xml(invoice, scope)

      assert xml =~
               ~r/<Platnosc>\s*<Zaplacono>1<\/Zaplacono>\s*<DataZaplaty>#{paid_on}<\/DataZaplaty>/

      assert xml =~ ~r/<RodzajFaktury>\s*VAT\s*<\/RodzajFaktury>/
      refute xml =~ "<TerminPlatnosci>"
    end

    test "points to organization settings when seller details are missing" do
      user = admin_fixture()

      assert {:error, %Invalid{errors: errors}} =
               Invoicing.draft_sales_invoice(%{input: issue_input()},
                 scope: scope_for(user)
               )

      assert %{message: "Complete the company address in the organization settings."} =
               Enum.find(errors, &match?(%{field: :seller_address}, &1))
    end

    test "previews input whose omitted fields arrive as explicit nulls" do
      user = invoicing_admin_fixture()

      fields =
        Keyword.keys(Firmowid.Invoicing.Types.InvoiceInput.subtype_constraints()[:fields])

      invoice = Map.merge(Map.new(fields, &{&1, nil}), issue_input())

      assert {:ok, preview} =
               Invoicing.preview_sales_invoice(%{invoice: invoice}, scope: scope_for(user))

      assert preview.is_reverse_charge == false
      assert [%{vat_rate: "23"}] = preview.sales_invoice_items
    end

    test "a null beside the input keeps a field's default on a new draft and its value on a revised one" do
      user = invoicing_admin_fixture()
      attrs = Map.put(draft_attrs(), :sales_invoice_items, [base_item_attrs(%{})])

      draft = create_draft!(user, Map.merge(attrs, %{payment_method: nil, is_cash_account: nil}))

      assert draft.payment_method == :transfer
      assert draft.is_cash_account == false

      saved = update_sales_invoice!(user, draft, %{payment_method: :cash})

      revised =
        update_sales_invoice!(user, saved, %{
          payment_method: nil,
          is_cash_account: nil,
          buyer_full_name: "Other GmbH"
        })

      assert revised.buyer_full_name == "Other GmbH"
      assert revised.payment_method == :cash
      assert revised.is_cash_account == false
    end
  end

  describe "a correction's corrected invoice reference" do
    test "is kept only on a correction of an invoice issued outside KSeF" do
      user = admin_fixture()
      items = [base_item_attrs(%{})]
      attrs = Map.put(base_invoice_attrs(), :sales_invoice_items, items)
      invoice = create_sales_invoice!(user, attrs)

      correction =
        create_sales_invoice!(
          user,
          attrs
          |> Map.merge(%{ksef_invoice_kind: :kor, corrected_invoice_id: invoice.id})
          |> Map.put(:invoice_number, "KZ/#{System.unique_integer([:positive])}")
        )

      # Only a KSeF import accepts them, so the usual update reports them as unknown inputs.
      changeset =
        Ash.Changeset.for_update(
          invoice,
          :revise,
          %{corrected_invoice_number: "FV/1", corrected_invoice_date: ~D[2026-01-10]},
          Ash.Scope.to_opts(scope_for(user))
        )

      assert Enum.any?(
               changeset.errors,
               &match?(%Ash.Error.Invalid.NoSuchInput{input: :corrected_invoice_number}, &1)
             )

      # Every invoice that links the invoice it corrects keeps its number and date through that
      # link, and a VAT or advance invoice has nothing to correct.
      for other <- [invoice, correction] do
        error =
          assert_raise Invalid, fn ->
            Ash.Seed.update!(other, %{
              corrected_invoice_number: "FV/1",
              corrected_invoice_date: ~D[2026-01-10]
            })
          end

        assert Enum.any?(
                 error.errors,
                 &match?(%InvalidAttribute{field: :corrected_invoice_number}, &1)
               )
      end
    end

    test "a correction with no kind does not count as one of an invoice issued outside KSeF" do
      user = admin_fixture()
      attrs = Map.put(base_invoice_attrs(), :sales_invoice_items, [base_item_attrs(%{})])
      invoice = create_sales_invoice!(user, attrs)

      error =
        assert_raise Invalid, fn ->
          Ash.Seed.update!(invoice, %{
            ksef_invoice_kind: nil,
            corrected_invoice_number: "FV/1",
            corrected_invoice_date: ~D[2026-01-10]
          })
        end

      assert Enum.any?(
               error.errors,
               &match?(%InvalidAttribute{field: :corrected_invoice_number}, &1)
             )
    end
  end

  describe "cash accounting" do
    defp domestic_input(overrides) do
      issue_input()
      |> Map.merge(%{
        invoice_type: :poland,
        invoice_number: "FV/#{System.unique_integer([:positive])}",
        currency: "PLN",
        buyer_id: "1111111111",
        buyer_full_name: "Acme Sp. z o.o.",
        buyer_address: "ul. Prosta 1, 00-001 Warszawa",
        buyer_country: "PL"
      })
      |> Map.merge(overrides)
    end

    test "KSeF states the chosen cash accounting whatever the payment method" do
      user = invoicing_admin_fixture()
      scope = scope_for(user)
      InvoicingFixtures.connect_ksef!(scope.tenant)

      # The second invoice turns off what the first one made the organization remember.
      for {payment_method, cash_accounting?, p_16} <- [
            {:transfer, true, "1"},
            {:cash, false, "2"}
          ] do
        input =
          domestic_input(%{payment_method: payment_method, is_cash_account: cash_accounting?})

        issued =
          Oban.Testing.with_testing_mode(:manual, fn ->
            Invoicing.issue_sales_invoice!(%{input: input}, scope: scope)
          end)

        assert issued.is_cash_account == cash_accounting?
        assert issued_invoice_xml(issued, scope) =~ "<P_16>#{p_16}</P_16>"
      end
    end

    test "a new domestic invoice starts with the cash accounting the organization issued last" do
      user = invoicing_admin_fixture()
      scope = scope_for(user)
      InvoicingFixtures.connect_ksef!(scope.tenant)

      Oban.Testing.with_testing_mode(:manual, fn ->
        Invoicing.issue_sales_invoice!(%{input: domestic_input(%{is_cash_account: true})},
          scope: scope
        )
      end)

      assert Invoicing.draft_sales_invoice!(%{input: domestic_input(%{})}, scope: scope).is_cash_account

      # A foreign invoice never uses it, also when asked to.
      refute Invoicing.draft_sales_invoice!(
               %{input: Map.put(issue_input(), :is_cash_account, true)},
               scope: scope
             ).is_cash_account

      # Turning it off on one invoice is a choice too, not a missing answer.
      refute Invoicing.draft_sales_invoice!(%{input: domestic_input(%{is_cash_account: false})},
               scope: scope
             ).is_cash_account
    end

    test "an organization outside VAT never uses cash accounting" do
      user = invoicing_admin_fixture()
      scope = scope_for(user)

      scope.tenant
      |> Core.get_organization!(scope: scope)
      |> Ash.Seed.update!(%{
        is_vat_payer: false,
        vat_exemption_type: :art_113,
        is_cash_account: true
      })

      refute Invoicing.draft_sales_invoice!(%{input: domestic_input(%{is_cash_account: true})},
               scope: scope
             ).is_cash_account

      # Issuing such an invoice leaves what the organization remembered from its VAT days.
      InvoicingFixtures.connect_ksef!(scope.tenant)

      Oban.Testing.with_testing_mode(:manual, fn ->
        Invoicing.issue_sales_invoice!(%{input: domestic_input(%{})}, scope: scope)
      end)

      assert Core.get_organization!(scope.tenant, scope: scope).is_cash_account
    end

    test "a correction of a foreign invoice cannot turn cash accounting on" do
      user = admin_fixture()
      scope = scope_for(user)

      invoice =
        user
        |> create_sales_invoice!(Map.put(base_invoice_attrs(), :sales_invoice_items, [base_item_attrs(%{})]))
        |> Ash.Seed.update!(%{ksef_number: "5261040828-20260110-ABCDEF123456-AB"})

      InvoicingFixtures.connect_ksef!(scope.tenant)

      correction =
        Oban.Testing.with_testing_mode(:manual, fn ->
          SalesInvoice.correct!(
            %{
              original_invoice_id: invoice.id,
              invoice_number: "FK/#{System.unique_integer([:positive])}",
              is_cash_account: true,
              sales_invoice_items: [base_item_attrs(%{unit_price: Decimal.new("50")})]
            },
            scope: scope
          )
        end)

      refute invoice.is_cash_account
      refute correction.is_cash_account
    end
  end

  defp invoicing_admin_fixture do
    user = admin_fixture()

    user.member.organization_id
    |> Core.get_organization!(actor: user, tenant: user.member.organization_id)
    |> Ash.Seed.update!(%{address: "ul. Testowa 1, 00-001 Warszawa"})

    user
  end

  describe "payment on issue" do
    test "rejects a VAT invoice paid after its issue date" do
      user = invoicing_admin_fixture()
      InvoicingFixtures.connect_ksef!(user.member.organization_id)

      input =
        Map.merge(issue_input(), %{
          invoice_number: "FV/#{System.unique_integer([:positive])}",
          paid_on: Date.add(LocalDate.today(), 1)
        })

      assert {:error, %Invalid{errors: [%InvalidAttribute{field: :paid_on}]}} =
               Invoicing.issue_sales_invoice(%{input: input}, scope: scope_for(user))
    end

    test "rejects an advance invoice paid after its issue date" do
      user = invoicing_admin_fixture()
      InvoicingFixtures.connect_ksef!(user.member.organization_id)

      input =
        Map.merge(issue_input(), %{
          ksef_invoice_kind: :advance,
          invoice_number: "FZ/#{System.unique_integer([:positive])}",
          sale_date: Date.add(LocalDate.today(), 1)
        })

      assert {:error, %Invalid{errors: [%InvalidAttribute{field: :sale_date}]}} =
               Invoicing.issue_sales_invoice(%{input: input}, scope: scope_for(user))
    end

    test "an advance invoice is paid on its sale date, not on a paid_on day" do
      user = invoicing_admin_fixture()
      today = LocalDate.today()

      draft =
        Invoicing.draft_sales_invoice!(
          %{
            input:
              Map.merge(issue_input(), %{
                ksef_invoice_kind: :advance,
                sale_date: Date.add(today, -3),
                paid_on: Date.add(today, -1)
              })
          },
          scope: scope_for(user)
        )

      assert %{paid_on: nil, due_date: nil, sale_date: sale_date} = draft
      assert sale_date == Date.add(today, -3)
    end
  end

  defp create_draft!(user, attrs) do
    user
    |> scope_for()
    |> then(&Invoicing.draft_sales_invoice!(attrs, scope: &1))
    |> Ash.load!([:sales_invoice_items], scope: scope_for(user))
  end

  defp update_sales_invoice!(user, invoice, attrs) do
    updated = Invoicing.revise_sales_invoice_draft!(invoice, attrs, scope: scope_for(user))
    Ash.load!(updated, [:sales_invoice_items], scope: scope_for(user))
  end

  defp draft_attrs do
    Map.drop(base_invoice_attrs(), [
      :invoice_number,
      :issue_date,
      :seller_nip,
      :seller_display_name,
      :seller_address,
      :ksef_invoice_kind
    ])
  end

  defp issue_input do
    base_invoice_attrs()
    |> Map.drop([
      :invoice_number,
      :seller_nip,
      :seller_display_name,
      :seller_address,
      :ksef_invoice_kind
    ])
    |> Map.put(:sales_invoice_items, [base_item_attrs(%{})])
  end

  defp scope_for(user), do: %Scope{actor: user, tenant: user.member.organization_id}

  defp issued_invoice_xml(invoice, scope) do
    # The renderer generates a fresh timestamp on each call; compare the issued content.
    invoice
    |> InvoiceRenderer.render_fa3(scope: scope)
    |> String.replace(~r/<DataWytworzeniaFa>[^<]+<\/DataWytworzeniaFa>/, "")
  end

  defp create_sales_invoice!(user, attrs) do
    invoice = InvoicingFixtures.seed_sales_invoice!(attrs, scope: scope_for(user))
    Ash.load!(invoice, [:sales_invoice_items], scope: scope_for(user))
  end

  defp base_invoice_attrs do
    %{
      invoice_type: :foreign,
      invoice_number: "FV/#{System.unique_integer([:positive])}",
      sale_date: ~D[2026-01-10],
      issue_date: ~D[2026-01-10],
      due_date: ~D[2026-01-24],
      payment_method: :transfer,
      currency: "EUR",
      seller_nip: "1234567890",
      seller_display_name: "Seller Sp. z o.o.",
      seller_address: "ul. Testowa 1, 00-001 Warszawa",
      seller_account_number: "12345678901234567890123456",
      buyer_type: :company,
      buyer_id: "123456789",
      buyer_full_name: "Buyer GmbH",
      buyer_address: "Teststrasse 1, 10115 Berlin",
      buyer_country: "DE",
      ksef_invoice_kind: :vat
    }
  end

  defp base_item_attrs(overrides) do
    Enum.into(overrides, %{
      index: 0,
      name: "Programming service",
      quantity: Decimal.new("1"),
      unit: "szt.",
      unit_price: Decimal.new("100.00"),
      vat_rate: "23"
    })
  end

  defp locked_sales_invoice_fixture(organization_id, share_token \\ nil) do
    Ash.Seed.seed!(SalesInvoice, %{
      invoice_number: "FV/01/2026",
      sale_date: ~D[2026-01-01],
      issue_date: ~D[2026-01-01],
      due_date: ~D[2026-01-15],
      payment_method: :transfer,
      currency: "PLN",
      buyer_type: :company,
      buyer_id: "1234567890",
      buyer_full_name: "Test Buyer",
      buyer_address: "ul. Testowa 1",
      buyer_country: "PL",
      seller_display_name: "Test Seller",
      seller_nip: "1234567890",
      seller_address: "ul. Sprzedawcy 2",
      organization_id: organization_id,
      locked_at: DateTime.utc_now(:second),
      share_token: share_token
    })
  end
end
