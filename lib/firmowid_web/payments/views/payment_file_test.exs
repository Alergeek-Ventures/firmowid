defmodule FirmowidWeb.Payments.Views.PaymentFileTest do
  @moduledoc "Checks what gets into the downloaded payment file, what is left out and who may open it."
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Blobs.Blob
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.LocalDate
  alias Firmowid.Payroll
  alias Firmowid.Payroll.MemberPayrollInput
  alias Firmowid.Payroll.UserEmploymentContract
  alias Firmowid.Payroll.UserSalary
  alias Firmowid.Scope

  @payer "PL97105000997603123456789012"
  @known "61109010140000071219812874"
  @new "81109010140000071219800001"

  setup %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id

    account =
      bank_account_fixture_for_organization!(organization_id, %{iban: @payer, currency: "PLN"})

    %{
      conn: log_in_user(conn, admin),
      account: account,
      organization_id: organization_id,
      scope: %Scope{actor: admin, tenant: organization_id}
    }
  end

  describe "cost invoices" do
    test "downloads the selected invoices and leaves them unpaid", %{
      conn: conn,
      organization_id: organization_id
    } do
      first =
        invoice!(organization_id, %{
          invoice_identifier: "FV/1",
          amount: Money.new!(:PLN, "-100.10")
        })

      second =
        invoice!(organization_id, %{invoice_identifier: "FV/2", amount: Money.new!(:PLN, "-0.95")})

      other = invoice!(organization_id, %{invoice_identifier: "FV/3"})

      {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")
      assert has_element?(view, "#payment-file button[type=submit][disabled]")

      select(view, [first.id, second.id])
      assert view |> element("#payment-file-total") |> render() =~ "101,05"

      lines = download(view)

      assert [["110", _, "10010" | _], ["110", _, "95" | _]] =
               Enum.map(lines, &String.split(&1, ","))

      assert Enum.at(lines, 0) =~ ~s("FV/1")
      assert Enum.at(lines, 1) =~ ~s("FV/2")
      assert Enum.all?(lines, &(&1 =~ @new))

      for invoice <- [first, second, other],
          do: assert(has_element?(view, "#transfer-#{invoice.id}"))
    end

    test "lists with a reason what cannot be in the file", %{
      conn: conn,
      organization_id: organization_id
    } do
      reasons = [
        {%{account_number: nil}, "No account number"},
        {%{amount: Money.new!(:EUR, "-10")}, "Only transfers in PLN"},
        {%{split_payment: true}, "Split payment"},
        {%{amount: Money.new!(:PLN, "-15000.01")}, "Over PLN 15,000: check the invoice for split payment"}
      ]

      invoices = for {attrs, reason} <- reasons, do: {invoice!(organization_id, attrs), reason}

      large =
        invoice!(organization_id, %{amount: Money.new!(:PLN, "-15000.01"), split_payment: false})

      # Paid already, or by card: neither waits for a transfer.
      paid = invoice!(organization_id, %{skip_invoicing: true})
      card = invoice!(organization_id, %{payment_method: :card})

      {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")

      for {invoice, reason} <- invoices do
        assert has_element?(
                 view,
                 "#skipped-#{invoice.id}",
                 Gettext.gettext(Firmowid.Gettext, reason)
               )

        refute has_element?(view, "#select-#{invoice.id}")
      end

      assert has_element?(view, "#transfer-#{large.id}")
      for invoice <- [paid, card], do: refute(render(view) =~ invoice.id)

      # A forged selection does not add a skipped invoice either.
      [{skipped, _reason} | _rest] = invoices
      render_change(view, "select", %{"transfers" => [skipped.id, large.id]})
      assert [line] = download(view)
      assert line =~ "1500001"
    end

    test "leaves out an invoice whose correction requires split payment", %{
      conn: conn,
      organization_id: organization_id
    } do
      number = "1234563218-20261201-AAAAAAAAAAAA-01"
      invoice = invoice!(organization_id, %{ksef_number: number, split_payment: false})

      invoice!(organization_id, %{
        ksef_number: "1234563218-20261202-AAAAAAAAAAAA-02",
        ksef_permanent_storage_date: ~N[2026-12-02 10:00:00],
        original_invoice_ksef_number: number,
        invoice_type: :kor,
        split_payment: true
      })

      {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")
      assert has_element?(view, "#skipped-#{invoice.id}")
    end

    test "warns about the seller's changed account before the download", %{
      conn: conn,
      organization_id: organization_id
    } do
      invoice!(organization_id, %{
        account_number: @known,
        issue_date: Date.add(LocalDate.today(), -40),
        skip_invoicing: true
      })

      invoice = invoice!(organization_id, %{account_number: @new})
      {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")

      assert has_element?(view, "#transfer-#{invoice.id} [data-tone=danger]")
      select(view, [invoice.id])
      assert has_element?(view, "#account-warning-#{invoice.id}")
    end

    test "shows data changed since the list was read instead of writing it", %{
      conn: conn,
      organization_id: organization_id
    } do
      invoice = invoice!(organization_id, %{})
      {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")
      select(view, [invoice.id])

      Ash.Seed.update!(invoice, %{account_number: @known})
      view |> element("#payment-file") |> render_submit()
      refute_push_event(view, "payment-file", %{}, 50)

      assert [line] = download(view)
      assert line =~ @known
    end

    test "is only for those who see the cost invoices", %{organization_id: organization_id} do
      for {role, opens?} <- [invoicing: true, sales_invoicing: false, employee: false] do
        user = user_in_org_fixture(organization_id, %{role: role})
        result = build_conn() |> log_in_user(user) |> live(~p"/fakturowanie/przelewy")
        assert match?({:ok, _view, _html}, result) == opens?
      end
    end
  end

  describe "payouts" do
    test "pays only those calculated in full, with an account and not paid yet", context do
      %{conn: conn, organization_id: organization_id} = context
      employee!(context, "Jan Żak", @new)
      no_account = employee!(context, "Ewa Nowak", nil)
      paid = employee!(context, "Adam Lis", @known)
      uncalculated = employee!(context, "Ola Mak", @known, calculated?: false)

      Ash.Seed.seed!(Transaction, %{
        bank_account_id: context.account.id,
        organization_id: organization_id,
        amount: Money.new!(:PLN, "-4420.43"),
        booking_date: ~D[2026-02-02],
        value_date: ~D[2026-02-02],
        salary_member_id: paid.member.id,
        salary_month: ~D[2026-01-01]
      })

      {:ok, view, _html} = live(conn, ~p"/zarzadzanie/pracownicy/przelewy?miesiac=2026-01-01")

      for employee <- [no_account, paid, uncalculated] do
        assert has_element?(view, "#skipped-#{employee.member.id}")
        refute has_element?(view, "#transfer-#{employee.member.id}")
      end

      render_change(view, "select_all", %{"_target" => ["all"], "all" => "on"})
      assert [line] = download(view)
      assert ["110", _date, "442043" | _rest] = String.split(line, ",")
      assert line =~ ~s("Wynagrodzenie za 01/2026")
      assert line =~ ~s("#{@new}")
    end

    test "is only for admins", %{organization_id: organization_id} do
      for role <- [:accountant, :invoicing, :employee] do
        conn = log_in_user(build_conn(), user_in_org_fixture(organization_id, %{role: role}))
        assert {:error, {:redirect, _to}} = live(conn, ~p"/zarzadzanie/pracownicy/przelewy")
      end

      # Nor by patching over from the invoices, which an accountant may open.
      accountant = user_in_org_fixture(organization_id, %{role: :accountant})

      {:ok, view, _html} =
        build_conn() |> log_in_user(accountant) |> live(~p"/fakturowanie/przelewy")

      assert {:error, {:redirect, _to}} = render_patch(view, ~p"/zarzadzanie/pracownicy/przelewy")
    end
  end

  defp select(view, ids), do: view |> form("#payment-file", %{"transfers" => ids}) |> render_change()

  defp download(view) do
    view |> element("#payment-file") |> render_submit()
    today = LocalDate.today()
    name = "przelewy-#{today}.pli"
    assert_push_event(view, "payment-file", %{name: ^name, content: content})
    lines = content |> Base.decode64!() |> String.split("\r\n", trim: true)

    assert Enum.all?(
             lines,
             &String.starts_with?(&1, "110,#{Calendar.strftime(today, "%Y%m%d")},")
           )

    lines
  end

  defp invoice!(organization_id, attrs) do
    today = LocalDate.today()

    Ash.Seed.seed!(
      CostInvoice,
      Map.merge(
        %{
          organization_id: organization_id,
          seller: "Acme Sp. z o.o.",
          seller_nip: "1234563218",
          invoice_identifier: "FV/#{System.unique_integer([:positive])}",
          sale_date: today,
          issue_date: today,
          due_date: today,
          amount: Money.new!(:PLN, "-100.00"),
          account_number: @new,
          skip_invoicing: false
        },
        attrs
      )
    )
  end

  defp employee!(%{organization_id: organization_id, scope: scope}, name, account, opts \\ []) do
    employee = user_in_org_fixture(organization_id)

    Ash.Seed.update!(employee.member, %{
      name: name,
      bank_account_number: account && "PL" <> account
    })

    blob =
      Ash.Seed.seed!(Blob, %{
        blob_path: "/test/payouts/#{System.unique_integer([:positive])}.pdf",
        blob_checksum: "payouts-#{System.unique_integer([:positive])}",
        original_filename: "umowa.pdf",
        organization_id: organization_id
      })

    Ash.Seed.seed!(UserEmploymentContract, %{
      organization_id: organization_id,
      member_id: employee.member.id,
      starts_at: ~D[2025-12-01],
      salary: Money.new!(:PLN, "100"),
      blob_id: blob.id,
      status: :active,
      contract_type: :uop
    })

    Ash.Seed.seed!(UserSalary, %{
      member_id: employee.member.id,
      organization_id: organization_id,
      hourly_rate: Decimal.new("100"),
      starts_at: ~U[2025-12-01 00:00:00Z]
    })

    if Keyword.get(opts, :calculated?, true), do: calculated!(employee, scope)
    employee
  end

  # The same facts as in `Firmowid.Payroll.MonthlyPayoutTest`: 6000 gross, 4420.43 to pay.
  defp calculated!(employee, scope) do
    Payroll.create_tax_declaration!(
      %{
        member_id: employee.member.id,
        received_on: ~D[2026-01-01],
        applies_from: ~D[2026-01-01],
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
        member_id: employee.member.id,
        salary_month: ~D[2026-01-01],
        payout_date: ~D[2026-02-02],
        payout_date_basis: :actual,
        gross: Decimal.new("6000"),
        prior_taxable_income: Decimal.new("0"),
        prior_social_base: Decimal.new("0"),
        prior_exempt_income: Decimal.new("0"),
        employer_ppk_income: Decimal.new("0"),
        single_payment: true,
        standard_pay: true
      },
      scope: scope
    )
  end
end
