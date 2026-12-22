defmodule Firmowid.Finances.GoCardless.ApiClientTest do
  use ExUnit.Case, async: true

  alias Firmowid.Finances.GoCardless.ApiClient

  @moduletag capture_log: true

  describe "get_available_institutions_for_country/1" do
    test "returns {:ok, list} on 200" do
      Req.Test.stub(:bank_data_institutions, fn conn ->
        Req.Test.json(conn, [%{"id" => "N26", "name" => "N26 Bank"}])
      end)

      assert {:ok, [%{"id" => "N26"}]} = ApiClient.get_available_institutions_for_country("PL")
    end

    test "returns {:error, :unauthorized} on 401" do
      Req.Test.stub(:bank_data_institutions, fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(
          401,
          Jason.encode!(%{summary: "Invalid token", detail: "expired", status_code: 401})
        )
      end)

      assert {:error, :unauthorized} = ApiClient.get_available_institutions_for_country("PL")
    end

    test "returns {:error, :rate_limited} on 429" do
      test_pid = self()

      Req.Test.stub(:bank_data_institutions, fn conn ->
        send(test_pid, :institutions_request)
        Plug.Conn.send_resp(conn, 429, "")
      end)

      assert {:error, :rate_limited} = ApiClient.get_available_institutions_for_country("PL")

      for _attempt <- 1..4 do
        assert_received :institutions_request
      end

      refute_received :institutions_request
    end
  end

  describe "get_requisition/1" do
    test "returns {:ok, map} on 200" do
      Req.Test.stub(:bank_data_requisition, fn conn ->
        Req.Test.json(conn, %{id: "req-1", status: "LN"})
      end)

      assert {:ok, %{"id" => "req-1", "status" => "LN"}} = ApiClient.get_requisition("req-1")
    end

    test "returns {:error, :not_found} on 404" do
      Req.Test.stub(:bank_data_requisition, fn conn ->
        Plug.Conn.send_resp(conn, 404, "")
      end)

      assert {:error, :not_found} = ApiClient.get_requisition("nonexistent")
    end

    test "returns {:error, :unauthorized} on 401" do
      Req.Test.stub(:bank_data_requisition, fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(
          401,
          Jason.encode!(%{summary: "Invalid token", detail: "expired", status_code: 401})
        )
      end)

      assert {:error, :unauthorized} = ApiClient.get_requisition("req-1")
    end
  end

  describe "get_access_expiry/1" do
    test "counts the agreement's days from the moment the owner accepted it" do
      stub_agreement(%{
        "accepted" => "2026-12-01T10:15:30.123456Z",
        "access_valid_for_days" => 90
      })

      assert {:ok, ~U[2027-03-01 10:15:30.123456Z]} = ApiClient.get_access_expiry("req-1")
    end

    test "returns no date for an agreement without an acceptance" do
      stub_agreement(%{"accepted" => nil, "access_valid_for_days" => 90})

      assert {:ok, nil} = ApiClient.get_access_expiry("req-1")
    end

    defp stub_agreement(agreement) do
      Req.Test.stub(:bank_data_requisition, fn conn ->
        case conn.request_path do
          "/api/v2/requisitions/req-1" -> Req.Test.json(conn, %{"agreement" => "agreement-1"})
          "/api/v2/agreements/enduser/agreement-1/" -> Req.Test.json(conn, agreement)
        end
      end)
    end
  end

  describe "get_booked_transactions_for_account/1" do
    test "reports when the bank allows the next fetch once the daily limit is used up" do
      Req.Test.stub(:bank_data_transactions, fn conn ->
        conn
        |> Plug.Conn.put_resp_header("http_x_ratelimit_account_success_remaining", "0")
        |> Plug.Conn.put_resp_header("http_x_ratelimit_account_success_reset", "3600")
        |> Req.Test.json(%{transactions: %{booked: [], pending: []}})
      end)

      assert {:ok, %{limited_until: limited_until}} =
               ApiClient.get_booked_transactions_for_account("acc-1")

      assert_in_delta DateTime.diff(limited_until, DateTime.utc_now()), 3600, 5
    end

    test "reports when the bank allows the next fetch after refusing one" do
      Req.Test.stub(:bank_data_transactions, fn conn ->
        conn
        |> Plug.Conn.put_status(429)
        |> Req.Test.json(%{
          summary: "Rate limit exceeded",
          detail: "The rate limit for this resource is 4/day. Please try again in 7200 seconds",
          status_code: 429
        })
      end)

      assert {:error, {:rate_limited, limited_until}} =
               ApiClient.get_booked_transactions_for_account("acc-1")

      assert_in_delta DateTime.diff(limited_until, DateTime.utc_now()), 7200, 5
    end

    test "returns {:ok, transactions} on 200" do
      Req.Test.stub(:bank_data_transactions, fn conn ->
        Req.Test.json(conn, %{
          transactions: %{
            booked: [%{transactionId: "1", transactionAmount: %{amount: "-10", currency: "PLN"}}],
            pending: []
          }
        })
      end)

      assert {:ok, %{booked: [%{"transactionId" => "1"}], limited_until: nil}} =
               ApiClient.get_booked_transactions_for_account("acc-1")
    end

    test "returns {:error, :expired_eua} on 401 with EUA message" do
      Req.Test.stub(:bank_data_transactions, fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(
          401,
          Jason.encode!(%{
            summary: "End User Agreement (EUA) abc123 has expired",
            detail: "EUA was valid for 90 days",
            status_code: 401
          })
        )
      end)

      assert {:error, :expired_eua} = ApiClient.get_booked_transactions_for_account("acc-1")
    end

    test "returns {:error, :unauthorized} on 401 without EUA message" do
      Req.Test.stub(:bank_data_transactions, fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(
          401,
          Jason.encode!(%{summary: "Invalid token", detail: "Token is invalid", status_code: 401})
        )
      end)

      assert {:error, :unauthorized} = ApiClient.get_booked_transactions_for_account("acc-1")
    end

    test "returns {:error, :forbidden} on 403" do
      Req.Test.stub(:bank_data_transactions, fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(403, Jason.encode!(%{summary: "Forbidden", status_code: 403}))
      end)

      assert {:error, :forbidden} = ApiClient.get_booked_transactions_for_account("acc-1")
    end

    test "returns {:error, :not_found} on 404" do
      Req.Test.stub(:bank_data_transactions, fn conn ->
        Plug.Conn.send_resp(conn, 404, "")
      end)

      assert {:error, :not_found} = ApiClient.get_booked_transactions_for_account("acc-1")
    end

    test "tells a suspended account from one still processing on 409" do
      for {summary, reason} <- [
            {"Account Suspended", :account_suspended},
            {"AccountProcessing", :account_processing},
            {"Account state does not support this operation", :conflict}
          ] do
        Req.Test.stub(:bank_data_transactions, fn conn ->
          conn
          |> Plug.Conn.put_resp_content_type("application/json")
          |> Plug.Conn.send_resp(409, Jason.encode!(%{summary: summary, status_code: 409}))
        end)

        assert {:error, ^reason} = ApiClient.get_booked_transactions_for_account("acc-1")
      end
    end

    test "returns {:error, :rate_limited} on 429" do
      test_pid = self()

      Req.Test.stub(:bank_data_transactions, fn conn ->
        send(test_pid, :transactions_request)
        Plug.Conn.send_resp(conn, 429, "")
      end)

      assert {:error, :rate_limited} = ApiClient.get_booked_transactions_for_account("acc-1")
      assert_received :transactions_request
      assert_received :transactions_request
      refute_received :transactions_request
    end

    test "returns {:error, :server_error} on 500" do
      Req.Test.stub(:bank_data_transactions, fn conn ->
        Plug.Conn.send_resp(conn, 500, "")
      end)

      assert {:error, :server_error} = ApiClient.get_booked_transactions_for_account("acc-1")
    end

    test "returns {:error, :server_error} on 503" do
      Req.Test.stub(:bank_data_transactions, fn conn ->
        Plug.Conn.send_resp(conn, 503, "")
      end)

      assert {:error, :server_error} = ApiClient.get_booked_transactions_for_account("acc-1")
    end
  end

  describe "get_institution/1" do
    test "returns {:ok, map} on 200" do
      Req.Test.stub(:bank_data_institution, fn conn ->
        Req.Test.json(conn, %{name: "N26 Bank", transaction_total_days: "90"})
      end)

      assert {:ok, %{"name" => "N26 Bank"}} = ApiClient.get_institution("N26")
    end

    test "returns {:error, :not_found} on 404" do
      Req.Test.stub(:bank_data_institution, fn conn ->
        Plug.Conn.send_resp(conn, 404, "")
      end)

      assert {:error, :not_found} = ApiClient.get_institution("NONEXISTENT")
    end
  end

  describe "get_account_status/1" do
    test "returns {:ok, map} on 200" do
      Req.Test.stub(:bank_data_account, fn conn ->
        Req.Test.json(conn, %{id: "acc-1", institution_id: "N26", status: "READY"})
      end)

      assert {:ok, %{"id" => "acc-1"}} = ApiClient.get_account_status("acc-1")
    end

    test "returns {:error, :unauthorized} on 401" do
      Req.Test.stub(:bank_data_account, fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(401, Jason.encode!(%{summary: "Invalid token", status_code: 401}))
      end)

      assert {:error, :unauthorized} = ApiClient.get_account_status("acc-1")
    end
  end

  describe "get_account_details/1" do
    test "returns {:ok, account_map} extracting nested account key on 200" do
      Req.Test.stub(:bank_data_requisition, fn conn ->
        Req.Test.json(conn, %{account: %{name: "Main", iban: "PL00", currency: "PLN"}})
      end)

      assert {:ok, %{"name" => "Main", "iban" => "PL00"}} = ApiClient.get_account_details("acc-1")
    end
  end
end
