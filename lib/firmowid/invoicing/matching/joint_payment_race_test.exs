defmodule Firmowid.Invoicing.Matching.JointPaymentRaceTest do
  @moduledoc """
  Checks that a group `Firmowid.Invoicing.Matching.JointPayment` found is looked for again under the
  lock: it is all of something, and one more of these may appear after the pass read them.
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
  alias Firmowid.Invoicing.CostInvoiceTransaction
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.Repo

  @timeout 10_000
  @transfer_inserted ["INSERT INTO \"transactions\""]
  @invoice_inserted ["INSERT INTO \"cost_invoices\""]

  setup do
    data =
      independently(fn ->
        owner = admin_fixture()
        tenant = owner.member.organization_id
        account_id = bank_account_fixture_for_organization!(tenant).id
        data = %{owner: owner, tenant: tenant, account_id: account_id}

        Map.merge(data, %{
          matcher: InvoiceMatching.matcher_scope(tenant),
          invoice: invoice!(tenant, Money.new!("PLN", "-900.00")),
          transfers: for(amount <- ["-600.00", "-300.00"], do: transfer!(data, amount))
        })
      end)

    on_exit(fn -> remove(data.owner) end)
    data
  end

  test "links the group when nothing it was found by changed", data do
    other = %{creditor_name: "Drukarnia", remittance_information_unstructured: "Druk"}

    person =
      paused(@transfer_inserted, fn ->
        under_lock(data, fn -> transfer!(data, "-50.00", other) end)
      end)

    assert links_after(person, data) == data.transfers |> Enum.map(& &1.id) |> Enum.sort()
  end

  test "leaves the group when another transfer for the invoice appears", data do
    person =
      paused(@transfer_inserted, fn -> under_lock(data, fn -> transfer!(data, "-100.00") end) end)

    assert links_after(person, data) == []
  end

  # The first is as surely paid by one transfer of the group. The other has no exchange rate, so nobody
  # knows whether one pays it.
  for {kind, currency, amount} <- [
        {"a rival", "PLN", "-300.00"},
        {"one that cannot be judged", "KZT", "-100.00"}
      ] do
    test "leaves the group when another invoice appears, #{kind}", data do
      money = Money.new!(unquote(currency), unquote(amount))

      person =
        paused(@invoice_inserted, fn ->
          under_lock(data, fn -> invoice!(data.tenant, money) end)
        end)

      with_log(fn -> assert links_after(person, data) == [] end)
    end
  end

  test "leaves the group when a part of its transfer is given back", data do
    transfer = independently(fn -> sales_group!(data) end)
    refund = %{refunded_transaction_id: transfer.id, remittance_information_unstructured: "Zwrot"}

    # It locks the transfer itself, through its foreign key.
    person =
      paused(@transfer_inserted, fn ->
        Repo.transaction(fn -> transfer!(data, "-31.00", refund) end)
      end)

    assert sales_links_after(person, data) == []
  end

  test "leaves the group when its payer comes to owe a refund of as much", data do
    transfer = independently(fn -> sales_group!(data) end)

    person =
      paused(@invoice_inserted, fn ->
        Repo.transaction(fn ->
          :ok = Invoicing.lock_for_linking(transfer.id, [], data.matcher)
          seller = %{seller: "Acme", seller_display_name: "Acme", invoice_type: :kor}
          invoice!(data.tenant, Money.new!("PLN", "369.00"), seller)
        end)
      end)

    assert sales_links_after(person, data) == []
  end

  # Holds the group's locks, so the pass has found the group by the time it waits for them.
  defp under_lock(%{invoice: invoice, transfers: transfers, matcher: matcher}, change) do
    Repo.transaction(fn ->
      ids = Enum.map(transfers, & &1.id)
      :ok = Invoicing.lock_for_linking(ids, [{:cost, invoice.id}], matcher)
      change.()
    end)
  end

  # Runs the pass until it waits for the locks, lets the other side finish, and returns what it linked.
  defp links_after(person, %{matcher: matcher}) do
    pass = blocked(fn -> InvoiceMatching.match_cost_invoices(matcher) end)
    assert {:ok, {:ok, _record}} = resume(person)
    assert Task.await(pass, @timeout) == :ok

    independently(fn ->
      [scope: matcher]
      |> CostInvoiceTransaction.read!()
      |> Enum.map(& &1.transaction_id)
      |> Enum.sort()
    end)
  end

  # A transfer for two invoices its title names.
  defp sales_group!(data) do
    numbers = ["1101/02/2027", "1102/02/2027"]

    for {net, number} <- Enum.zip([100, 200], numbers),
        do: sales_invoice!(data.tenant, net, number)

    transfer!(data, "369.00", %{
      debtor_name: "Acme",
      creditor_name: "Our Company",
      remittance_information_unstructured: Enum.join(numbers, ", ")
    })
  end

  defp sales_links_after(person, %{matcher: matcher}) do
    pass = blocked(fn -> InvoiceMatching.match_sales_invoices(matcher) end)
    assert {:ok, {:ok, _record}} = resume(person)
    assert Task.await(pass, @timeout) == :ok
    independently(fn -> SalesInvoiceTransaction.read!(scope: matcher) end)
  end

  defp invoice!(tenant, amount, attrs \\ %{}) do
    invoice = %{
      seller: "Acme Mobile Sp. z o.o.",
      seller_display_name: "Acme Mobile",
      invoice_identifier: "FV 7/02/2027",
      sale_date: ~D[2027-02-05],
      issue_date: ~D[2027-02-05],
      due_date: ~D[2027-02-05],
      amount: amount,
      organization_id: tenant
    }

    Ash.Seed.seed!(CostInvoice, Map.merge(invoice, attrs))
  end

  defp sales_invoice!(tenant, net, number) do
    Ash.Seed.seed!(SalesInvoice, %{
      invoice_number: number,
      buyer_type: :company,
      buyer_full_name: "Acme",
      seller_display_name: "Our Company",
      issue_date: ~D[2027-02-05],
      sale_date: ~D[2027-02-05],
      due_date: ~D[2027-02-19],
      payment_method: :transfer,
      currency: "PLN",
      organization_id: tenant,
      sales_invoice_items: [
        %{
          index: 0,
          name: "Usługa",
          quantity: Decimal.new(1),
          unit: "szt.",
          unit_price: Decimal.new(net),
          vat_rate: "23",
          organization_id: tenant
        }
      ]
    })
  end

  defp transfer!(data, amount, attrs \\ %{}) do
    unique = System.unique_integer([:positive])

    transfer = %{
      transaction_id: "TX-JOINT-RACE-#{unique}",
      internal_transaction_id: "INT-TX-JOINT-RACE-#{unique}",
      creditor_name: "Acme Mobile",
      debtor_name: "Our Company",
      amount: Money.new!("PLN", amount),
      booking_date: ~D[2027-02-10],
      value_date: ~D[2027-02-10],
      remittance_information_unstructured: "Rata, FV 7/02/2027",
      bank_account_id: data.account_id,
      organization_id: data.tenant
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
