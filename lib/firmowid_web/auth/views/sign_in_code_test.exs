defmodule FirmowidWeb.Auth.Views.SignInCodeTest do
  @moduledoc "Signing in, and creating an account, with a code sent by email."

  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.Test.Support.AuthEmailHelpers, only: [drain_sent_emails: 0]
  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions

  alias AshAuthentication.TokenResource
  alias Firmowid.Core.Terms
  alias Firmowid.Core.Token
  alias Firmowid.Core.User

  require Ash.Query

  test "a code sent to a new address creates a confirmed account that accepted the terms", %{
    conn: conn
  } do
    email = unique_user_email()

    conn = request_code(conn, email)
    assert redirected_to(conn) == ~p"/zaloguj-kodem"

    conn = sign_in(conn, email, received_code(email))

    refute redirected_to(conn) == ~p"/zaloguj-kodem"
    assert get_session(conn, :user_token)
    user = user_by_email(email)
    assert user.confirmed_at
    assert is_nil(user.hashed_password)
    assert user.terms_accepted_version == Terms.version()
  end

  test "the link in the email fills in the code", %{conn: conn} do
    email = unique_user_email()
    request_code(conn, email)
    %{code: code, link_path: path} = received_email(email)

    {:ok, lv, _html} = live(build_conn(), path)
    assert has_element?(lv, ~s|#sign_in_code_form input[name="user[otp]"][value="#{code}"]|)
    assert has_element?(lv, ~s|#sign_in_code_form input[name="user[email]"][value="#{email}"]|)
  end

  test "a code signs in to an existing account, remembers the browser and leaves the account as it is",
       %{conn: conn} do
    user = user_fixture()
    user = Ash.Seed.update!(user, %{confirmed_at: DateTime.utc_now()})
    email = to_string(user.email)

    conn = conn |> request_code(email) |> sign_in(email, received_code(email))

    assert get_session(conn, :user_token)
    assert %{max_age: max_age} = conn.resp_cookies["remember_me"]
    assert max_age == 30 * 24 * 60 * 60
    signed_in = user_by_email(email)
    assert signed_in.id == user.id
    assert signed_in.hashed_password == user.hashed_password
  end

  test "a code signs in to an existing account whose address was typed in another case", %{
    conn: conn
  } do
    user = user_fixture()
    email = String.upcase(to_string(user.email))

    conn = conn |> request_code(email) |> sign_in(email, received_code(to_string(user.email)))

    assert get_session(conn, :user_token)
    assert user_by_email(to_string(user.email)).id == user.id
  end

  test "a code takes over an unconfirmed account: confirms it and ends its password and sessions",
       %{
         conn: conn
       } do
    user = user_fixture()
    assert is_nil(user.confirmed_at)
    old_token = user.__metadata__.token
    email = to_string(user.email)

    conn = conn |> request_code(email) |> sign_in(email, received_code(email))

    assert get_session(conn, :user_token)
    claimed = user_by_email(email)
    assert claimed.id == user.id
    assert claimed.confirmed_at
    assert is_nil(claimed.hashed_password)
    assert TokenResource.token_revoked?(Token, old_token)
    refute TokenResource.token_revoked?(Token, get_session(conn, :user_token))
  end

  test "a code leaves the password of a confirmed account with an unfinished email change", %{
    conn: conn
  } do
    user = Ash.Seed.update!(user_fixture(), %{confirmed_at: DateTime.utc_now()})
    email = to_string(user.email)

    Firmowid.Core.change_email!(
      user,
      %{email: unique_user_email(), current_password: valid_user_password()},
      actor: user
    )

    conn = conn |> request_code(email) |> sign_in(email, received_code(email))

    assert get_session(conn, :user_token)
    signed_in = user_by_email(email)
    assert signed_in.id == user.id
    assert signed_in.hashed_password == user.hashed_password
  end

  test "a crafted address answers with a page, not an error", %{conn: conn} do
    conn =
      post(conn, ~p"/auth/user/otp/sign_in", %{"user" => %{"email" => ["x"], "otp" => "AAAAAA"}})

    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    assert {:error, {:redirect, %{to: "/zaloguj"}}} = live(recycle(conn), ~p"/zaloguj-kodem")

    conn = post(build_conn(), ~p"/auth/user/otp/sign_in", %{"user" => "x"})
    assert redirected_to(conn)
  end

  test "a wrong code signs in to nothing and leaves an unconfirmed account as it is", %{
    conn: conn
  } do
    user = user_fixture()
    email = to_string(user.email)
    conn = request_code(conn, email)
    received_code(email)

    conn = sign_in(conn, email, "AAAAAA")

    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    refute get_session(conn, :user_token)
    refute Map.has_key?(conn.resp_cookies, "remember_me")
    unchanged = user_by_email(email)
    assert is_nil(unchanged.confirmed_at)
    assert unchanged.hashed_password == user.hashed_password
  end

  test "after five wrong attempts even the right code is refused", %{conn: conn} do
    email = unique_user_email()
    conn = request_code(conn, email)
    code = received_code(email)

    for _attempt <- 1..5, do: sign_in(conn, email, "AAAAAA")
    conn = sign_in(conn, email, code)

    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    refute get_session(conn, :user_token)
    assert is_nil(user_by_email(email))
  end

  # The sign-in page's "Send me a sign-in code" form. Earlier emails, such as a fixture's
  # confirmation, are dropped so the code's comes first.
  defp request_code(conn, email) do
    drain_sent_emails()

    post(conn, ~p"/auth/user/otp/request", %{"user" => %{"email" => email}})
  end

  defp sign_in(conn, email, code) do
    post(recycle(conn), ~p"/auth/user/otp/sign_in", %{
      "user" => %{"email" => email, "otp" => code}
    })
  end

  defp received_code(email), do: received_email(email).code

  defp received_email(email) do
    assert_email_sent(fn sent -> send(self(), {:sent, sent}) end)
    assert_received {:sent, %{to: [{_name, ^email}], text_body: body}}

    [code] = Regex.run(~r/#{Regex.escape(email)}: (\w+)/, body, capture: :all_but_first)
    [url] = Regex.run(~r{https?://\S+/zaloguj-kodem/\S+}, body)
    %{code: code, link_path: URI.parse(url).path}
  end

  defp user_by_email(email) do
    User
    |> Ash.Query.filter(email == ^email)
    |> Ash.read_one!(authorize?: false)
  end
end
