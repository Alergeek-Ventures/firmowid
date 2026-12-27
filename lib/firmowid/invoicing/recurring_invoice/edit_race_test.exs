defmodule Firmowid.Invoicing.RecurringInvoice.EditRaceTest do
  @moduledoc "What a person does with an occurrence while its cycle changes it."

  # The race needs independent connections; sandboxed async tests can exhaust the pool.
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.Test.Support.LockRace

  alias Ecto.Adapters.SQL.Sandbox
  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.LocalDate
  alias Firmowid.Repo
  alias Firmowid.Scope

  test "an edit saved while the cycle changes is not overwritten" do
    {scope, cycle, occurrence} = committed_cycle()

    changing =
      paused(["expected_invoices", "ORDER BY", "FOR UPDATE"], fn ->
        Invoicing.update_recurring_invoice!(cycle, %{payment_days: 30}, scope: scope)
      end)

    editing =
      blocked(fn ->
        Invoicing.update_expected_invoice!(occurrence, %{payment_days: 7}, scope: scope)
      end)

    assert {:ok, _changed} = resume(changing)
    Task.await(editing, 10_000)

    edited = independently(fn -> Invoicing.get_expected_invoice!(occurrence.id, scope: scope) end)
    assert edited.payment_days == 7
    assert edited.edited_at
  end

  test "an invoice is made with what the forecast says after a change being saved" do
    {scope, cycle, occurrence} = committed_cycle()

    changing =
      paused(["expected_invoices", "ORDER BY", "FOR UPDATE"], fn ->
        Invoicing.update_recurring_invoice!(cycle, %{payment_days: 30}, scope: scope)
      end)

    drafting =
      blocked(fn ->
        Invoicing.create_invoice_draft_from_expected_invoice!(
          %{expected_invoice_id: occurrence.id},
          scope: scope
        )
      end)

    assert {:ok, _changed} = resume(changing)
    assert Task.await(drafting, 10_000).due_date == Date.add(LocalDate.today(), 30)
  end

  # Another connection sees only committed rows, so they are removed after the test.
  defp committed_cycle do
    {scope, _cycle, _occurrence} =
      committed =
      independently(fn ->
        owner = admin_fixture(%{plan: :mini})
        scope = Scope.new!(owner, owner.member.organization_id)

        scope.tenant
        |> Core.get_organization!(scope: scope)
        |> Ash.Seed.update!(%{address: "ul. Testowa 1, 00-001 Warszawa"})

        cycle = start!(scope)

        [occurrence | _] =
          Invoicing.list_expected_invoices!(%{open: true}, scope: scope, page: false)

        {scope, cycle, occurrence}
      end)

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        assert {:ok, :ok} =
                 Repo.transaction(fn ->
                   Core.destroy_user_in_transaction(with_session_claims(scope.actor))
                 end)
      end)
    end)

    committed
  end

  defp start!(scope) do
    today = LocalDate.today()

    input = %{
      buyer_type: :company,
      buyer_full_name: "Acme Sp. z o.o.",
      buyer_id: "5261040828",
      buyer_address: "ul. Polna 1, 00-001 Warszawa",
      seller_account_number: "61109010140000071219812874",
      sales_invoice_items: [
        %{name: "Care", quantity: 1, unit: "szt.", unit_price: "1000", vat_rate: "23"}
      ]
    }

    dates = %{ksef_invoice_kind: :vat, sale_date: today, due_date: today}
    invoice = Invoicing.draft_sales_invoice!(%{input: Map.merge(input, dates)}, scope: scope)

    Invoicing.start_recurring_invoice!(
      Map.merge(input, %{issue_date: today, payment_days: 14}),
      invoice.id,
      %{rhythm: :monthly, issue_day: today.day},
      scope: scope
    )
  end
end
