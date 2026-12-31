defmodule Firmowid.Invoicing.Actions.AddCostInvoiceFromFileTest do
  @moduledoc """
  An AI client adds a cost invoice from a file it hands over by address, the way
  ChatGPT passes a file shared in a conversation to a top-level file argument.
  """

  use FirmowidWeb.ConnCase

  import ExUnit.CaptureLog, only: [capture_log: 1]
  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.Test.Support.OpenAIEnrichmentTestHelpers

  alias Firmowid.Blobs.Blob
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Repo
  alias FirmowidMcp.Router

  @pdf "%PDF-1.4 cost invoice from the conversation"

  test "takes the shared file from a top-level argument and links its invoice to the named transfer" do
    admin = admin_fixture()
    transaction = transfer!(admin)

    stub_openai_cost_invoice_extraction()

    Req.Test.stub(:cost_invoice_file, fn conn ->
      assert conn.host == "1.1.1.1"
      Plug.Conn.send_resp(conn, 200, @pdf)
    end)

    assert %{"tools" => [tool]} = call(admin, "tools/list", %{})
    assert tool["_meta"]["openai/fileParams"] == ["file"]
    assert tool["inputSchema"]["required"] == ["file"]
    assert tool["inputSchema"]["properties"]["file"]["required"] == ["download_url", "file_id"]

    assert Map.keys(tool["inputSchema"]["properties"]["input"]["properties"]) == [
             "replaces_file_id",
             "transaction_id"
           ]

    assert %{"isError" => false, "content" => [%{"text" => text}]} =
             call(admin, "tools/call", %{
               "name" => "add_cost_invoice_from_file",
               "arguments" => %{
                 "file" => file("https://1.1.1.1/file_1"),
                 "input" => %{"transaction_id" => transaction.id}
               }
             })

    assert %{"status" => "reading", "cost_invoice_id" => nil} = Jason.decode!(text)

    # Oban runs the read at once in tests.
    scope = InvoiceMatching.matcher_scope(admin.member.organization_id)

    assert [%{invoice_identifier: "FV/1/2026", transactions: [%{id: linked_id}]}] =
             Invoicing.list_cost_invoices!(%{}, load: [:transactions], scope: scope)

    assert linked_id == transaction.id
  end

  test "a better file takes the place of one that could not be read, and its transfer" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    transaction = transfer!(admin)
    stub_openai_cost_invoice_extraction()
    Req.Test.stub(:cost_invoice_file, &Plug.Conn.send_resp(&1, 200, @pdf))

    unread =
      Ash.Seed.seed!(Blob, %{
        organization_id: organization_id,
        blob_path: "#{organization_id}/blurred.pdf",
        blob_checksum: "blurred",
        original_filename: "blurred.pdf",
        processing_target: :cost_invoice,
        processing_state: :failed,
        processing_metadata: %{
          "error_code" => "invalid_document",
          "transaction_id" => transaction.id
        }
      })

    assert %{"isError" => false} =
             call(admin, "tools/call", %{
               "name" => "add_cost_invoice_from_file",
               "arguments" => %{
                 "file" => file("https://1.1.1.1/file_1"),
                 "input" => %{"replaces_file_id" => unread.id}
               }
             })

    scope = InvoiceMatching.matcher_scope(organization_id)

    assert [%{transactions: [%{id: linked_id}]}] =
             Invoicing.list_cost_invoices!(%{}, load: [:transactions], scope: scope)

    assert linked_id == transaction.id
    refute Repo.get(Blob, unread.id, skip_organization_id: true)
  end

  test "refuses a plain or internal address before reaching it" do
    admin = admin_fixture()

    Req.Test.stub(:cost_invoice_file, fn _conn -> flunk("the address must not be fetched") end)

    for url <- [
          "http://1.1.1.1/file_1",
          "https://169.254.169.254/latest",
          "https://localhost/file_1"
        ] do
      assert %{"isError" => true, "content" => [%{"text" => text}]} =
               call(admin, "tools/call", %{
                 "name" => "add_cost_invoice_from_file",
                 "arguments" => %{"file" => file(url), "input" => nil}
               })

      assert text =~ "public HTTPS address"
    end
  end

  test "answers when a download goes over its memory limit" do
    admin = admin_fixture()

    # The stub runs where the download does, so what it builds counts against the limit.
    Req.Test.stub(:cost_invoice_file, fn conn ->
      Plug.Conn.send_resp(conn, 200, inspect(length(Enum.to_list(1..10_000_000))))
    end)

    capture_log(fn ->
      assert %{"isError" => true, "content" => [%{"text" => text}]} =
               call(admin, "tools/call", %{
                 "name" => "add_cost_invoice_from_file",
                 "arguments" => %{"file" => file("https://1.1.1.1/file_1"), "input" => nil}
               })

      assert text =~ "Could not download the file"
    end)
  end

  defp transfer!(admin) do
    Ash.Seed.seed!(Transaction, %{
      transaction_id: "TX-FILE-1",
      internal_transaction_id: "INT-TX-FILE-1",
      creditor_name: "Supplier Sp. z o.o.",
      creditor_account: "PL02114020040000300201355387",
      debtor_name: "Firmowid Sp. z o.o.",
      debtor_account: "PL61109010140000071219812874",
      amount: Money.new!("PLN", Decimal.new("-100.00")),
      booking_date: ~D[2026-01-12],
      value_date: ~D[2026-01-12],
      remittance_information_unstructured: "Payment for invoice",
      bank_account_id: bank_account_fixture!(admin).id,
      skip_invoicing: false,
      organization_id: admin.member.organization_id
    })
  end

  defp file(download_url) do
    %{
      "download_url" => download_url,
      "file_id" => "file_1",
      "mime_type" => "application/pdf",
      "file_name" => "faktura.pdf"
    }
  end

  defp call(user, method, params) do
    conn =
      :post
      |> Plug.Test.conn("/", %{
        "jsonrpc" => "2.0",
        "id" => "file",
        "method" => method,
        "params" => params
      })
      |> Plug.Conn.put_req_header("mcp-protocol-version", "2025-06-18")
      |> Ash.PlugHelpers.set_actor(user)
      |> Ash.PlugHelpers.set_tenant(user.member.organization_id)
      |> Router.call(Router.init(tools: [:add_cost_invoice_from_file], mcp_resources: []))

    assert conn.status == 200, conn.resp_body
    Jason.decode!(conn.resp_body)["result"]
  end
end
