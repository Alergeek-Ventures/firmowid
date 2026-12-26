defmodule Firmowid.Invoicing.CheckPayeeTest do
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Ash.Error.Invalid
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  # The status stub answers "exempt" for the second one and "active" for any it does not know.
  @active "5260250274"
  @exempt "1234563218"
  @not_registered "1111111111"
  @known "61109010140000071219812874"
  @new "37114020040000000012345678"

  setup do
    admin = admin_fixture()
    %{scope: %Scope{actor: admin, tenant: admin.member.organization_id}}
  end

  test "an account the register has, on an earlier paid invoice", %{scope: scope} do
    register!("TAK")
    paid = invoice!(scope, ~D[2026-01-10], @known)
    next = invoice!(scope, ~D[2026-02-10], "PL61 1090 1014 0000 0712 1981 2874")

    assert %{earlier_invoices: :same_account_unpaid} = check!(scope, cost_invoice_id: next.id)

    transaction = transaction!(scope)
    Invoicing.connect_cost_invoice_transactions!(paid, [transaction.id], scope: scope)

    assert %{
             vat_status: :active,
             account_in_register: :listed,
             register_confirmation: "abc-123",
             earlier_invoices: :same_account
           } = check!(scope, cost_invoice_id: next.id)

    assert_received {:asked, path, date}
    assert path == "/api/check/nip/#{@active}/bank-account/#{@known}"
    assert date == Date.to_iso8601(LocalDate.today())
  end

  test "an unpaid invoice does not vouch for its account, nor hides another of the same day", %{
    scope: scope
  } do
    register!("TAK")
    invoice!(scope, ~D[2026-02-10], @known)
    skipped = invoice!(scope, ~D[2026-02-10], @new)
    Ash.Seed.update!(skipped, %{skip_invoicing: true})
    copy = invoice!(scope, ~D[2026-02-10], @new)

    assert %{
             earlier_invoices: :other_account,
             previous_account: @known,
             previous_account_on: ~D[2026-02-10]
           } =
             check!(scope, cost_invoice_id: copy.id, nip: nil, account_number: nil)

    # The inbox announces a changed account for 60 days too.
    last_day = invoice!(scope, ~D[2026-04-11], @new)
    assert %{earlier_invoices: :other_account} = check!(scope, cost_invoice_id: last_day.id)

    later = invoice!(scope, ~D[2026-04-12], @new)
    assert %{earlier_invoices: :same_account_unpaid} = check!(scope, cost_invoice_id: later.id)
  end

  test "a changed account the register does not have, given without an invoice", %{scope: scope} do
    register!("NIE")
    invoice!(scope, ~D[2026-01-10], @known)

    assert %{
             account_in_register: :not_listed,
             earlier_invoices: :other_account,
             previous_account: @known,
             previous_account_on: ~D[2026-01-10]
           } = check!(scope, nip: "PL 526.025.02.74", account_number: "PL" <> @new)
  end

  test "the register is not asked about an account it cannot know", %{scope: scope} do
    register!("NIE")

    for {nip, account, status, answer} <- [
          {@not_registered, @known, :not_registered, :not_an_active_vat_payer},
          {@active, "DE89370400440532013000", :active, :not_a_polish_account},
          {@exempt, "DE89370400440532013000", :exempt, :not_a_polish_account}
        ] do
      assert %{
               vat_status: ^status,
               account_in_register: ^answer,
               earlier_invoices: :no_earlier_invoices
             } =
               check!(scope, nip: nip, account_number: account)
    end

    refute_received {:asked, _path, _date}
  end

  test "an exempt seller's account is confirmed when listed, and no warning when not", %{
    scope: scope
  } do
    register!("TAK")

    assert %{vat_status: :exempt, account_in_register: :listed} =
             check!(scope, nip: @exempt, account_number: @known)

    register!("NIE")

    assert %{vat_status: :exempt, account_in_register: :not_an_active_vat_payer} =
             check!(scope, nip: @exempt, account_number: @known)
  end

  test "one company takes only its part of the register's daily checks", %{scope: scope} do
    register!("TAK")
    for _check <- 1..200, do: check!(scope, nip: @active, account_number: @known)

    assert %{
             vat_status: :active,
             account_in_register: :daily_limit,
             earlier_invoices: :no_earlier_invoices
           } =
             check!(scope, nip: @active, account_number: @known)
  end

  test "a register that does not answer is no answer about the account", %{scope: scope} do
    Req.Test.stub(:nip_api, &Plug.Conn.send_resp(&1, 503, "down"))

    assert %{vat_status: :active, account_in_register: :unavailable} =
             check!(scope, nip: @active, account_number: @known)
  end

  test "mistyped numbers and an invoice without an account are refused", %{scope: scope} do
    no_account = invoice!(scope, ~D[2026-02-10], nil)
    invoice = invoice!(scope, ~D[2026-02-10], @known)

    foreign =
      scope
      |> invoice!(~D[2026-02-10], @known)
      |> Ash.Seed.update!(%{seller_nip: "SK" <> @active})

    for arguments <- [
          %{cost_invoice_id: no_account.id},
          %{cost_invoice_id: foreign.id},
          %{cost_invoice_id: invoice.id, account_number: @new},
          %{cost_invoice_id: invoice.id, nip: @exempt},
          %{nip: @active, account_number: "6910901014000007121981287"},
          %{nip: @active, account_number: "61109010140000071219812875"},
          %{nip: "5260250275", account_number: @known},
          %{nip: @active}
        ] do
      assert {:error, %Invalid{}} = Invoicing.check_payee(arguments, scope: scope)
    end
  end

  test "only those who see cost invoices may check, each in their own company", %{scope: scope} do
    register!("TAK")
    invoice = invoice!(scope, ~D[2026-02-10], @known)

    reader = scope.tenant |> user_in_org_fixture(%{role: :invoicing}) |> Scope.new!(scope.tenant)
    assert %{account_in_register: :listed} = check!(reader, cost_invoice_id: invoice.id)

    for role <- [:sales_invoicing, :employee] do
      member = scope.tenant |> user_in_org_fixture(%{role: role}) |> Scope.new!(scope.tenant)

      assert {:error, %Ash.Error.Forbidden{}} =
               Invoicing.check_payee(%{cost_invoice_id: invoice.id}, scope: member)
    end

    stranger = admin_fixture()
    other = Scope.new!(stranger, stranger.member.organization_id)

    assert {:error, %Invalid{}} =
             Invoicing.check_payee(%{cost_invoice_id: invoice.id}, scope: other)

    assert %{earlier_invoices: :no_earlier_invoices} =
             check!(other, nip: @active, account_number: @known)
  end

  defp check!(scope, arguments), do: Invoicing.check_payee!(Map.new(arguments), scope: scope)

  defp register!(answer) do
    test = self()

    Req.Test.stub(:nip_api, fn conn ->
      conn = Plug.Conn.fetch_query_params(conn)
      send(test, {:asked, conn.request_path, conn.query_params["date"]})

      Req.Test.json(conn, %{
        "result" => %{
          "accountAssigned" => answer,
          "requestDateTime" => "26-12-2026 12:34:00",
          "requestId" => "abc-123"
        }
      })
    end)
  end

  defp invoice!(scope, issue_date, account_number) do
    Ash.Seed.seed!(CostInvoice, %{
      organization_id: scope.tenant,
      seller: "Acme Sp. z o.o.",
      seller_nip: @active,
      invoice_identifier: "FV/#{System.unique_integer([:positive])}",
      sale_date: issue_date,
      issue_date: issue_date,
      amount: Money.new!(:PLN, "-100.00"),
      account_number: account_number,
      skip_invoicing: false
    })
  end

  defp transaction!(scope) do
    Ash.Seed.seed!(Transaction, %{
      bank_account_id: bank_account_fixture_for_organization!(scope.tenant).id,
      organization_id: scope.tenant,
      amount: Money.new!(:PLN, "-100.00"),
      creditor_name: "Acme Sp. z o.o.",
      booking_date: ~D[2026-01-16],
      value_date: ~D[2026-01-16]
    })
  end
end
