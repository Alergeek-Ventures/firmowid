defmodule Firmowid.Invoicing.Matching.OnlyOwedRaceTest do
  @moduledoc """
  Checks that a pair `Firmowid.Invoicing.Matching.OnlyOwed` found is judged again under the lock: it
  relies on more than the invoice and the transfer, and all of that may change after the pass read it.
  """

  # The races need independent connections; sandboxed async tests can exhaust the pool.
  use Firmowid.DataCase, async: false

  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.Test.Support.LockRace

  alias Ecto.Adapters.SQL.Sandbox
  alias Firmowid.Core
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.Repo

  @timeout 10_000
  @invoice_inserted ["INSERT INTO \"sales_invoices\""]
  @transfer_inserted ["INSERT INTO \"transactions\""]

  setup do
    data =
      independently(fn ->
        owner = admin_fixture()
        tenant = owner.member.organization_id
        account_id = bank_account_fixture_for_organization!(tenant).id

        %{
          owner: owner,
          tenant: tenant,
          account_id: account_id,
          matcher: InvoiceMatching.matcher_scope(tenant),
          invoice: invoice!(tenant),
          transfer: transfer!(tenant, account_id)
        }
      end)

    on_exit(fn -> remove(data.owner) end)
    data
  end

  test "links the pair when nothing changed", data do
    person =
      paused(@invoice_inserted, fn ->
        under_lock(data, fn -> invoice!(data.tenant, "Drukarnia") end)
      end)

    assert links_after(person, data) == [{data.invoice.id, data.transfer.id}]
  end

  test "leaves the pair when another document of the buyer appears", data do
    person =
      paused(@invoice_inserted, fn -> under_lock(data, fn -> invoice!(data.tenant) end) end)

    assert links_after(person, data) == []
  end

  test "leaves the pair when the invoice is corrected, also without a change of its amount",
       data do
    correction = %{ksef_invoice_kind: :kor, corrected_invoice_id: data.invoice.id}

    # It locks the invoice itself, through its foreign key.
    person =
      paused(@invoice_inserted, fn ->
        Repo.transaction(fn -> invoice!(data.tenant, "Acme", correction) end)
      end)

    assert links_after(person, data) == []
  end

  test "leaves the pair when the buyer comes to owe a refund of as much", data do
    person =
      paused(["INSERT INTO \"cost_invoices\""], fn ->
        under_lock(data, fn ->
          Ash.Seed.seed!(CostInvoice, %{
            invoice_identifier: "KOR/1",
            invoice_type: :kor,
            seller: "Acme",
            seller_display_name: "Acme",
            amount: Money.new!("PLN", "1230.00"),
            issue_date: ~D[2027-03-10],
            sale_date: ~D[2027-03-10],
            organization_id: data.tenant
          })
        end)
      end)

    assert links_after(person, data) == []
  end

  test "leaves the pair when a part of the transfer is given back", data do
    refund = %{amount: Money.new!("PLN", "-230.00"), refunded_transaction_id: data.transfer.id}

    # It locks the transfer itself, through its foreign key.
    person =
      paused(@transfer_inserted, fn ->
        Repo.transaction(fn -> transfer!(data.tenant, data.account_id, refund) end)
      end)

    assert links_after(person, data) == []
  end

  test "leaves the pair when another payment of the buyer appears", data do
    person =
      paused(@transfer_inserted, fn ->
        under_lock(data, fn -> transfer!(data.tenant, data.account_id) end)
      end)

    assert links_after(person, data) == []
  end

  test "leaves the pair when the bank changes the title to that of a refund", data do
    person =
      paused(["UPDATE \"transactions\""], fn ->
        under_lock(data, fn ->
          Ash.Seed.update!(data.transfer, %{remittance_information_unstructured: "Zwrot"})
        end)
      end)

    assert links_after(person, data) == []
  end

  test "leaves the pair when the bank says later that it was a currency exchange", data do
    person =
      paused(["UPDATE \"transactions\""], fn ->
        under_lock(data, fn ->
          Ash.Seed.update!(data.transfer, %{revolut_transaction_code: "EXCHANGE"})
        end)
      end)

    assert links_after(person, data) == []
  end

  test "leaves the pair when KSeF rejects the invoice, which is a draft again", data do
    person =
      paused(["UPDATE \"sales_invoices\""], fn ->
        under_lock(data, fn -> Ash.Seed.update!(data.invoice, %{invoice_number: nil}) end)
      end)

    assert links_after(person, data) == []
  end

  # Holds the pair's locks, so the pass has judged the pair by the time it waits for them.
  defp under_lock(%{invoice: invoice, transfer: transfer, matcher: matcher}, fun) do
    Repo.transaction(fn ->
      :ok = Invoicing.lock_for_linking(transfer.id, [{:sales, invoice.id}], matcher)
      fun.()
    end)
  end

  # Runs the pass until it waits for the locks, lets the other side finish, and returns the links.
  defp links_after(person, %{matcher: matcher}) do
    pass = blocked(fn -> InvoiceMatching.match_sales_invoices(matcher) end)
    assert {:ok, {:ok, _record}} = resume(person)
    assert Task.await(pass, @timeout) == :ok

    independently(fn ->
      for link <- SalesInvoiceTransaction.read!(scope: matcher),
          do: {link.sales_invoice_id, link.transaction_id}
    end)
  end

  defp invoice!(tenant, buyer \\ "Acme", attrs \\ %{}) do
    invoice = %{
      invoice_number: "#{System.unique_integer([:positive])}/03/2027",
      buyer_type: :company,
      buyer_full_name: buyer,
      seller_display_name: "Our Company",
      issue_date: ~D[2027-03-10],
      sale_date: ~D[2027-03-10],
      due_date: ~D[2027-03-24],
      payment_method: :transfer,
      currency: "PLN",
      organization_id: tenant,
      sales_invoice_items: [
        %{
          index: 0,
          name: "Usługa",
          quantity: Decimal.new(1),
          unit: "szt.",
          unit_price: Decimal.new(1000),
          vat_rate: "23",
          organization_id: tenant
        }
      ]
    }

    Ash.Seed.seed!(SalesInvoice, Map.merge(invoice, attrs))
  end

  # Two weeks after the issue and without a number, so the model alone leaves it.
  defp transfer!(tenant, account_id, attrs \\ %{}) do
    unique = System.unique_integer([:positive])

    transfer = %{
      transaction_id: "TX-OWED-RACE-#{unique}",
      internal_transaction_id: "INT-TX-OWED-RACE-#{unique}",
      debtor_name: "Acme",
      creditor_name: "Our Company",
      amount: Money.new!("PLN", "1230.00"),
      booking_date: ~D[2027-03-25],
      value_date: ~D[2027-03-25],
      remittance_information_unstructured: "Usługi",
      bank_account_id: account_id,
      organization_id: tenant
    }

    Ash.Seed.seed!(Transaction, Map.merge(transfer, attrs))
  end

  # The races write rows another connection can see, so they are removed after the test.
  defp remove(owner) do
    Sandbox.unboxed_run(Repo, fn ->
      with_log(fn ->
        organization =
          Core.get_organization!(owner.member.organization_id, authorize?: false)

        assert :ok = Core.destroy_organization(organization, actor: with_session_claims(owner))
        assert :ok = Core.destroy_user(owner, actor: with_session_claims(owner))
      end)
    end)
  end
end
