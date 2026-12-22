defmodule FirmowidWeb.Auth.Views.RegistrationTest do
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Core
  alias Firmowid.Core.Terms
  alias Firmowid.Scope
  alias Firmowid.Test.Support.AuthEmailHelpers
  alias FirmowidWeb.Auth.Utilities.PendingAuthorization

  # The old sign-up page is only for someone connecting an AI client; everyone else goes to the new flow.
  defp with_client(conn) do
    conn
    |> Plug.Test.init_test_session(%{})
    |> PendingAuthorization.put(%{name: "ChatGPT", app: :chatgpt}, nil)
  end

  # The password waits while a code proves the address; typing it makes the account.
  defp confirm_with_code(conn, email) do
    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    code = AuthEmailHelpers.extract_code_from_email!()

    post(recycle(conn), ~p"/auth/user/otp/sign_in", %{
      "user" => %{"email" => email, "otp" => code}
    })
  end

  describe "Registration page" do
    test "renders registration page", %{conn: conn} do
      conn = with_client(conn)
      {:ok, _lv, html} = live(conn, ~p"/zarejestruj")

      assert html =~ "Załóż konto"
      assert html =~ "Zaloguj się"
    end

    test "redirects if already logged in", %{conn: conn} do
      result =
        conn
        |> log_in_user(user_fixture())
        |> live(~p"/zarejestruj")
        |> follow_redirect(conn, "/czasosledz")

      assert {:ok, _conn} = result
    end

    test "renders errors for invalid data", %{conn: conn} do
      conn = with_client(conn)
      {:ok, lv, _html} = live(conn, ~p"/zarejestruj")

      result =
        lv
        |> form("#registration_form", user: %{"email" => "", "password" => ""})
        |> render_submit()

      assert result =~ "Załóż konto"
      assert result =~ "Hasło musi mieć co najmniej 8 znaków."
    end
  end

  describe "register user" do
    test "creates the account with the accepted terms once the code proves the address, and logs the user in",
         %{conn: conn} do
      conn = with_client(conn)
      {:ok, lv, _html} = live(conn, ~p"/zarejestruj")

      email = unique_user_email()
      form = form(lv, "#registration_form", user: valid_user_attributes(email: email))
      render_submit(form)
      conn = follow_trigger_action(form, conn)

      assert {:error, _not_found} = Core.get_user_by_email(email, authorize?: false)
      conn = confirm_with_code(conn, email)

      assert redirected_to(conn) == ~p"/czasosledz"
      user = Core.get_user_by_email!(email, authorize?: false)
      assert user.confirmed_at
      assert user.terms_accepted_at
      assert user.terms_accepted_version == Terms.version()

      # The password chosen on the page is the one the account logs in with.
      signed_in =
        post(build_conn(), ~p"/auth/user/password/sign_in", %{
          "user" => %{"email" => email, "password" => valid_user_password()}
        })

      assert get_session(signed_in, :user_token)
    end

    test "renders errors for duplicated email", %{conn: conn} do
      conn = with_client(conn)
      {:ok, lv, _html} = live(conn, ~p"/zarejestruj")

      user = user_fixture(%{email: "test@email.com"})

      form =
        form(lv, "#registration_form", user: %{"email" => user.email, "password" => "valid_password"})

      render_submit(form)
      conn = follow_trigger_action(form, conn)

      assert redirected_to(conn) == ~p"/zarejestruj"
      assert Phoenix.Flash.get(conn.assigns.flash, :email_error) == "Taki email jest już zajęty."
    end

    test "the password strategy's own registration makes no account", %{conn: conn} do
      email = unique_user_email()

      conn =
        post(conn, "/auth/user/password/register", %{
          "user" => valid_user_attributes(email: email)
        })

      assert conn.status == 404
      assert {:error, _not_found} = Core.get_user_by_email(email, authorize?: false)
    end

    test "creates account and organization", %{conn: conn} do
      conn = with_client(conn)
      # The VAT white list does not know the NIP, so the owner enters the details.
      Req.Test.stub(:nip_api, &Req.Test.json(&1, %{"result" => %{"subject" => nil}}))

      {:ok, registration_lv, _html} = live(conn, ~p"/zarejestruj")

      email = unique_user_email()

      registration_form =
        form(registration_lv, "#registration_form", user: valid_user_attributes(email: email))

      render_submit(registration_form)
      conn = registration_form |> follow_trigger_action(conn) |> confirm_with_code(email)

      assert redirected_to(conn) == ~p"/czasosledz"

      {:ok, _start_lv, start_html} = live(with_client(recycle(conn)), ~p"/organizacja")

      assert start_html =~ "Zakładam firmę"

      {:ok, organization_lv, _html} =
        live(with_client(recycle(conn)), ~p"/organizacja?krok=firma")

      organization_lv |> form("#company-form", %{"nip" => "5261040828"}) |> render_change()
      assert render_async(organization_lv) =~ "Nie znaleźliśmy tego NIP-u w rejestrze."

      company = %{
        "nip" => "5261040828",
        "name" => "Nowa Organizacja",
        "address" => "Prosta 1, 00-001 Warszawa"
      }

      blank_name_html =
        organization_lv
        |> form("#company-form", Map.put(company, "owner_name", "   "))
        |> render_submit()

      assert blank_name_html =~ "Wpisz swoje imię i nazwisko."

      organization_lv
      |> form("#company-form", Map.put(company, "owner_name", "Ada Lovelace"))
      |> render_submit()

      assert_patch(organization_lv, ~p"/organizacja?krok=branza")
      assert is_nil(Core.load_member(Core.get_user_by_email!(email, authorize?: false)).member)

      organization_lv
      |> form("#industry-form", %{"industry" => "services"})
      |> render_submit()

      created_user = email |> Core.get_user_by_email!(authorize?: false) |> Core.load_member()

      organization =
        Core.get_organization!(created_user.member.organization_id, authorize?: false)

      assert organization.name == "Nowa Organizacja"
      assert organization.owner_id == created_user.id
      assert created_user.member.name == "Ada Lovelace"

      conn = organization_lv |> form("#switch-organization-form") |> follow_trigger_action(conn)

      assert redirected_to(conn) == ~p"/pierwsze-kroki"

      # Until the first steps are done, the rest of the app leads back to them.
      assert {:error, {:redirect, %{to: "/organizacja?krok=firma"}}} =
               live(conn, ~p"/fakturowanie")

      # Going back from KSeF edits the company instead of creating another one.
      {:ok, first_steps_lv, _html} = live(conn, ~p"/pierwsze-kroki?krok=ksef")

      {:ok, edit_lv, _html} =
        first_steps_lv
        |> element("#onboarding-back")
        |> render_click()
        |> follow_redirect(conn, ~p"/organizacja?krok=branza")

      edit_lv |> element("#onboarding-back") |> render_click()
      assert_patch(edit_lv, ~p"/organizacja?krok=firma")
      assert has_element?(edit_lv, ~s(#company-form input[name="name"][value="Nowa Organizacja"]))

      edit_lv
      |> form("#company-form", %{company | "name" => "Nowa Organizacja Sp. z o.o."})
      |> render_submit()

      assert_patch(edit_lv, ~p"/organizacja?krok=branza")

      edit_lv
      |> form("#industry-form", %{"industry" => "retail"})
      |> render_submit()

      assert_redirect(edit_lv, ~p"/pierwsze-kroki?krok=ksef")

      # The company of this test, not every company of the database: other tests may leave theirs behind.
      assert %{name: "Nowa Organizacja Sp. z o.o.", industry: :retail} =
               Core.get_organization!(organization.id, authorize?: false)
    end

    test "creates account and joins organization", %{conn: conn} do
      conn = with_client(conn)
      admin = admin_fixture()

      %{invite_code: invite_code} =
        Core.create_invite!(%{issued_by_id: admin.id},
          scope: %Scope{actor: admin, tenant: admin.member.organization_id}
        )

      {:ok, registration_lv, _html} = live(conn, ~p"/zarejestruj")

      email = unique_user_email()

      registration_form =
        form(registration_lv, "#registration_form", user: valid_user_attributes(email: email))

      AuthEmailHelpers.drain_sent_emails()
      render_submit(registration_form)
      conn = registration_form |> follow_trigger_action(conn) |> confirm_with_code(email)

      assert redirected_to(conn) == ~p"/czasosledz"

      {:ok, organization_lv, _html} =
        live(with_client(recycle(conn)), ~p"/organizacja?krok=dolacz")

      # Typing a valid code shows which company invites before joining.
      code_html =
        organization_lv
        |> form("#join_form", %{"name" => "", "code" => invite_code})
        |> render_change()

      organization = Core.get_organization!(admin.member.organization_id, authorize?: false)
      assert code_html =~ "Zaproszenie do"
      assert code_html =~ organization.name

      blank_name_html =
        organization_lv
        |> form("#join_form", %{"name" => "   ", "code" => invite_code})
        |> render_submit()

      assert blank_name_html =~ "Wpisz swoje imię i nazwisko."
      assert is_nil(Core.load_member(Core.get_user_by_email!(email, authorize?: false)).member)

      organization_lv
      |> form("#join_form", %{"name" => "Grace Hopper", "code" => invite_code})
      |> render_submit()

      joined_user = email |> Core.get_user_by_email!(authorize?: false) |> Core.load_member()

      assert joined_user.member.organization_id == admin.member.organization_id
      assert joined_user.member.name == "Grace Hopper"
    end
  end

  describe "registration navigation" do
    test "redirects to login page when the Log in button is clicked", %{conn: conn} do
      conn = with_client(conn)
      {:ok, lv, _html} = live(conn, ~p"/zarejestruj")

      {:ok, _login_live, login_html} =
        lv
        |> element("main a", "Zaloguj się")
        |> render_click()
        |> follow_redirect(conn, ~p"/zaloguj")

      assert login_html =~ "Zaloguj się"
    end
  end
end
