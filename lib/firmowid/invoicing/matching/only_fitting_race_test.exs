defmodule Firmowid.Invoicing.Matching.OnlyFittingRaceTest do
  @moduledoc """
  Checks that a pair `Firmowid.Invoicing.Matching.OnlyFitting` found is judged again under the lock:
  what it relies on may change after the pass read it.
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
  alias Firmowid.Repo

  @timeout 10_000

  setup do
    data =
      independently(fn ->
        owner = admin_fixture()
        tenant = owner.member.organization_id
        account_id = bank_account_fixture_for_organization!(tenant).id

        %{
          owner: owner,
          tenant: tenant,
          matcher: InvoiceMatching.matcher_scope(tenant),
          invoice: invoice!(tenant, %{ksef_number: "KSEF-FIT", seller_nip: "1234563218"}),
          payment: payment!(tenant, account_id)
        }
      end)

    on_exit(fn -> remove(data.owner) end)
    data
  end

  test "links the pair when nothing about it changed", data do
    unrelated = %{seller: "Drukarnia", seller_display_name: "Drukarnia"}
    assert links_after(unrelated, data) == [{data.invoice.id, data.payment.id}]
  end

  test "leaves the pair when a correction changes the amount", data do
    correction = %{
      original_invoice_ksef_number: data.invoice.ksef_number,
      invoice_type: :kor,
      amount: Money.new!("PLN", "10.00")
    }

    assert links_after(correction, data) == []
  end

  test "leaves the pair when another seller's invoice gives the account that was paid", data do
    another = %{
      seller: "Drukarnia",
      seller_display_name: "Drukarnia",
      seller_nip: "5260250274",
      account_number: "61109010140000071219812874"
    }

    assert links_after(another, data) == []
  end

  # Another connection holds the pair's locks and adds an invoice, so the pass has judged the pair by
  # the time it waits for them. Returns the links the pass made then.
  defp links_after(added, %{invoice: invoice, payment: payment, matcher: matcher} = data) do
    import =
      paused(["INSERT INTO \"cost_invoices\""], fn ->
        Repo.transaction(fn ->
          :ok = Invoicing.lock_for_linking(payment.id, [{:cost, invoice.id}], matcher)
          invoice!(data.tenant, added)
        end)
      end)

    pass = blocked(fn -> InvoiceMatching.match_cost_invoices(matcher) end)
    assert {:ok, {:ok, _record}} = resume(import)
    assert Task.await(pass, @timeout) == :ok

    independently(fn ->
      for link <- CostInvoiceTransaction.read!(scope: matcher),
          do: {link.cost_invoice_id, link.transaction_id}
    end)
  end

  # Due weeks after the payment, so the model alone leaves it.
  defp invoice!(tenant, attrs) do
    invoice = %{
      seller: "Globex Cloud Inc.",
      seller_display_name: "Globex Cloud",
      invoice_identifier: "CI-#{System.unique_integer([:positive])}",
      sale_date: ~D[2027-03-10],
      issue_date: ~D[2027-03-10],
      due_date: ~D[2027-03-30],
      amount: Money.new!("PLN", "-100.00"),
      inserted_at: DateTime.shift(DateTime.utc_now(), day: -2),
      organization_id: tenant
    }

    Ash.Seed.seed!(CostInvoice, Map.merge(invoice, attrs))
  end

  defp payment!(tenant, account_id) do
    unique = System.unique_integer([:positive])

    Ash.Seed.seed!(Transaction, %{
      transaction_id: "TX-FIT-RACE-#{unique}",
      internal_transaction_id: "INT-TX-FIT-RACE-#{unique}",
      creditor_name: "GLOBEX CLOUD WARSAW",
      creditor_account: "PL61109010140000071219812874",
      debtor_name: "Our Company",
      amount: Money.new!("PLN", "-100.00"),
      booking_date: ~D[2027-03-12],
      value_date: ~D[2027-03-12],
      remittance_information_unstructured: "Card 1234",
      bank_account_id: account_id,
      inserted_at: DateTime.shift(DateTime.utc_now(), day: -2),
      organization_id: tenant
    })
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
