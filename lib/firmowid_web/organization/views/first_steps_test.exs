defmodule FirmowidWeb.Organization.Views.FirstStepsTest do
  use FirmowidWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  setup %{conn: conn} do
    Cachex.clear!(:institutions)

    Req.Test.stub(:bank_data_institutions, fn conn ->
      Req.Test.json(conn, [
        %{
          id: "N26",
          name: "N26 Bank",
          logo: "https://example.test/n26.svg",
          transaction_total_days: 90
        }
      ])
    end)

    %{conn: log_in_user(conn, Firmowid.AccountsFixtures.admin_fixture())}
  end

  test "keeps the bank step usable when GoCardless cannot create the requisition", %{conn: conn} do
    Req.Test.stub(:bank_data_requisition, &Plug.Conn.send_resp(&1, 500, ""))

    {:ok, view, _html} = live(conn, ~p"/pierwsze-kroki?krok=bank")

    {rendered, _log} =
      ExUnit.CaptureLog.with_log(fn -> view |> element("#institution-N26") |> render_click() end)

    assert rendered =~ "Nie udało się połączyć konta bankowego. Spróbuj ponownie."
    assert has_element?(view, "#institution-N26")
  end

  test "a login cancelled at a bank listed twice offers the bank's other entry", %{conn: conn} do
    requisition_id = "0b6c0f6e-5d0e-4b1f-9a5c-3f1f6a9c1d12"

    Req.Test.stub(:bank_data_institutions, fn conn ->
      Req.Test.json(conn, [
        %{id: "MBANK_RETAIL_BREXPLPW", name: "mBank Retail", transaction_total_days: 90},
        %{id: "MBANK_CORPORATE_BREXPLPW", name: "mBank Corporate", transaction_total_days: 90}
      ])
    end)

    test = self()

    Req.Test.stub(:bank_data_requisition, fn conn ->
      if conn.request_path == "/api/v2/requisitions/" do
        send(test, {:return_url, conn.body_params["redirect"]})
        Req.Test.json(conn, %{"id" => requisition_id, "link" => "https://bank.example/login"})
      else
        Req.Test.json(conn, %{"id" => "agreement-1"})
      end
    end)

    {:ok, view, _html} = live(conn, ~p"/pierwsze-kroki?krok=bank")
    assert has_element?(view, "#institution-MBANK_CORPORATE_BREXPLPW", "mBank CompanyNet")
    refute has_element?(view, "#bank-other-entry")

    assert {:error, {:redirect, %{to: "https://bank.example/login"}}} =
             view |> element("#institution-MBANK_RETAIL_BREXPLPW") |> render_click()

    # GoCardless appends its answer to the address the view gave it.
    assert_received {:return_url, return_url}
    query = URI.encode_query(ref: requisition_id, error: "UserCancelledSession")

    {{:ok, view, _html}, _log} =
      ExUnit.CaptureLog.with_log(fn ->
        live(conn, URI.parse(return_url).path <> "?" <> query)
      end)

    assert has_element?(view, "#bank-other-entry[phx-value-id=MBANK_CORPORATE_BREXPLPW]")
  end
end
