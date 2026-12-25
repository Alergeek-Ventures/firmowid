defmodule FirmowidWeb.Settings.Views.IndexTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true
  use Oban.Testing, repo: Firmowid.Repo, prefix: "oban"

  import Firmowid.AccountsFixtures
  import Firmowid.BillingFixtures
  import Phoenix.LiveViewTest

  alias AshAuthentication.Oauth2Server.Authorize
  alias AshAuthentication.Oauth2Server.Register
  alias Firmowid.Billing.StripeTerms
  alias Firmowid.Core
  alias Firmowid.Core.OauthRefreshToken
  alias Firmowid.Finances
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Finances.Requisition
  alias Firmowid.Invoicing.StripeConnection
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.Workers.FetchWorker
  alias Firmowid.LocalDate
  alias Firmowid.Oauth2Server
  alias Firmowid.Repo
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Settings.Components.Helpers

  test "a plan without leave requests locks the request button", %{conn: conn} do
    free_owner = user_fixture()
    {:ok, view, _html} = conn |> log_in_user(free_owner) |> live(~p"/ustawienia/nieobecnosci")

    refute has_element?(view, "#leave-request-form")
    assert has_element?(view, "#leave-request-plan-locked button[disabled]")

    paid_owner = user_fixture(%{plan: :przedsiebiorca})
    {:ok, view, _html} = conn |> log_in_user(paid_owner) |> live(~p"/ustawienia/nieobecnosci")

    assert has_element?(view, "#leave-request-form")
    refute has_element?(view, "#leave-request-plan-locked")
  end

  test "a plan changed under an open page sends the next event back to the inbox", %{conn: conn} do
    owner = user_fixture(%{plan: :przedsiebiorca})
    {:ok, view, _html} = conn |> log_in_user(owner) |> live(~p"/ustawienia/nieobecnosci")

    owner.member.organization_id
    |> Core.get_organization!(authorize?: false)
    |> Ash.Seed.update!(%{billing_plan: :free})

    view
    |> element("form[phx-submit=search_leave_requests]")
    |> render_submit(%{szukaj: "urlop"})

    assert_redirect(view, ~p"/skrzynka")
  end

  test "bank accounts are sorted by IBAN and keep order after rename", %{conn: conn} do
    admin = admin_fixture()
    scope = %Scope{actor: admin, tenant: admin.member.organization_id}

    {:ok, account_3} =
      Finances.create_manual_bank_account(
        %{iban: "PL44 1140 2004 0000 3002 0135 5363", name: "Zeta", currency: "PLN"},
        scope: scope
      )

    {:ok, account_1} =
      Finances.create_manual_bank_account(
        %{iban: "PL44 1140 2004 0000 3002 0135 5361", name: "Alpha", currency: "PLN"},
        scope: scope
      )

    {:ok, _account_2} =
      Finances.create_manual_bank_account(
        %{iban: "PL44 1140 2004 0000 3002 0135 5362", name: "Beta", currency: "PLN"},
        scope: scope
      )

    conn = log_in_user(conn, admin)

    assert {:ok, _view, html} = live(conn, ~p"/ustawienia/konta-bankowe")

    assert iban_position(html, "PL44 1140 2004 0000 3002 0135 5361") <
             iban_position(html, "PL44 1140 2004 0000 3002 0135 5362")

    assert iban_position(html, "PL44 1140 2004 0000 3002 0135 5362") <
             iban_position(html, "PL44 1140 2004 0000 3002 0135 5363")

    assert {:ok, _updated} =
             Finances.update_bank_account(account_1, %{name: "ZZZ renamed"}, scope: scope)

    assert {:ok, _view, html_after_rename} = live(conn, ~p"/ustawienia/konta-bankowe")

    assert iban_position(html_after_rename, "PL44 1140 2004 0000 3002 0135 5361") <
             iban_position(html_after_rename, "PL44 1140 2004 0000 3002 0135 5362")

    assert iban_position(html_after_rename, "PL44 1140 2004 0000 3002 0135 5362") <
             iban_position(html_after_rename, "PL44 1140 2004 0000 3002 0135 5363")

    assert {:ok, _updated} =
             Finances.update_bank_account(account_3, %{name: "AAA renamed"}, scope: scope)

    assert {:ok, _view, html_after_second_rename} = live(conn, ~p"/ustawienia/konta-bankowe")

    assert iban_position(html_after_second_rename, "PL44 1140 2004 0000 3002 0135 5361") <
             iban_position(html_after_second_rename, "PL44 1140 2004 0000 3002 0135 5362")

    assert iban_position(html_after_second_rename, "PL44 1140 2004 0000 3002 0135 5362") <
             iban_position(html_after_second_rename, "PL44 1140 2004 0000 3002 0135 5363")
  end

  test "bank accounts page shows pending bank connection state", %{conn: conn} do
    admin = admin_fixture()

    {:ok, _requisition} =
      %{id: Ecto.UUID.generate()}
      |> Requisition.changeset_to_persist(
        tenant: admin.member.organization_id,
        actor: admin,
        authorize?: false
      )
      |> Ash.create(tenant: admin.member.organization_id, actor: admin, authorize?: false)

    conn = log_in_user(conn, admin)

    assert {:ok, _view, html} = live(conn, ~p"/ustawienia/konta-bankowe")

    assert html =~ "Trwa konfiguracja połączenia bankowego."
    assert html =~ "Konto pojawi się na liście"
    assert html =~ "po zakończeniu autoryzacji"
  end

  test "a bank account shows the end of the consent and synchronizes on demand", %{conn: conn} do
    admin = admin_fixture()
    tenant = admin.member.organization_id
    expires_at = :second |> DateTime.utc_now() |> DateTime.shift(day: 5)

    requisition =
      Ash.Seed.seed!(
        Requisition,
        %{id: Ecto.UUID.generate(), status: :accepted, access_expires_at: expires_at},
        tenant: tenant
      )

    account =
      Ash.Seed.seed!(
        BankAccount,
        %{
          iban: "PL44114020040000300201355380",
          currency: "PLN",
          gocardless_id: "account-1",
          requisition_id: requisition.id
        },
        tenant: tenant
      )

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/ustawienia/konta-bankowe")

    card = "#konto-bankowe-#{account.id}"
    button = "#bank_account_sync_#{account.id}"

    assert has_element?(
             view,
             "#{card} [data-consent=ending]",
             TimeFormatter.format_date(LocalDate.of(expires_at))
           )

    # The job only waits in the queue here. Oban reads the testing mode from the process that
    # queues the job, the view's, and from the ones that called it.
    :sys.replace_state(view.pid, fn state ->
      Process.put(:oban_testing, :manual)
      state
    end)

    Oban.Testing.with_testing_mode(:manual, fn ->
      view |> element(button) |> render_click()
      assert [_job] = all_enqueued(worker: BankAccount.Worker.SyncTransactions)
    end)

    assert has_element?(view, "#{button}[disabled]")

    limited_until = :second |> DateTime.utc_now() |> DateTime.shift(hour: 2)

    {:ok, _} =
      Finances.record_bank_account_sync_limit(account, limited_until,
        actor: %SystemActor{org_id: tenant, role: :bank_sync},
        tenant: tenant
      )

    assert has_element?(
             view,
             "#bank_account_sync_limit_#{account.id}",
             TimeFormatter.format_local_datetime(limited_until)
           )

    assert has_element?(view, "#{button}[disabled]")

    # A sync that failed for good leaves the consent valid; a consent withdrawn at the bank does not.
    system = [actor: %SystemActor{org_id: tenant, role: :bank_sync}, tenant: tenant]

    {:ok, _} =
      account
      |> Ash.Changeset.for_update(:mark_sync_failed, %{}, system)
      |> Ash.update(authorize?: false)

    assert has_element?(view, "#{card} [data-consent=ending]")

    {:ok, _} = Requisition.expire(requisition, system)
    refute has_element?(view, "#{card} [data-consent]")
  end

  test "an employee saves their contact details on their organization member", %{conn: conn} do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id, %{role: :employee})

    Core.update_member_profile!(
      employee.member,
      %{correspondence_address: "skr. poczt. 7, 30-001 Kraków"},
      scope: %Scope{actor: employee, tenant: admin.member.organization_id}
    )

    {:ok, lv, html} = live(log_in_user(conn, employee), ~p"/ustawienia/profil")
    assert html =~ "skr. poczt. 7, 30-001 Kraków"
    render_click(lv, "toggle_editing_profile_contact")

    lv
    |> form("form[phx-submit=save_profile_contact]", %{
      "user" => %{
        "phone" => "+48 600 100 200",
        "residence_address" => "ul. Grodzka 5, 31-006 Kraków",
        "is_same_correspondence_address" => "true"
      }
    })
    |> render_submit()

    member = Core.load_member(employee).member
    assert member.phone == "+48 600 100 200"
    assert member.residence_address == "ul. Grodzka 5, 31-006 Kraków"
    assert member.correspondence_address == nil
    assert Core.load_member(admin).member.phone == nil
  end

  test "personal data are saved together or not at all, with the error on the rejected field", %{
    conn: conn
  } do
    user = user_fixture(%{name: "Ada Lovelace"})

    {:ok, lv, _html} = live(log_in_user(conn, user), ~p"/ustawienia/konto")
    render_click(lv, "toggle_editing_account_name")

    render_submit(lv, "save", %{
      "user" => %{"first_name" => "Grace", "last_name" => "Hopper", "birthday" => "1990-13-45"}
    })

    assert has_element?(lv, "#user_birthday[aria-invalid=true]")
    refute has_element?(lv, "#user_first_name[aria-invalid=true]")

    render_submit(lv, "save", %{
      "user" => %{"first_name" => "", "last_name" => "", "birthday" => "1990-05-01"}
    })

    assert has_element?(lv, "#user_first_name[aria-invalid=true]")
    refute has_element?(lv, "#user_birthday[aria-invalid=true]")

    member = Core.load_member(user).member
    assert member.name == "Ada Lovelace"
    assert member.birthday == nil
  end

  test "an employee's name edit lands on their member", %{conn: conn} do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id, %{name: "Ada Lovelace"})

    {:ok, lv, _html} = live(log_in_user(conn, employee), ~p"/ustawienia/konto")
    render_click(lv, "toggle_editing_account_name")

    render_submit(lv, "save", %{
      "user" => %{"first_name" => "Grace", "last_name" => "Hopper", "birthday" => ""}
    })

    assert Core.load_member(employee).member.name == "Grace Hopper"
    assert Core.load_member(admin).member.name != "Grace Hopper"
  end

  test "a refused profile picture says why", %{conn: conn} do
    {:ok, view, _html} = conn |> log_in_user(admin_fixture()) |> live(~p"/ustawienia/konto")

    avatar =
      file_input(view, "#settings-user_avatar-form", :user_avatar, [
        %{name: "avatar.png", content: String.duplicate("a", 8_000_001), type: "image/png"}
      ])

    assert {:error, [[_ref, :too_large]]} = render_upload(avatar, "avatar.png")
    assert has_element?(view, "p", "Plik jest za duży.")
  end

  test "account deletion modal warns organization owner about deleting the organization", %{
    conn: conn
  } do
    admin = admin_fixture()

    conn = log_in_user(conn, admin)

    assert {:ok, _view, html} = live(conn, ~p"/ustawienia/konto")

    assert html =~
             "Usuniemy Twoje konto. Dane pracownicze w firmach, których nie jesteś właścicielem, pozostaną w tych firmach."

    assert html =~ "Usuniemy też organizacje, których jesteś właścicielem"
  end

  test "account deletion modal names an owned organization other than the current one", %{
    conn: conn
  } do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id)

    Core.create_organization!(%{nip: unique_nip(), name: "Firma Pracownika", owner_name: "Ewa"},
      actor: employee
    )

    conn =
      conn
      |> log_in_user(employee)
      |> Plug.Test.init_test_session(%{"organization_id" => admin.member.organization_id})

    assert {:ok, _view, html} = live(conn, ~p"/ustawienia/konto")

    assert html =~ "Usuniemy też organizacje, których jesteś właścicielem"
    assert html =~ "Firma Pracownika"
  end

  test "account deletion modal does not warn non-owner about deleting the organization", %{
    conn: conn
  } do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id)

    conn = log_in_user(conn, employee)

    assert {:ok, _view, html} = live(conn, ~p"/ustawienia/konto")

    assert html =~
             "Usuniemy Twoje konto. Dane pracownicze w firmach, których nie jesteś właścicielem, pozostaną w tych firmach."

    refute html =~ "Usuniemy też organizacje"
  end

  test "company settings shows when a connected KSeF certificate is being renewed", %{conn: conn} do
    admin = admin_fixture()

    Ash.Seed.seed!(Credential, %{
      organization_id: admin.member.organization_id,
      status: :refreshing,
      auth_type: :generated_certificate,
      expires_on: Date.add(Date.utc_today(), 7)
    })

    conn = log_in_user(conn, admin)

    assert {:ok, view, _html} = live(conn, ~p"/ustawienia/ksef")
    assert has_element?(view, "section", "Trwa odnawianie certyfikatu KSeF")
  end

  test "an admin disconnects an expired KSeF token to connect again", %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id

    Ash.Seed.seed!(Credential, %{
      organization_id: organization_id,
      status: :working,
      auth_type: :token,
      expires_on: Date.add(Date.utc_today(), -1),
      inserted_at: DateTime.shift(DateTime.utc_now(), day: -3)
    })

    Cachex.put!(:ksef, {:access_token, organization_id}, "access-token")
    Req.Test.stub(:ksef_api, &Plug.Conn.send_resp(&1, 204, ""))

    assert {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/ustawienia/ksef")
    assert has_element?(view, "section", "Dostęp wygasł")
    refute has_element?(view, "[data-cost-fetch]")
    assert has_element?(view, ~s|button[popovertarget="confirm_disconnect_ksef"]|, "Rozłącz")
    refute has_element?(view, "#ksef-external-signature-flow")

    view |> element(~s|button[phx-click="disconnect_ksef"]|) |> render_click()
    assert has_element?(view, "#ksef-external-signature-flow")
  end

  test "company settings warns until a cost invoice fetch from KSeF succeeds again", %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    conn = log_in_user(conn, admin)

    Ash.Seed.seed!(Credential, %{
      organization_id: organization_id,
      status: :working,
      auth_type: :certificate,
      inserted_at: DateTime.shift(DateTime.utc_now(), day: -3)
    })

    job =
      %{
        "action" => "poll_export",
        "organization_id" => organization_id,
        "subject_type" => "Subject2"
      }
      |> FetchWorker.new()
      |> Ecto.Changeset.change(state: "discarded", attempted_at: DateTime.utc_now())

    Repo.insert!(job, prefix: "oban")

    assert {:ok, view, _html} = live(conn, ~p"/ustawienia/ksef")
    assert has_element?(view, "[data-cost-fetch=overdue]")

    job
    |> Ecto.Changeset.change(state: "completed", meta: %{is_truncated: false})
    |> Repo.insert!(prefix: "oban")

    assert {:ok, view, _html} = live(conn, ~p"/ustawienia/ksef")
    assert has_element?(view, "[data-cost-fetch=recent]")
  end

  test "an admin's certificate and key with uppercase extensions reach the KSeF sign-in", %{
    conn: conn
  } do
    admin = admin_fixture()
    conn = log_in_user(conn, admin)

    assert {:ok, view, _html} = live(conn, ~p"/ustawienia/ksef")
    view |> element("#ksef-auth-tab-certificate") |> render_click()

    upload =
      file_input(view, "#ksef-certificate-form", :ksef_credentials, [
        %{name: "CERTYFIKAT.CRT", content: "not a certificate", type: "application/pkix-cert"},
        %{name: "KLUCZ.KEY", content: "not a key", type: "application/pkcs8"}
      ])

    render_upload(upload, "CERTYFIKAT.CRT")
    render_upload(upload, "KLUCZ.KEY")

    view
    |> form("#ksef-certificate-form")
    |> render_submit()

    rendered = render(view)
    refute rendered =~ "Wybierz certyfikat i klucz prywatny"
    assert rendered =~ "Nie udało się zalogować do KSeF"
  end

  test "an admin shows the number format of new invoices, and another one for Stripe", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)
    conn = log_in_user(conn, admin)

    {:ok, company, _html} = live(conn, ~p"/ustawienia/firma")

    company
    |> form("#invoice-numbering-form", numbering: %{individual_invoice_number_example: "FIZ"})
    |> render_change()

    assert has_element?(company, "#invoice-numbering-form", "musi zawierać numer i rok")

    company
    |> form("#invoice-numbering-form",
      numbering: %{
        invoice_number_example: "FV/7/2025",
        individual_invoice_number_example: "1/2025/FIZ"
      }
    )
    |> render_submit()

    year = LocalDate.today().year
    assert has_element?(company, "#numery-faktur", "FV/1/#{year}")
    assert has_element?(company, "#numery-faktur", "1/#{year}/FIZ")

    Ash.Seed.seed!(
      StripeConnection,
      %{organization_id: scope.tenant, api_key: "key", events_since: DateTime.utc_now()},
      tenant: scope.tenant
    )

    {:ok, stripe, _html} = live(conn, ~p"/ustawienia/integracje/stripe")

    stripe
    |> form("#stripe-numbering", numbering: %{stripe_invoice_number_example: "ST/1/2025"})
    |> render_submit()

    assert has_element?(stripe, "#stripe-numbering", "ST/1/#{year}")

    assert %{
             invoice_number_example: "FV/7/2025",
             individual_invoice_number_example: "1/2025/FIZ",
             stripe_invoice_number_example: "ST/1/2025"
           } = Core.get_organization!(scope.tenant, scope: scope)
  end

  describe "connected apps" do
    setup do
      admin = admin_fixture(%{plan: :przedsiebiorca})
      %{admin: admin, organization_id: admin.member.organization_id}
    end

    test "each app appears on the pages of the scopes it was granted, with its tags", %{
      conn: conn,
      admin: admin,
      organization_id: organization_id
    } do
      assistant = oauth_client_fixture("Asystent Acme")
      program = oauth_client_fixture("Raycast")
      both = oauth_client_fixture("Builder")

      connect_app(admin, assistant, organization_id, "mcp")
      connect_app(admin, program, organization_id, "api")
      connect_app(admin, both, organization_id, "mcp api")

      {:ok, mcp_view, _html} =
        conn |> log_in_user(admin) |> live(~p"/ustawienia/integracje/asystenci-ai")

      mcp_html = mcp_view |> element("#connected-apps") |> render()

      assert mcp_html =~ "Asystent Acme"
      assert mcp_html =~ "Builder"
      refute mcp_html =~ "Raycast"
      assert mcp_html =~ "MCP, API"

      {:ok, api_view, _html} = conn |> log_in_user(admin) |> live(~p"/ustawienia/integracje/api")

      api_html = api_view |> element("#connected-apps") |> render()

      assert api_html =~ "Raycast"
      assert api_html =~ "Builder"
      refute api_html =~ "Asystent Acme"
    end

    test "empty pages say what will appear in them", %{conn: conn, admin: admin} do
      {:ok, mcp_view, _html} =
        conn |> log_in_user(admin) |> live(~p"/ustawienia/integracje/asystenci-ai")

      assert render(mcp_view) =~ "Nie masz jeszcze połączonych aplikacji"
      assert render(mcp_view) =~ "Połącz asystenta w krokach poniżej, a pojawi się tutaj."

      {:ok, api_view, _html} = conn |> log_in_user(admin) |> live(~p"/ustawienia/integracje/api")

      assert render(api_view) =~ "Nie masz jeszcze połączonych aplikacji"

      assert render(api_view) =~
               "Programy, które połączysz ze swoim kontem Firmowid, pojawią się tutaj."
    end

    test "disconnecting asks first and keeps the app when cancelled", %{
      conn: conn,
      admin: admin,
      organization_id: organization_id
    } do
      client = oauth_client_fixture("Asystent Acme")
      consent = connect_app(admin, client, organization_id, "mcp")
      token = issue_refresh_token(admin, client, organization_id)

      {:ok, view, _html} =
        conn |> log_in_user(admin) |> live(~p"/ustawienia/integracje/asystenci-ai")

      connected_on = consent.granted_at |> Helpers.local_date() |> TimeFormatter.format_date()
      active_on = token.inserted_at |> Helpers.local_date() |> TimeFormatter.format_date()

      assert view |> element("#connected-app-#{consent.id}") |> render() =~
               "Połączono #{connected_on}"

      assert view |> element("#connected-app-#{consent.id}") |> render() =~
               "Ostatnio aktywna #{active_on}"

      view |> element("#connected-app-#{consent.id} button", "Odłącz") |> render_click()

      modal = view |> element("#disconnect-app-modal") |> render()
      assert modal =~ "Odłączyć aplikację Asystent Acme?"
      assert modal =~ "Test Organization"

      view |> element("#disconnect-app-modal button", "Anuluj") |> render_click()

      refute has_element?(view, "#disconnect-app-modal")
      assert has_element?(view, "#connected-app-#{consent.id}")

      assert [%{consent: %{id: id}}] = Core.list_connected_apps(admin)
      assert id == consent.id

      assert [%{revoked_at: nil}] =
               OauthRefreshToken.list!(%{user_id: admin.id}, authorize?: false)
    end

    test "an assistant is set to read only on its page, and stays so", %{
      conn: conn,
      admin: admin,
      organization_id: organization_id
    } do
      consent = connect_app(admin, oauth_client_fixture("Asystent Acme"), organization_id, "mcp")
      conn = log_in_user(conn, admin)
      {:ok, view, _html} = live(conn, ~p"/ustawienia/integracje/asystenci-ai")

      view
      |> form("#connected-app-#{consent.id}-access", %{"read_only" => "true"})
      |> render_change()

      assert [%{consent: %{read_only: true}}] = Core.list_connected_apps(admin)

      {:ok, view, _html} = live(conn, ~p"/ustawienia/integracje/asystenci-ai")
      assert has_element?(view, "#connected-app-#{consent.id} input[type=checkbox][checked]")
      # A page left open must not undo the setting when it reconnects.
      assert has_element?(view, "#connected-app-#{consent.id}-access[phx-auto-recover=ignore]")
    end

    test "confirming disconnects the app, revokes its token and names it in one toast", %{
      conn: conn,
      admin: admin,
      organization_id: organization_id
    } do
      client = oauth_client_fixture("Asystent Acme")
      consent = connect_app(admin, client, organization_id, "mcp")
      issue_refresh_token(admin, client, organization_id)

      {:ok, view, _html} =
        conn |> log_in_user(admin) |> live(~p"/ustawienia/integracje/asystenci-ai")

      view |> element("#connected-app-#{consent.id} button", "Odłącz") |> render_click()

      view |> element("#disconnect-app-modal button", "Odłącz") |> render_click()

      refute has_element?(view, "#connected-app-#{consent.id}")
      refute has_element?(view, "#disconnect-app-modal")
      assert Core.list_connected_apps(admin) == []

      assert [%{revoked_at: %DateTime{}}] =
               OauthRefreshToken.list!(%{user_id: admin.id}, authorize?: false)

      html = render(view)
      assert length(String.split(html, "Odłączono aplikację Asystent Acme.")) == 2
    end
  end

  describe "buying a plan on the subscription tab" do
    test "the owner of a company on the Free plan compares the plans in the chosen billing period",
         %{conn: conn} do
      {:ok, view, _html} = conn |> log_in_user(admin_fixture()) |> live(~p"/ustawienia/abonament")

      assert has_element?(view, "#subscription-plan-przedsiebiorca", "+ VAT / mies.")
      assert has_element?(view, "#subscription-buy-przedsiebiorca")
      assert has_element?(view, "#subscription-buy-firma")
      refute has_element?(view, "#subscription-buy-free")

      # A plan lists what it adds to the cheaper one, not what only a higher plan has.
      refute has_element?(view, "#subscription-plan-przedsiebiorca", "Delegacje")
      assert has_element?(view, "#subscription-plan-firma", "Delegacje")

      view |> element("#subscription-plans button[value=yearly]") |> render_click()

      assert has_element?(view, "#subscription-plan-przedsiebiorca", "+ VAT / rok")
    end

    test "a company whose plan was granted has nothing to buy", %{conn: conn} do
      admin = admin_fixture()

      admin.member.organization_id
      |> Core.get_organization!(authorize?: false)
      |> Ash.Seed.update!(%{billing_plan: :firma})

      {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/ustawienia/abonament")

      refute has_element?(view, "#subscription-plans")
    end

    # Opens a Checkout Session in the Stripe sandbox.
    @tag :external
    test "buying opens Stripe Checkout for the chosen plan and period, and leaving it returns to the tab",
         %{conn: conn} do
      admin = admin_fixture()
      org_id = admin.member.organization_id
      {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/ustawienia/abonament")

      view |> element("#subscription-plans button[value=yearly]") |> render_click()

      assert {:error, {:redirect, %{to: "https://checkout.stripe.com/" <> _path}}} =
               view |> element("#subscription-buy-firma") |> render_click()

      %{stripe_customer_id: customer_id} = Core.get_organization!(org_id, authorize?: false)
      delete_stripe_customer_on_exit(customer_id)

      assert {:ok, %{"data" => [session]}} =
               StripeTerms.request(:get, "/v1/checkout/sessions", %{
                 customer: customer_id,
                 expand: ["data.line_items"]
               })

      assert %{"data" => [%{"price" => %{"lookup_key" => "firmowid_firma_yearly"}}]} =
               session["line_items"]

      assert String.ends_with?(session["cancel_url"], ~p"/ustawienia/abonament")
    end
  end

  defp oauth_client_fixture(name) do
    {:ok, client, _response} =
      Register.register(Oauth2Server, %{
        "client_name" => name,
        "redirect_uris" => ["https://example.com/oauth/callback"],
        "grant_types" => ["authorization_code", "refresh_token"],
        "response_types" => ["code"],
        "token_endpoint_auth_method" => "none"
      })

    client
  end

  defp connect_app(user, client, organization_id, scope) do
    Authorize.grant_consent!(Oauth2Server, user, client, scope, tenant: organization_id)
  end

  defp issue_refresh_token(user, client, organization_id) do
    id = Ash.UUIDv7.generate()

    {:ok, token} =
      OauthRefreshToken.issue(
        %{
          id: id,
          chain_id: id,
          token_hash: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false),
          client_id: client.id,
          user_id: user.id,
          scope: "mcp",
          resource_uri: Oauth2Server.resource_url(),
          expires_at: DateTime.shift(DateTime.utc_now(), minute: 5)
        },
        authorize?: false,
        tenant: organization_id
      )

    token
  end

  defp iban_position(html, iban) do
    case :binary.match(html, iban) do
      {position, _length} -> position
      :nomatch -> flunk("Expected to find IBAN #{iban} in rendered HTML")
    end
  end
end
