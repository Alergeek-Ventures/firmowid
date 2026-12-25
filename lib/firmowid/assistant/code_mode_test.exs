defmodule Firmowid.Assistant.CodeModeTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.AiTools
  alias Firmowid.Assistant.Automations
  alias Firmowid.Assistant.CodeMode
  alias Firmowid.Assistant.Operations
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.SalesInvoiceKsefSubmission
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Scope

  setup do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    %{owner: owner, scope: Scope.new!(owner, owner.member.organization_id)}
  end

  test "a script reads every page and only the user's own organization", %{
    owner: owner,
    scope: scope
  } do
    for _n <- 1..30, do: seed_transaction(owner)
    seed_transaction(admin_fixture(%{plan: :przedsiebiorca}))

    assert %{"result" => [30, 30]} =
             run(scope, """
             const rows = await tools.list_transaction_records({all: true});
             return [rows.length, new Set(rows.map(row => row.id)).size];
             """)
  end

  test "an employee's script has no operation on the company's money", %{scope: scope} do
    employee = user_fixture(%{organization_id: scope.tenant})
    employee_scope = Scope.new!(employee, scope.tenant)

    assert %{"error" => %{"message" => message}} =
             run(employee_scope, "return await tools.list_transaction_records({all: true})")

    assert message =~ "There is no operation"
  end

  test "a script can neither write nor filter by a field it is not shown", %{
    owner: owner,
    scope: scope
  } do
    transaction = seed_transaction(owner)

    assert %{"error" => %{"message" => message}} =
             run(scope, """
             return await tools.update_transaction_internal_note({id: "#{transaction.id}", input: {internal_note: "x"}})
             """)

    assert message =~ "There is no operation"

    assert %{"error" => %{"message" => message}} =
             run(
               scope,
               "return await tools.list_bank_accounts({filter: {gocardless_id: {eq: 'x'}}})"
             )

    assert message =~ "Cannot filter"
  end

  test "an automation reaches only the operations it declares, also when its user may call more",
       %{scope: scope} do
    assert [%{version: "1.0"} = honest, %{version: "1.1"} = greedy] = Automations.all()
    assert :list_salaries in Enum.map(Operations.available(scope), & &1.name)

    assert {:ok, %{"result" => %{"rows" => []}}} = Automations.run(honest, scope)

    assert {:error, %{"error" => %{"message" => message}}} = Automations.run(greedy, scope)
    assert message =~ "There is no operation"
  end

  test "a misplaced argument is refused instead of ignored", %{scope: scope} do
    assert %{"error" => %{"message" => message}} =
             run(scope, "return await tools.list_team_sessions({all: true, running_only: true})")

    assert message =~ "running_only"
  end

  test "a script that never ends is stopped", %{scope: scope} do
    assert %{"error" => %{"message" => _message}} = run(scope, "while (true) {}")
  end

  test "every operation only reads and can be described", %{scope: scope} do
    operations = Operations.available(scope)
    names = Enum.map(operations, & &1.name)

    assert names != []
    assert names -- AiTools.script() == []

    for operation <- operations do
      assert operation.action.type in [:read, :action]
      description = Operations.describe(operation)
      assert description =~ "returns: "
      refute description =~ ~r/pesel\??:/
      # A script reads lists; `describe/1` does not describe a single record.
      assert operation.get_by in [nil, []]
    end
  end

  # Ash checks these names only when the operation runs, so a removed attribute goes unnoticed.
  test "every field an operation returns exists", %{scope: scope} do
    missing =
      for operation <- Operations.available(scope),
          field <-
            missing_fields(
              operation.resource,
              List.wrap(operation.select) ++ List.wrap(operation.load)
            ),
          do: {operation.name, field}

    assert missing == []
  end

  # Without `load_strict?` AshAi returns every public field of a related record, not the listed ones.
  test "an operation only scripts read returns just the fields it names" do
    script_only = AiTools.script() -- AiTools.assistant()

    for domain <- Application.fetch_env!(:firmowid, :ash_domains),
        tool <- AshAi.Info.tools(domain),
        tool.name in script_only and Enum.any?(tool.load || [], &is_tuple/1) do
      assert tool.load_strict?, "#{tool.name} loads related records without load_strict?"
    end
  end

  test "a related record the action loads whole is cut down to the named fields", %{
    owner: owner,
    scope: scope
  } do
    email = to_string(owner.email)

    assert %{"result" => [%{"user" => %{"email" => ^email} = user}]} =
             run(scope, "return await tools.list_members({all: true})")

    assert Map.keys(user) == ["email"]
  end

  test "a script reads why KSeF rejected an invoice and its deleted correction", %{
    owner: owner,
    scope: scope
  } do
    invoice = InvoicingFixtures.seed_sales_invoice!(%{}, scope: scope)

    attempt = %{
      organization_id: scope.tenant,
      submitted_at: ~U[2026-12-22 10:00:00.000000Z],
      finished_at: ~U[2026-12-22 10:00:05.000000Z],
      outcome: :rejected,
      error_code: 450,
      error_details: ["Invalid NIP"]
    }

    Ash.Seed.seed!(SalesInvoiceKsefSubmission, Map.put(attempt, :sales_invoice_id, invoice.id))

    Ash.Seed.seed!(
      SalesInvoiceKsefSubmission,
      Map.put(attempt, :corrected_invoice_id, invoice.id)
    )

    code = """
    const [invoice] = await tools.list_sales_invoice_ksef_submissions({all: true, input: {ids: ["#{invoice.id}"]}});
    return [...invoice.ksef_submissions, ...invoice.deleted_correction_ksef_submissions]
      .map(attempt => [attempt.outcome, attempt.error_code, attempt.error_details]);
    """

    assert %{"result" => [["rejected", 450, ["Invalid NIP"]], ["rejected", 450, ["Invalid NIP"]]]} =
             run(scope, code)

    employee = user_fixture(%{organization_id: owner.member.organization_id})

    assert %{"error" => %{"message" => message}} =
             run(Scope.new!(employee, scope.tenant), code)

    assert message =~ "There is no operation"
  end

  defp seed_transaction(user) do
    Ash.Seed.seed!(Transaction, %{
      bank_account_id: bank_account_fixture!(user).id,
      organization_id: user.member.organization_id,
      amount: Money.new!(:PLN, -100),
      booking_date: ~D[2026-01-10],
      value_date: ~D[2026-01-10]
    })
  end

  defp missing_fields(resource, fields) do
    Enum.flat_map(fields, fn field ->
      {name, nested} = if is_tuple(field), do: field, else: {field, []}

      case Ash.Resource.Info.field(resource, name) do
        nil -> [{resource, name}]
        %{destination: destination} -> missing_fields(destination, nested)
        _value -> []
      end
    end)
  end

  defp run(scope, code) do
    {_tool, callback} =
      scope
      |> CodeMode.tools(%{})
      |> Enum.find(fn {tool, _callback} -> tool.name == "run_script" end)

    {:ok, outcome} = callback.(%{"title" => "Test", "code" => code}, %{})
    Jason.decode!(outcome)
  end
end
