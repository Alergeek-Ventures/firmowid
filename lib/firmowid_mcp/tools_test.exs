defmodule FirmowidMcp.ToolsTest do
  @moduledoc """
  The tools an MCP client sees follow the billing plan: a Free plan company uses the
  tools its plan includes, and a tool only a paid plan adds is not listed nor callable.
  They also follow the member's role.
  """

  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures

  alias Firmowid.AiTools
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias FirmowidMcp.Router

  @skipping ~w(list_inbox_overdue_costs skip_overdue_costs restore_skipped_costs skip_cost_invoice restore_cost_invoice)a

  test "a Free plan company uses the tools of its plan and does not see the paid ones" do
    user = user_fixture(%{role: :invoicing})

    assert %{"isError" => false} = call(user, "tools/call")
    assert %{"tools" => [%{"name" => "list_sales_invoices"}]} = call(user, "tools/list")
  end

  test "a tool only a paid plan includes is unknown to the Free plan" do
    user = user_fixture()

    assert %{"code" => -32_602, "message" => "Tool not found: create_leave_request"} =
             call(user, "tools/call", "create_leave_request")
  end

  test "a paid plan company sees the tools of its paid features" do
    user = user_fixture(%{plan: :przedsiebiorca})

    assert %{"tools" => tools} = call(user, "tools/list")
    assert "create_leave_request" in Enum.map(tools, & &1["name"])
  end

  test "someone who only issues invoices sees the sales invoice tools but no payments or costs" do
    user = user_fixture(%{role: :sales_invoicing, plan: :przedsiebiorca})

    assert %{"tools" => tools} =
             call(user, "tools/list", nil, [
               :list_sales_invoices,
               :create_sales_invoice_draft,
               :list_transactions,
               :list_cost_invoices,
               :suggest_sales_invoice_transactions,
               :calculate_late_payment_interest
             ])

    names = Enum.map(tools, & &1["name"])

    assert "list_sales_invoices" in names
    assert "create_sales_invoice_draft" in names

    for hidden <- [
          "list_transactions",
          "list_cost_invoices",
          "suggest_sales_invoice_transactions",
          "calculate_late_payment_interest"
        ] do
      refute hidden in names
    end
  end

  test "an accountant skips a cost paid in cash and restores it, and lower roles do not see the tools" do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    organization_id = owner.member.organization_id
    accountant = user_in_org_fixture(organization_id, %{role: :accountant})

    invoice =
      Ash.Seed.seed!(CostInvoice, %{
        organization_id: organization_id,
        invoice_identifier: "FV/1",
        issue_date: ~D[2026-01-05],
        due_date: ~D[2026-01-15],
        payment_method: :bank_transfer,
        seller_display_name: "Acme Sp. z o.o.",
        amount: Money.new!(:PLN, -100)
      })

    skipped? = fn ->
      Invoicing.get_cost_invoice!(invoice.id, actor: owner, tenant: organization_id).skip_invoicing
    end

    assert %{"isError" => false} =
             result = call(accountant, "tools/call", "list_inbox_overdue_costs", AiTools.mcp())

    assert [%{"number" => "FV/1", "ref" => ref}] = listed(result)

    skip = %{"input" => %{"refs" => [ref], "explanation" => "Faktura zapłacona gotówką."}}

    assert %{"isError" => false} =
             call(accountant, "tools/call", "skip_overdue_costs", AiTools.mcp(), skip)

    assert skipped?.()

    restore = %{"input" => %{"refs" => [ref]}}

    assert %{"isError" => false} =
             call(accountant, "tools/call", "restore_skipped_costs", AiTools.mcp(), restore)

    refute skipped?.()

    for role <- [:employee, :invoicing, :sales_invoicing] do
      member = user_in_org_fixture(organization_id, %{role: role})
      assert %{"tools" => tools} = call(member, "tools/list", nil, AiTools.mcp())
      names = Enum.map(tools, & &1["name"])
      assert [] == Enum.filter(@skipping, &(to_string(&1) in names)), "#{role} may skip costs"
    end
  end

  # The answer about payments also says that no bank is connected.
  defp listed(%{"content" => [%{"text" => text} | _bank_data_notice]}), do: Jason.decode!(text)

  defp call(
         user,
         method,
         tool \\ "list_sales_invoices",
         tools \\ [:list_sales_invoices, :create_leave_request],
         arguments \\ %{}
       ) do
    params =
      if method == "tools/call",
        do: %{"name" => tool, "arguments" => arguments},
        else: %{}

    conn =
      :post
      |> Plug.Test.conn("/", %{
        "jsonrpc" => "2.0",
        "id" => "tools",
        "method" => method,
        "params" => params
      })
      |> put_req_header("mcp-protocol-version", "2025-03-26")
      |> Ash.PlugHelpers.set_actor(user)
      |> Ash.PlugHelpers.set_tenant(user.member.organization_id)
      |> Router.call(Router.init(tools: tools, mcp_resources: []))

    assert conn.status == 200, conn.resp_body
    response = Jason.decode!(conn.resp_body)
    response["result"] || response["error"]
  end
end
