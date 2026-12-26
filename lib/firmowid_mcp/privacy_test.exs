defmodule FirmowidMcp.PrivacyTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Core.Pesel
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.LocalDate
  alias FirmowidMcp.Privacy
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
    assert {:error, "Nothing was done." <> _} = Privacy.validate_arguments(nil, note, %{})
  end

  test "a transfer never returns a personal number, also through the page cursor or an error" do
    user = user_fixture(%{role: :accountant, plan: :przedsiebiorca})

    account =
      bank_account_fixture_for_organization!(user.member.organization_id, %{
        gocardless_id: "privacy",
        name: "Bank 44051401458"
      })

    # The number of an invoice issued today: with this checksum it is the PESEL of a person born 100 years ago.
    today = Calendar.strftime(LocalDate.today(), "%y%m%d")
    number = 0..9 |> Enum.map(&"#{today}0001#{&1}") |> Enum.find(&Pesel.valid?/1)

    transaction =
      Ash.Seed.seed!(Transaction, %{
        organization_id: user.member.organization_id,
        bank_account_id: account.id,
        internal_transaction_id: "privacy-1",
        amount: Money.new!(:PLN, -100),
        booking_date: Date.utc_today(),
        value_date: Date.utc_today(),
        creditor_name: "Jan Kowalski 440514-01458",
        creditor_account: "PL61105000997603123456789012",
        remittance_information_unstructured: "/TI/P44051401458/OKR/26M11/SFP/PIT37 faktura #{number}"
      })

    conn =
      :post
      |> Plug.Test.conn("/", %{
        "jsonrpc" => "2.0",
        "id" => "transfers",
        "method" => "tools/call",
        "params" => %{
          "name" => "list_transactions",
          "arguments" => %{
            "input" => %{},
            "sort" => [%{"field" => "remittance_information_unstructured", "direction" => "asc"}]
          }
        }
      })
      |> put_req_header("mcp-protocol-version", "2025-03-26")
      |> Ash.PlugHelpers.set_actor(user)
      |> Ash.PlugHelpers.set_tenant(user.member.organization_id)
      |> Router.call(Router.init(tools: [:list_transactions], mcp_resources: []))

    assert %{"result" => %{"content" => [%{"text" => text} | _notice]}} =
             Jason.decode!(conn.resp_body)

    assert %{"end_keyset" => "[personal number hidden]", "results" => [result]} =
             Jason.decode!(text)

    assert result["id"] == transaction.id

    assert result["remittance_information_unstructured"] ==
             "/TI/P[personal number hidden]/OKR/26M11/SFP/PIT37 faktura #{number}"

    refute conn.resp_body =~ "44051401458"
    refute conn.resp_body =~ "440514-01458"

    error = %{
      "isError" => true,
      "content" => [%{"type" => "text", "text" => "note: 44051401458 is invalid"}]
    }

    assert %{"content" => [%{"text" => "note: [personal number hidden] is invalid"}]} =
             Privacy.result(error)
  end

  test "only a personal number is hidden, not the digits of a price, an ID or a link" do
    values = %{
      "unit_price" => "44051401458.00",
      "ids" => ["01a2b2d6-25ca-738c-85fb-a44051401458"],
      "url" => "/faktury/01A2B2D6-25CA-738C-85FB-A44051401458",
      "ksef_number" => "1234563218-20261209-A44051401458-00",
      "customer_number" => "PESEL 440514\u00A001458"
    }

    assert Privacy.result(%{"structuredContent" => values}) ==
             %{
               "structuredContent" => %{
                 values
                 | "customer_number" => "PESEL [personal number hidden]"
               }
             }
  end

  test "a PESEL stays hidden in a cursor, and a foreign company keeps its tax number" do
    cursor =
      Base.encode64(Jason.encode!(["PESEL 440514\n01458", "01a2b2d6-25ca-738c-85fb-8a667f19bdd6"]))

    assert Privacy.result(%{"structuredContent" => %{"end_keyset" => cursor}}) ==
             %{"structuredContent" => %{"end_keyset" => "[personal number hidden]"}}

    # An Italian company's VAT number can pass the PESEL test.
    for {country, kept?} <- [{"IT", true}, {"PL", false}] do
      buyer = %{"type" => "company", "country" => country, "tax_id" => "00222910101"}

      assert Privacy.result(%{"structuredContent" => buyer})["structuredContent"] == buyer ==
               kept?
    end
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
