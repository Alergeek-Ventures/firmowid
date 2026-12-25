defmodule Firmowid.Assistant.ProFormaToolsTest do
  @moduledoc "The pro forma tools shared by the assistant, MCP and the public API."
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures

  alias Firmowid.AiTools
  alias Firmowid.Assistant.ToolPolicy
  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  @reads ~w(list_pro_formas get_pro_forma)a
  @writes ~w(preview_pro_forma issue_pro_forma create_invoice_draft_from_pro_forma)a

  setup do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{address: "ul. Testowa 1, 00-001 Warszawa"})

    %{scope: scope}
  end

  test "a pro forma is issued, read and turned into one invoice draft", %{scope: scope} do
    today = LocalDate.today()
    number = "PF/1/#{today.year}"

    assert {:ok, %{"id" => id, "number" => ^number}} = issue(scope, %{})
    assert {:ok, %{"results" => [%{"id" => ^id} = listed]}} = run(scope, :list_pro_formas, %{})
    refute is_map_key(listed, "sales_invoice_id")

    assert {:ok, %{"totals" => %{"net_value" => net}, "items" => [%{"name" => "Consulting"}]}} =
             run(scope, :get_pro_forma, %{"id" => id})

    assert Decimal.equal?(net, 1000)
    # It is no sale.
    assert Invoicing.list_sales_invoices!(%{}, scope: scope, page: false) == []

    draft = %{
      "input" => %{"pro_forma_id" => id, "sale_date" => Date.to_iso8601(Date.add(today, -2))}
    }

    assert {:ok,
            %{
              "id" => invoice_id,
              "amount" => _,
              "sales_invoice_items" => [%{"gross_value" => gross}]
            }} =
             run(scope, :create_invoice_draft_from_pro_forma, draft)

    assert Decimal.equal?(gross, 1230)

    invoice =
      Invoicing.get_sales_invoice!(invoice_id,
        scope: scope,
        load: [:amount, :sales_invoice_items]
      )

    assert invoice.invoice_number == nil
    assert invoice.ksef_invoice_kind == :vat
    assert invoice.sale_date == Date.add(today, -2)
    assert invoice.due_date == Date.add(today, 14)
    assert invoice.internal_note == "Agreed by phone"
    assert Money.equal?(invoice.amount, Money.new(:PLN, "1230.00"))
    assert Invoicing.get_pro_forma!(id, scope: scope).sales_invoice_id == invoice_id

    # A second invoice is refused and leaves no draft behind; deleting the draft allows another.
    assert {:error, reason} = run(scope, :create_invoice_draft_from_pro_forma, draft)
    assert inspect(reason) =~ "already created"
    assert [_one] = Invoicing.list_sales_invoices!(%{}, scope: scope, page: false)

    assert {:ok, _deleted} = run(scope, :delete_sales_invoice_draft, %{"id" => invoice_id})
    assert {:ok, _draft} = run(scope, :create_invoice_draft_from_pro_forma, draft)
  end

  test "a taken number and incomplete data are refused", %{scope: scope} do
    assert {:ok, %{"number" => "PF/7/2026"}} = issue(scope, %{"number" => "PF/7/2026"})
    assert {:error, _taken} = issue(scope, %{"number" => "PF/7/2026"})
    assert {:error, _incomplete} = issue(scope, %{"buyer_address" => nil})
    assert [_one] = Invoicing.list_pro_formas!(scope: scope)
  end

  test "only who may issue invoices gets the writes, and employees see no pro formas", %{
    scope: scope
  } do
    {:ok, %{"id" => id}} = issue(scope, %{})

    for {role, expected} <- [
          employee: [],
          invoicing: @reads,
          sales_invoicing: @reads ++ @writes,
          accountant: @reads ++ @writes
        ] do
      member = scope.tenant |> user_in_org_fixture(%{role: role}) |> Scope.new!(scope.tenant)

      names =
        member
        |> exposed(AiTools.assistant() ++ AiTools.api())
        |> Enum.map(& &1.name)
        |> Enum.uniq()

      assert Enum.filter(@reads ++ @writes, &(&1 in names)) == expected,
             "#{role} sees other tools"
    end

    # Policies refuse the actions too, whatever tools an interface lists.
    reader = scope.tenant |> user_in_org_fixture(%{role: :invoicing}) |> Scope.new!(scope.tenant)

    assert {:error, _forbidden} =
             Invoicing.issue_pro_forma_from_input(%{pro_forma: data(%{})}, scope: reader)

    assert {:error, _forbidden} =
             Invoicing.create_invoice_draft_from_pro_forma(
               %{pro_forma_id: id, sale_date: LocalDate.today()},
               scope: reader
             )
  end

  test "another company's pro forma is out of reach", %{scope: scope} do
    {:ok, %{"id" => id}} = issue(scope, %{})
    stranger = admin_fixture()
    other = Scope.new!(stranger, stranger.member.organization_id)

    assert {:ok, %{"results" => []}} = run(other, :list_pro_formas, %{})
    assert {:error, _missing} = run(other, :get_pro_forma, %{"id" => id})

    assert {:error, _missing} =
             run(other, :create_invoice_draft_from_pro_forma, %{
               "input" => %{
                 "pro_forma_id" => id,
                 "sale_date" => Date.to_iso8601(LocalDate.today())
               }
             })
  end

  test "only the API issues without a confirmation, and MCP refuses a private person", %{
    scope: scope
  } do
    refute :issue_pro_forma in (AiTools.mcp() ++ AiTools.assistant() ++ AiTools.script())
    assert :issue_pro_forma in AiTools.company_api()

    person = %{
      "buyer_type" => "individual",
      "buyer_id" => nil,
      "buyer_given_name" => "Anna",
      "buyer_surname" => "Nowak"
    }

    arguments = %{"input" => %{"pro_forma" => data(person)}}

    assert {:ok, _preview} = run(scope, :preview_pro_forma, arguments)

    assert {:error, _business_only} =
             run(scope, :preview_pro_forma, arguments, FirmowidMcp.Invoicing.action_context())

    # Neither can a private person's pro forma issued in the app become an invoice draft over MCP.
    {:ok, %{"id" => id}} = issue(scope, person)

    assert {:error, _business_only} =
             run(
               scope,
               :create_invoice_draft_from_pro_forma,
               %{
                 "input" => %{
                   "pro_forma_id" => id,
                   "sale_date" => Date.to_iso8601(LocalDate.today())
                 }
               },
               FirmowidMcp.Invoicing.action_context()
             )
  end

  test "every tool says that a pro forma is not an invoice", %{scope: scope} do
    for tool <- exposed(scope, @reads ++ @writes) do
      assert tool.description =~ "not an invoice"
      assert tool.description =~ "never goes to KSeF and counts towards neither sales nor taxes"
    end

    assert ToolPolicy.approve(
             %{name: "create_invoice_draft_from_pro_forma"},
             ToolPolicy.tools(scope)
           ) == :ask
  end

  defp issue(scope, changes), do: run(scope, :issue_pro_forma, %{"input" => %{"pro_forma" => data(changes)}})

  defp run(scope, name, arguments, context \\ %{}) do
    [tool] = exposed(scope, [name])

    with {:ok, result, _raw} <-
           AshAi.Tools.execute(tool, arguments, %{
             actor: scope.actor,
             tenant: scope.tenant,
             context: context
           }),
         do: {:ok, Jason.decode!(result)}
  end

  defp exposed(scope, names),
    do: AshAi.exposed_tools(otp_app: :firmowid, tools: names, actor: scope.actor, tenant: scope.tenant)

  defp data(changes) do
    Map.merge(
      %{
        "buyer_type" => "company",
        "buyer_full_name" => "Acme Sp. z o.o.",
        "buyer_id" => "5261040828",
        "buyer_address" => "ul. Polna 1, 00-001 Warszawa",
        "due_date" => LocalDate.today() |> Date.add(14) |> Date.to_iso8601(),
        "payment_method" => "transfer",
        "seller_account_number" => "61109010140000071219812874",
        "internal_note" => "Agreed by phone",
        "sales_invoice_items" => [
          %{
            "name" => "Consulting",
            "quantity" => "10",
            "unit" => "godz.",
            "unit_price" => "100",
            "vat_rate" => "23"
          }
        ]
      },
      changes
    )
  end
end
