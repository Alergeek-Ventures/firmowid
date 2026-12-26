defmodule Firmowid.Invoicing.SalesInvoice.NumberRaceTest do
  @moduledoc """
  Documents of different kinds issued at the same moment cannot take the same number: the unique
  index of the database counts each kind apart, so only the issuance itself keeps them unique.
  """

  # The race needs independent connections; sandboxed async tests can exhaust the pool.
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.Test.Support.LockRace

  alias Ash.Error.Changes.InvalidAttribute
  alias Ash.Error.Changes.StaleRecord
  alias Ash.Error.Invalid
  alias Ecto.Adapters.SQL.Sandbox
  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.LocalDate
  alias Firmowid.Repo
  alias Firmowid.Scope

  test "one of the documents issued at once with one number is issued, whatever their kinds" do
    scope = committed_company()
    other_scope = committed_company()

    {draft, original} =
      independently(fn ->
        {Invoicing.draft_sales_invoice!(%{input: input(:advance)}, scope: scope), issue!(:vat, "1/2026", scope)}
      end)

    # Each way an invoice gets its number, against a VAT invoice issued at the same moment.
    for {number, numbering} <- [
          {"2/2026", &issue(:advance, &1, scope)},
          {"3/2026", &finalize(draft, &1, scope)},
          {"4/2026", &correct(original, &1, scope)}
        ] do
      # The VAT invoice is written and not committed yet, so nobody else sees its number.
      winner = paused([~s(INSERT INTO "sales_invoices")], fn -> issue(:vat, number, scope) end)
      loser = blocked(fn -> numbering.(number) end)

      # Another company neither waits nor minds the number.
      assert {:ok, %{invoice_number: ^number}} =
               independently(fn -> issue(:advance, number, other_scope) end)

      assert {:ok, {:ok, %{invoice_number: ^number, ksef_invoice_kind: :vat}}} = resume(winner)

      assert {:error, %Invalid{errors: [%InvalidAttribute{field: :invoice_number, message: message}]}} =
               Task.await(loser, 10_000)

      assert message == "the invoice number already exists for this organization"
    end
  end

  test "a late finalize of an issued draft does not deadlock with its correction" do
    scope = committed_company()

    {draft, issued} =
      independently(fn ->
        draft = Invoicing.draft_sales_invoice!(%{input: input(:vat)}, scope: scope)
        {:ok, issued} = finalize(draft, "1/2026", scope)
        {draft, issued}
      end)

    # The correction holds the issuance lock and has not referenced the invoice yet.
    correction = paused(["pg_advisory_xact_lock"], fn -> correct(issued, "2/2026", scope) end)
    stale = blocked(fn -> finalize(draft, "3/2026", scope) end)

    assert {:ok, {:ok, _correction}} = resume(correction)
    assert {:error, %Invalid{errors: [%StaleRecord{}]}} = Task.await(stale, 10_000)
  end

  defp issue(kind, number, scope),
    do: Invoicing.issue_sales_invoice(%{input: numbered(kind, number), outside_ksef: true}, scope: scope)

  defp issue!(kind, number, scope) do
    {:ok, invoice} = issue(kind, number, scope)
    invoice
  end

  defp finalize(draft, number, scope) do
    Invoicing.finalize_sales_invoice_draft(draft, %{invoice_number: number, outside_ksef: true}, scope: scope)
  end

  defp correct(original, number, scope) do
    Invoicing.correct_sales_invoice(
      %{
        original_invoice_id: original.id,
        invoice_number: number,
        due_date: LocalDate.today(),
        sales_invoice_items: [item("50")],
        outside_ksef: true
      },
      scope: scope
    )
  end

  defp numbered(kind, number), do: Map.put(input(kind), :invoice_number, number)

  defp input(kind) do
    today = LocalDate.today()

    %{
      ksef_invoice_kind: kind,
      invoice_type: :poland,
      currency: "PLN",
      sale_date: today,
      paid_on: today,
      payment_method: :card,
      buyer_type: :individual,
      buyer_given_name: "Anna",
      buyer_surname: "Nowak",
      buyer_address: "ul. Polna 1, 00-001 Warszawa",
      buyer_country: "PL",
      sales_invoice_items: [item("100")]
    }
  end

  defp item(price),
    do: %{index: 0, name: "Mug", quantity: Decimal.new(1), unit: "szt.", unit_price: Decimal.new(price), vat_rate: "23"}

  # Another connection sees only committed rows, so they are removed after the test.
  defp committed_company do
    scope =
      independently(fn ->
        owner = admin_fixture()
        scope = Scope.new!(owner, owner.member.organization_id)

        scope.tenant
        |> Core.get_organization!(scope: scope)
        |> Ash.Seed.update!(%{address: "ul. Testowa 1, 00-001 Warszawa"})

        scope
      end)

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        assert {:ok, :ok} =
                 Repo.transaction(fn ->
                   Core.destroy_user_in_transaction(with_session_claims(scope.actor))
                 end)
      end)
    end)

    scope
  end
end
