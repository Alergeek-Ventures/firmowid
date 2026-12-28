defmodule FirmowidMcp.Invoicing.PrivacyTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Delegations.Delegation
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias FirmowidMcp.Invoicing.Privacy
  alias FirmowidMcp.Router

  for selector <- [
        "buyer_pesel",
        "+buyer_pesel",
        "id,-buyer_pesel",
        "effective_buyer_pesel",
        "pesel",
        "reference_invoice.buyer_pesel",
        ["buyer_", "pesel"]
      ] do
    @tag selector: selector
    test "rejects PESEL sort selector #{inspect(selector)} in the decorated MCP transport", %{
      selector: selector
    } do
      assert_private_arguments(%{
        "limit" => 1,
        "sort" => [%{"field" => selector, "direction" => "asc"}]
      })
    end
  end

  test "rejects PESEL aggregate selectors in the decorated MCP transport" do
    assert_private_arguments(%{
      "result_type" => %{"aggregate" => "min", "field" => "buyer_pesel"}
    })
  end

  test "preserves sorting by a non-sensitive invoice field" do
    assert_private_arguments(
      %{"limit" => 1, "sort" => [%{"field" => "issue_date", "direction" => "asc"}]},
      false
    )
  end

  test "legacy batches redact invoice results even when a ping has the same id" do
    user = user_fixture(%{role: :invoicing, plan: :przedsiebiorca})

    invoice =
      Ash.Seed.seed!(SalesInvoice, %{
        organization_id: user.member.organization_id,
        issue_date: Date.utc_today(),
        sale_date: Date.utc_today(),
        due_date: Date.utc_today(),
        currency: "PLN",
        buyer_type: :individual,
        buyer_pesel: "44051401458"
      })

    # An individual abroad keeps their own country's personal number in the tax ID field.
    foreign =
      Ash.Seed.seed!(SalesInvoice, %{
        organization_id: user.member.organization_id,
        issue_date: Date.utc_today(),
        sale_date: Date.utc_today(),
        due_date: Date.utc_today(),
        currency: "EUR",
        buyer_type: :individual,
        buyer_country: "DE",
        buyer_id: "12345678911"
      })

    opts = Router.init(tools: [:get_sales_invoice], mcp_resources: [])

    for tool_id <- ["ping", "invoices"] do
      requests = [
        %{"jsonrpc" => "2.0", "id" => "ping", "method" => "ping"},
        %{
          "jsonrpc" => "2.0",
          "id" => tool_id,
          "method" => "tools/call",
          "params" => %{"name" => "get_sales_invoice", "arguments" => %{"id" => invoice.id}}
        }
      ]

      conn =
        :post
        |> Plug.Test.conn("/", %{"_json" => requests})
        |> put_req_header("mcp-protocol-version", "2025-03-26")
        |> Ash.PlugHelpers.set_actor(user)
        |> Ash.PlugHelpers.set_tenant(user.member.organization_id)
        |> Router.call(opts)

      assert conn.status == 200
      assert conn.resp_body =~ invoice.id
      refute conn.resp_body =~ "44051401458"
    end

    conn =
      :post
      |> Plug.Test.conn("/", %{
        "jsonrpc" => "2.0",
        "id" => "foreign",
        "method" => "tools/call",
        "params" => %{"name" => "get_sales_invoice", "arguments" => %{"id" => foreign.id}}
      })
      |> put_req_header("mcp-protocol-version", "2025-03-26")
      |> Ash.PlugHelpers.set_actor(user)
      |> Ash.PlugHelpers.set_tenant(user.member.organization_id)
      |> Router.call(opts)

    assert conn.resp_body =~ foreign.id
    refute conn.resp_body =~ "12345678911"

    conn =
      :post
      |> Plug.Test.conn("/", %{
        "jsonrpc" => "2.0",
        "id" => "list",
        "method" => "tools/call",
        "params" => %{"name" => "list_sales_invoices", "arguments" => %{"limit" => 10}}
      })
      |> put_req_header("mcp-protocol-version", "2025-03-26")
      |> Ash.PlugHelpers.set_actor(user)
      |> Ash.PlugHelpers.set_tenant(user.member.organization_id)
      |> Router.call(Router.init(tools: [:list_sales_invoices], mcp_resources: []))

    assert conn.resp_body =~ foreign.id
    refute conn.resp_body =~ "12345678911"
  end

  test "a cost invoice never returns a personal number, in the tax number or in a text" do
    user = user_fixture(%{role: :invoicing, plan: :przedsiebiorca})

    invoice =
      Ash.Seed.seed!(CostInvoice, %{
        organization_id: user.member.organization_id,
        issue_date: Date.utc_today(),
        amount: Money.new!(:PLN, -100),
        seller: "Jan Kowalski PESEL44051401458",
        seller_nip: "440514-01458",
        description: "Umowa, PESEL 44051401458, ١١١١١١١١١١١",
        items_list: [%{"name" => "Usługa (44051401458), zamówienie 99999999999", "quantity" => 1}]
      })

    conn =
      :post
      |> Plug.Test.conn("/", %{
        "jsonrpc" => "2.0",
        "id" => "cost",
        "method" => "tools/call",
        "params" => %{"name" => "get_cost_invoice", "arguments" => %{"id" => invoice.id}}
      })
      |> put_req_header("mcp-protocol-version", "2025-06-18")
      |> Ash.PlugHelpers.set_actor(user)
      |> Ash.PlugHelpers.set_tenant(user.member.organization_id)
      |> Router.call(Router.init(tools: [:get_cost_invoice], mcp_resources: []))

    assert conn.resp_body =~ "zamówienie 99999999999"
    refute conn.resp_body =~ "44051401458"
    refute conn.resp_body =~ "440514-01458"

    # Sent back in a write, the placeholder would erase the number in the stored text.
    note = %{"input" => %{"internal_note" => "Umowa [personal number hidden], opłacona"}}
    assert {:error, "Nothing was saved." <> _} = Privacy.validate_arguments(nil, note, %{})
  end

  test "the business trip a transfer may pay never returns a personal number written in its title" do
    admin = admin_fixture(%{plan: :przedsiebiorca})
    organization_id = admin.member.organization_id

    transfer =
      Ash.Seed.seed!(Transaction, %{
        organization_id: organization_id,
        bank_account_id: bank_account_fixture!(admin).id,
        amount: Money.new!(:PLN, -100),
        booking_date: ~D[2026-01-10],
        value_date: ~D[2026-01-10]
      })

    trip =
      Ash.Seed.seed!(Delegation, %{
        organization_id: organization_id,
        member_id: admin.member.id,
        status: :in_progress,
        advance_amount: Money.new!(:PLN, 100),
        title: "Wyjazd Jana Kowalskiego, PESEL 44051401458",
        billing_month: ~D[2026-01-01],
        command_date: ~D[2026-01-05],
        destination: "Kraków",
        transport_types: [:railway],
        purpose: "Spotkanie z klientem",
        expected_cost: Money.new!(:PLN, 500),
        start_date: ~D[2026-01-12],
        end_date: ~D[2026-01-13],
        reference: "TRIP-1"
      })

    conn =
      :post
      |> Plug.Test.conn("/", %{
        "jsonrpc" => "2.0",
        "id" => "trip",
        "method" => "tools/call",
        "params" => %{
          "name" => "suggest_transaction_delegations",
          "arguments" => %{"input" => %{"transaction_id" => transfer.id}}
        }
      })
      |> put_req_header("mcp-protocol-version", "2025-06-18")
      |> Ash.PlugHelpers.set_actor(admin)
      |> Ash.PlugHelpers.set_tenant(organization_id)
      |> Router.call(Router.init(tools: [:suggest_transaction_delegations], mcp_resources: []))

    assert conn.resp_body =~ trip.id
    assert conn.resp_body =~ "Wyjazd Jana Kowalskiego, PESEL [personal number hidden]"
    refute conn.resp_body =~ "44051401458"
  end

  test "get_sales_invoice never returns the token of the invoice's public link" do
    user = user_fixture(%{role: :invoicing, plan: :przedsiebiorca})
    token = "share-#{System.unique_integer([:positive])}"

    invoice =
      Ash.Seed.seed!(SalesInvoice, %{
        organization_id: user.member.organization_id,
        issue_date: Date.utc_today(),
        sale_date: Date.utc_today(),
        due_date: Date.utc_today(),
        currency: "PLN",
        buyer_type: :company,
        share_token: token
      })

    conn =
      :post
      |> Plug.Test.conn("/", %{
        "jsonrpc" => "2.0",
        "id" => "share",
        "method" => "tools/call",
        "params" => %{"name" => "get_sales_invoice", "arguments" => %{"id" => invoice.id}}
      })
      |> put_req_header("mcp-protocol-version", "2025-03-26")
      |> Ash.PlugHelpers.set_actor(user)
      |> Ash.PlugHelpers.set_tenant(user.member.organization_id)
      |> Router.call(Router.init(tools: [:get_sales_invoice], mcp_resources: []))

    # The invoice itself is also its effective snapshot, a nested record in the result.
    assert conn.resp_body =~ invoice.id
    refute conn.resp_body =~ token
    refute conn.resp_body =~ "share_token"
  end

  defp assert_private_arguments(arguments, error? \\ true) do
    user = user_fixture(%{role: :invoicing, plan: :przedsiebiorca})

    {:ok, token, claims} =
      AshAuthentication.Oauth2Server.Jwt.mint(Firmowid.Oauth2Server,
        sub: user.id,
        client_id: Ash.UUIDv7.generate(),
        scope: "mcp"
      )

    FirmowidMcp.Utilities.AccessToken.store!(token, user)

    Ash.Seed.seed!(SalesInvoice, %{
      organization_id: user.member.organization_id,
      issue_date: Date.utc_today(),
      sale_date: Date.utc_today(),
      due_date: Date.utc_today(),
      currency: "PLN",
      buyer_type: :individual,
      buyer_pesel: "44051401458"
    })

    opts = Router.init(tools: [:list_sales_invoices], mcp_resources: [])

    response =
      :post
      |> Plug.Test.conn("/", %{
        "jsonrpc" => "2.0",
        "id" => "privacy",
        "method" => "tools/call",
        "params" => %{
          "_meta" => %{
            "io.modelcontextprotocol/protocolVersion" => "2026-07-28",
            "io.modelcontextprotocol/clientCapabilities" => %{},
            "io.modelcontextprotocol/clientInfo" => %{"name" => "privacy-test", "version" => "1"}
          },
          "name" => "list_sales_invoices",
          "arguments" => arguments
        }
      })
      |> Plug.Conn.put_req_header("mcp-protocol-version", "2026-07-28")
      |> Plug.Conn.put_req_header("mcp-method", "tools/call")
      |> Plug.Conn.put_req_header("mcp-name", "list_sales_invoices")
      |> Plug.Conn.assign(:oauth_claims, claims)
      |> Ash.PlugHelpers.set_actor(user)
      |> FirmowidMcp.Utilities.Authenticate.call([])
      |> Router.call(opts)

    assert response.status == 200, response.resp_body
    result = Jason.decode!(response.resp_body)["result"]
    refute response.resp_body =~ "44051401458", inspect(result)

    for key <- ["start_keyset", "end_keyset"],
        cursor = get_in(result, ["structuredContent", key]),
        is_binary(cursor) do
      refute Base.decode64!(cursor) =~ "44051401458"
    end

    assert result["isError"] == error?, inspect(result)
  end
end
