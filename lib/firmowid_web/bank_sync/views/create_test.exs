# credo:disable-for-this-file ExDNA.Credo
# This setup/assertion pattern is intentionally duplicated across feature-level
# integration tests; deduplicating would require shared test helper APIs and
# broader test-structure changes.
defmodule FirmowidWeb.BankSync.Views.CreateTest do
  @moduledoc """
  Tests for the bank connection creation LiveView.

  The owner's return from GoCardless starts the check_status trigger; Oban runs
  it inline in tests, against the stubbed GoCardless API.
  """
  use FirmowidWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Firmowid.Finances
  alias Firmowid.Finances.Requisition

  # The bank list is cached, and tests stub different lists.
  setup do
    Cachex.clear!(:institutions)
    :ok
  end

  describe "handle_params with ref" do
    setup %{conn: conn} do
      user = Firmowid.AccountsFixtures.admin_fixture()

      # Stub institutions API for mount
      Req.Test.stub(:bank_data_institutions, fn conn ->
        Req.Test.json(conn, [])
      end)

      %{conn: log_in_user(conn, user), user: user}
    end

    test "checks the requisition as soon as the owner comes back and claims nothing yet", %{
      conn: conn,
      user: user
    } do
      requisition_id = Ecto.UUID.generate()
      tenant = user.member.organization_id

      # The bank turned the connection down, which only the check can tell.
      status_checks = :counters.new(1, [])

      Req.Test.stub(:bank_data_requisition, fn conn ->
        :counters.add(status_checks, 1, 1)
        Req.Test.json(conn, %{id: requisition_id, status: "RJ"})
      end)

      # The requisition is created before the owner leaves for the bank, which
      # sends them back with its id as `ref`.
      {:ok, _requisition} =
        %{id: requisition_id}
        |> Requisition.changeset_to_persist(tenant: tenant, actor: user, authorize?: false)
        |> Ash.create(tenant: tenant, actor: user, authorize?: false)

      # The bank accounts page announces the result of the check.
      assert {:error, {:live_redirect, %{to: "/ustawienia/konta-bankowe"}}} =
               live(conn, "/ustawienia/bank/dodaj?ref=#{requisition_id}")

      assert :counters.get(status_checks, 1) == 1

      assert {:ok, %{status: :rejected}} =
               Finances.get_requisition(requisition_id, tenant: tenant, actor: user)
    end
  end

  describe "institution_selected" do
    setup %{conn: conn} do
      user = Firmowid.AccountsFixtures.admin_fixture()

      Req.Test.stub(:bank_data_institutions, fn conn ->
        Req.Test.json(conn, [
          %{
            id: "N26",
            name: "N26 Bank",
            logo: "https://example.test/n26.svg",
            dominant_color_rgb: "255 255 255",
            transaction_total_days: 90
          }
        ])
      end)

      %{conn: log_in_user(conn, user), user: user}
    end

    test "shows GoCardless confirmation link and persists pending requisition", %{
      conn: conn,
      user: user
    } do
      requisition_id = Ecto.UUID.generate()
      requisition_link = "https://bankaccountdata.gocardless.com/link/#{requisition_id}"

      stub_calls = :counters.new(1, [])

      Req.Test.stub(:bank_data_requisition, fn conn ->
        :counters.add(stub_calls, 1, 1)

        case :counters.get(stub_calls, 1) do
          1 ->
            Req.Test.json(conn, %{id: "agreement-1"})

          2 ->
            Req.Test.json(conn, %{id: requisition_id, link: requisition_link})
        end
      end)

      {:ok, view, _html} = live(conn, ~p"/ustawienia/bank/dodaj")

      view
      |> element("#institution-N26")
      |> render_submit()

      assert has_element?(
               view,
               "a[href='#{requisition_link}']",
               "Kliknij, aby potwierdzić połączenie"
             )

      assert {:ok, requisition} =
               Finances.get_requisition(requisition_id,
                 tenant: user.member.organization_id,
                 actor: user
               )

      assert requisition.status == :pending
      assert requisition.id == requisition_id
      assert :counters.get(stub_calls, 1) == 2
    end

    test "shows an error when GoCardless cannot create the requisition", %{conn: conn} do
      Req.Test.stub(:bank_data_requisition, fn conn ->
        Plug.Conn.send_resp(conn, 500, "")
      end)

      {:ok, view, _html} = live(conn, ~p"/ustawienia/bank/dodaj")

      rendered =
        fn ->
          view
          |> element("#institution-N26")
          |> render_submit()
        end
        |> ExUnit.CaptureLog.with_log()
        |> elem(0)

      assert rendered =~ "Nie udało się połączyć konta bankowego. Spróbuj ponownie."
    end

    test "says that the month's connections are used up instead of asking to try again", %{
      conn: conn
    } do
      Req.Test.stub(:bank_data_requisition, &Plug.Conn.send_resp(&1, 402, ""))

      {:ok, view, _html} = live(conn, ~p"/ustawienia/bank/dodaj")

      {rendered, _log} =
        ExUnit.CaptureLog.with_log(fn ->
          view |> element("#institution-N26") |> render_submit()
        end)

      refute rendered =~ "Nie udało się połączyć konta bankowego. Spróbuj ponownie."

      assert rendered =~ "Limit nowych połączeń z bankami na ten miesiąc jest wyczerpany."
    end
  end

  describe "mount" do
    test "asks GoCardless for the bank list once", %{conn: conn} do
      list_calls = :counters.new(1, [])

      Req.Test.stub(:bank_data_institutions, fn conn ->
        :counters.add(list_calls, 1, 1)

        Req.Test.json(conn, [
          %{
            id: "N26",
            name: "N26 Bank",
            logo: "https://example.test/n26.svg",
            transaction_total_days: 90
          }
        ])
      end)

      conn = log_in_user(conn, Firmowid.AccountsFixtures.admin_fixture())

      {:ok, first_view, _html} = live(conn, ~p"/ustawienia/bank/dodaj")
      {:ok, second_view, _html} = live(conn, ~p"/ustawienia/bank/dodaj")

      assert has_element?(first_view, "#institution-N26")
      assert has_element?(second_view, "#institution-N26")
      assert :counters.get(list_calls, 1) == 1
    end

    test "shows the page without banks when GoCardless cannot list them", %{conn: conn} do
      Req.Test.stub(:bank_data_institutions, &Plug.Conn.send_resp(&1, 500, ""))

      conn = log_in_user(conn, Firmowid.AccountsFixtures.admin_fixture())

      {{:ok, view, _html}, _log} =
        ExUnit.CaptureLog.with_log(fn -> live(conn, ~p"/ustawienia/bank/dodaj") end)

      assert has_element?(view, "#institutions-failed")
      assert has_element?(view, "#instiution-SANDBOXFINANCE_SFIN0000")
    end
  end

  describe "access" do
    test "redirects a member who is not an admin", %{conn: conn} do
      admin = Firmowid.AccountsFixtures.admin_fixture()

      invoicing_user =
        Firmowid.AccountsFixtures.user_in_org_fixture(admin.member.organization_id, %{
          role: :invoicing
        })

      assert {:error, {:redirect, %{flash: flash}}} =
               conn |> log_in_user(invoicing_user) |> live(~p"/ustawienia/bank/dodaj")

      assert flash["error"] =~ "Nie masz dostępu do sekcji zarządzania."
    end
  end
end
