defmodule FirmowidWeb.Auth.Controllers.ProviderSignInTest do
  @moduledoc """
  Signs in with Facebook, Microsoft and Apple through the real strategies, against stand-ins for
  their endpoints: an address nobody vouches for must never open the account that has it.
  """

  # Swaps the application's provider credentials and HTTP adapter.
  use FirmowidWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures
  import Firmowid.Test.Support.AuthEmailHelpers, only: [code_in: 1, drain_sent_emails: 0]
  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions

  alias AshAuthentication.Jwt
  alias AshAuthentication.Plug.Helpers, as: AuthHelpers
  alias Assent.HTTPAdapter.HTTPResponse
  alias Firmowid.Core
  alias FirmowidWeb.Auth.Utilities.Navigation

  @personal_tenant "9188040d-6c67-4c5b-b112-36a304b66dad"
  @company_tenant "11111111-2222-3333-4444-555555555555"

  defmodule FakeProviders do
    @moduledoc """
    Answers the strategies' requests. The test hands the request's nonce back as the code, and the
    ID token carries it. `:claims` are the provider's claims about the person.
    """
    @behaviour Assent.HTTPAdapter

    @impl true
    def request(method, url, body, _headers, opts) do
      uri = URI.parse(url)
      answer(method, uri.host, uri.path, body, opts)
    end

    defp answer(:post, "graph.facebook.com", _path, _body, _opts),
      do: json(%{"access_token" => "token", "token_type" => "bearer"})

    defp answer(:get, "graph.facebook.com", _path, _body, opts), do: json(opts[:claims])

    defp answer(:get, "login.microsoftonline.com", "/" <> path, _body, opts) do
      if String.ends_with?(path, "openid-configuration") do
        json(%{
          "issuer" => issuer(opts),
          "authorization_endpoint" => "https://login.microsoftonline.com/authorize",
          "token_endpoint" => "https://login.microsoftonline.com/token",
          "jwks_uri" => "https://login.microsoftonline.com/keys"
        })
      else
        keys(opts)
      end
    end

    defp answer(:get, "appleid.apple.com", "/auth/keys", _body, opts), do: keys(opts)

    defp answer(:post, _host, _path, body, opts) do
      now = System.system_time(:second)

      claims =
        Map.merge(
          %{
            "iss" => issuer(opts),
            "aud" => "test-client",
            "iat" => now,
            "exp" => now + 300,
            "nonce" => URI.decode_query(body)["code"]
          },
          opts[:claims]
        )

      {_fields, id_token} =
        opts[:key]
        |> JOSE.JWT.sign(%{"alg" => "RS256", "kid" => "test"}, claims)
        |> JOSE.JWS.compact()

      json(%{"access_token" => "token", "token_type" => "Bearer", "id_token" => id_token})
    end

    defp issuer(opts) do
      case opts[:claims]["tid"] do
        nil -> "https://appleid.apple.com"
        tenant -> "https://login.microsoftonline.com/#{tenant}/v2.0"
      end
    end

    defp keys(opts) do
      {_fields, key} = JOSE.JWK.to_public_map(opts[:key])
      json(%{"keys" => [Map.merge(key, %{"kid" => "test", "alg" => "RS256", "use" => "sig"})]})
    end

    defp json(body) do
      {:ok,
       %HTTPResponse{
         status: 200,
         headers: [{"content-type", "application/json"}],
         body: Jason.encode!(body)
       }}
    end
  end

  setup_all do
    {_type, pem} = {:ec, "P-256"} |> JOSE.JWK.generate_key() |> JOSE.JWK.to_pem()
    %{key: JOSE.JWK.generate_key({:rsa, 2048}), apple_key: pem}
  end

  setup %{apple_key: apple_key} do
    put_env(:firmowid, :identity_providers,
      facebook: [client_id: "test-client", client_secret: "secret"],
      microsoft: [client_id: "test-client", client_secret: "secret"],
      apple: [
        client_id: "test-client",
        team_id: "TEAM",
        private_key_id: "KEY",
        private_key: apple_key
      ]
    )

    user = Ash.Seed.update!(user_fixture(), %{confirmed_at: DateTime.utc_now()})
    drain_sent_emails()
    %{user: user, email: to_string(user.email)}
  end

  test "only configured providers are offered", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/zaloguj")

    for provider <- ~w(google facebook microsoft apple),
        do: assert(has_element?(view, "#sign-in-with-#{provider}"))

    put_env(:firmowid, :identity_providers, facebook: [client_id: "test-client", client_secret: nil])

    {:ok, view, _html} = live(conn, ~p"/zaloguj")
    assert has_element?(view, "#sign-in-with-google")

    for provider <- ~w(facebook microsoft apple),
        do: refute(has_element?(view, "#sign-in-with-#{provider}"))
  end

  describe "an address the provider does not vouch for" do
    test "opens the account only with a code, and Facebook alone the next time", ctx do
      answer_with(ctx, %{"id" => "fb-1", "email" => ctx.email})

      waiting = sign_in(ctx.conn, :facebook)
      assert redirected_to(waiting) == ~p"/zaloguj-kodem"
      refute get_session(waiting, :user_token)
      assert connected(ctx.user, "facebook") == []

      {:ok, view, _html} = waiting |> recycle() |> live(~p"/zaloguj-kodem")
      assert render(view) =~ "Facebook"

      signed_in = enter_code(waiting, ctx.email, received_code(ctx.email))
      assert signed_in_as(signed_in) == ctx.user.id
      assert connected(ctx.user, "facebook") == ["fb-1"]

      assert build_conn() |> sign_in(:facebook) |> signed_in_as() == ctx.user.id
      refute_email_sent()
    end

    test "creates a new account only with a code, from the sign-up too", ctx do
      email = unique_user_email()
      answer_with(ctx, %{"id" => "fb-new", "email" => email})

      waiting = sign_in(ctx.conn, :facebook, :onboarding)
      assert redirected_to(waiting) == ~p"/rejestracja/kod"
      assert {:error, _not_found} = Core.get_user_by_email(email, authorize?: false)

      enter_code(waiting, email, received_code(email))

      user = Core.get_user_by_email!(email, authorize?: false)
      assert user.confirmed_at
      assert connected(user, "facebook") == ["fb-new"]
    end

    test "connects nothing when the code is entered in another browser or for another address",
         ctx do
      answer_with(ctx, %{"id" => "fb-stranger", "email" => ctx.email})

      sign_in(ctx.conn, :facebook)
      other_browser = enter_code(build_conn(), ctx.email, received_code(ctx.email))
      assert signed_in_as(other_browser) == ctx.user.id
      assert connected(ctx.user, "facebook") == []

      other = Ash.Seed.update!(user_fixture(), %{confirmed_at: DateTime.utc_now()})
      other_email = to_string(other.email)
      drain_sent_emails()

      waiting = sign_in(build_conn(), :facebook)
      drain_sent_emails()

      requested =
        waiting
        |> recycle()
        |> post(~p"/auth/user/otp/request", %{"user" => %{"email" => other_email}})

      assert requested |> enter_code(other_email, received_code(other_email)) |> signed_in_as() ==
               other.id

      assert connected(other, "facebook") == []
    end

    test "is asked for when Facebook gives none", ctx do
      answer_with(ctx, %{"id" => "fb-no-email"})

      conn = sign_in(ctx.conn, :facebook)
      assert redirected_to(conn) == ~p"/zaloguj"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "nie podał"
      refute_email_sent()
    end

    test "is not needed once the provider account is connected", ctx do
      Ash.Seed.seed!(Core.UserIdentity, %{user_id: ctx.user.id, strategy: "facebook", uid: "fb-1"})

      answer_with(ctx, %{"id" => "fb-1"})

      assert ctx.conn |> sign_in(:facebook) |> signed_in_as() == ctx.user.id
    end

    test "waits through a new code, but not for the next person at the browser", ctx do
      answer_with(ctx, %{"id" => "fb-1", "email" => ctx.email})
      waiting = sign_in(ctx.conn, :facebook)
      request = %{"user" => %{"email" => ctx.email}}

      again =
        waiting
        |> recycle()
        |> post(~p"/auth/user/otp/request", Map.put(request, "ponownie", "1"))

      assert get_session(again, :pending_identity)

      from_login = waiting |> recycle() |> post(~p"/auth/user/otp/request", request)
      refute get_session(from_login, :pending_identity)

      from_sign_up = waiting |> recycle() |> post(~p"/rejestracja/kod", %{"email" => ctx.email})
      refute get_session(from_sign_up, :pending_identity)
    end

    test "is what any Microsoft directory can write into its claims", ctx do
      answer_with(ctx, %{
        "sub" => "ms-attacker",
        "tid" => @company_tenant,
        "email" => ctx.email,
        "email_verified" => true
      })

      conn = sign_in(ctx.conn, :microsoft)
      assert redirected_to(conn) == ~p"/zaloguj-kodem"
      refute get_session(conn, :user_token)
      assert connected(ctx.user, "microsoft") == []
    end
  end

  test "Microsoft opens the account of an address it vouches for", ctx do
    answer_with(ctx, %{
      "sub" => "ms-1",
      "tid" => @company_tenant,
      "email" => ctx.email,
      "xms_edov" => true
    })

    assert ctx.conn |> sign_in(:microsoft) |> signed_in_as() == ctx.user.id

    other = Ash.Seed.update!(user_fixture(), %{confirmed_at: DateTime.utc_now()})

    answer_with(ctx, %{
      "sub" => "ms-2",
      "tid" => @personal_tenant,
      "email" => to_string(other.email)
    })

    assert build_conn() |> sign_in(:microsoft) |> signed_in_as() == other.id
  end

  test "Apple's answer posted from its site is posted again from ours, and signs in", ctx do
    answer_with(ctx, %{"sub" => "apple-1", "email" => ctx.email, "email_verified" => "true"})
    {started, params} = start(ctx.conn, :apple)
    path = "/auth/user/apple/callback"

    # The browser leaves the session out of a post from another site, and there is no CSRF token.
    page = build_conn() |> with_csrf_protection() |> post(path, params) |> html_response(200)
    assert page =~ ~s(name="_ash_authentication_reflected")
    assert page =~ params["state"]
    assert page =~ ~r/<script nonce="[^"]+">/

    again = Map.put(params, "_ash_authentication_reflected", "1")
    signed_in = started |> recycle() |> with_csrf_protection() |> post(path, again)
    assert signed_in_as(signed_in) == ctx.user.id
    assert connected(ctx.user, "apple") == ["apple-1"]
  end

  test "a post from another site leaves the visitor's session alone", %{conn: conn} do
    params = %{"_ash_authentication_reflected" => "1"}

    conn =
      capture_conn(fn ->
        conn |> with_csrf_protection() |> post("/auth/user/apple/callback", params)
      end)

    assert redirected_to(conn) == ~p"/zaloguj"
    refute Map.has_key?(conn.resp_cookies, "_firmowid_key")
  end

  describe "connecting in the settings" do
    test "needs the settings' own button, not just a visit to the start address", ctx do
      answer_with(ctx, %{"id" => "fb-stranger", "email" => "stranger@example.com"})

      ctx.conn |> log_in_user(ctx.user) |> come_back(:facebook)
      assert connected(ctx.user, "facebook") == []
    end

    test "is not resumed by a visit to the start address once given up at the provider", ctx do
      answer_with(ctx, %{"id" => "fb-stranger", "email" => "stranger@example.com"})
      settings = Navigation.provider_auth_path(:facebook, :settings)

      {given_up, _params} =
        ctx.conn |> log_in_user(ctx.user) |> post(settings) |> recycle() |> start(:facebook)

      given_up |> recycle() |> come_back(:facebook)
      assert connected(ctx.user, "facebook") == []
    end

    test "takes an account with another address right after signing in, and disconnects it",
         ctx do
      answer_with(ctx, %{"id" => "fb-private", "email" => "private@example.com"})
      conn = log_in_user(ctx.conn, ctx.user)

      {:ok, view, _html} = live(conn, ~p"/ustawienia/konto")
      action = Navigation.provider_auth_path(:facebook, :settings)
      assert has_element?(view, ~s|#connect-facebook[method=post][action="#{action}"] button|)

      connected = sign_in(conn, :facebook, :settings)
      assert redirected_to(connected) == ~p"/ustawienia/konto"
      assert signed_in_as(connected) == ctx.user.id
      assert connected(ctx.user, "facebook") == ["fb-private"]

      assert {:error, _not_found} =
               Core.get_user_by_email("private@example.com", authorize?: false)

      {:ok, view, _html} = connected |> recycle() |> live(~p"/ustawienia/konto")
      view |> element("#provider-facebook button") |> render_click()
      assert connected(ctx.user, "facebook") == []
    end

    test "refuses an account connected elsewhere, and a session that did not just sign in", ctx do
      answer_with(ctx, %{"id" => "fb-taken", "email" => ctx.email})
      other = user_fixture()

      Ash.Seed.seed!(Core.UserIdentity, %{
        user_id: other.id,
        strategy: "facebook",
        uid: "fb-taken"
      })

      refused = ctx.conn |> log_in_user(ctx.user) |> sign_in(:facebook, :settings)

      assert settings_after(refused) =~
               "To konto Facebook jest już połączone z innym kontem Firmowid."

      assert connected(ctx.user, "facebook") == []
      assert connected(other, "facebook") == ["fb-taken"]

      answer_with(ctx, %{"id" => "fb-free", "email" => ctx.email})

      {:ok, token, _claims} =
        Jwt.token_for_user(ctx.user, %{"iat" => System.system_time(:second) - 11 * 60})

      old_session =
        build_conn()
        |> init_test_session(%{})
        |> AuthHelpers.store_in_session(Ash.Resource.put_metadata(ctx.user, :token, token))

      {:ok, view, _html} = live(old_session, ~p"/ustawienia/konto")
      refute has_element?(view, "#provider-facebook button")
      assert has_element?(view, "#sign_in_again_to_connect_form")

      refused = sign_in(old_session, :facebook, :settings)
      assert settings_after(refused) =~ "Zaloguj się ponownie, aby połączyć kolejne konto."
      assert connected(ctx.user, "facebook") == []
    end
  end

  defp settings_after(conn) do
    assert redirected_to(conn) == ~p"/ustawienia/konto"
    {:ok, view, _html} = conn |> recycle() |> live(~p"/ustawienia/konto")
    render(view)
  end

  defp answer_with(%{key: key}, claims),
    do: put_env(:ash_authentication, :http_adapter, {FakeProviders, key: key, claims: claims})

  # Clicks the provider's button, then returns from the provider.
  defp sign_in(conn, provider, page \\ :login) do
    conn = post(conn, Navigation.provider_auth_path(provider, page))
    assert redirected_to(conn) == Navigation.provider_start_path(provider)
    conn |> recycle() |> come_back(provider)
  end

  defp come_back(conn, provider) do
    {started, params} = start(conn, provider)
    capture_conn(fn -> started |> recycle() |> get("/auth/user/#{provider}/callback", params) end)
  end

  # What the provider sends back: the request's state, and its nonce as the code.
  defp start(conn, provider) do
    started = get(conn, Navigation.provider_start_path(provider))
    query = started |> redirected_to() |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
    assert query["redirect_uri"] =~ ~r"/auth/user/#{provider}/callback$"

    {started, %{"code" => query["nonce"] || "code", "state" => query["state"]}}
  end

  defp enter_code(conn, email, code),
    do: conn |> recycle() |> post(~p"/auth/user/otp/sign_in", %{"user" => %{"email" => email, "otp" => code}})

  defp received_code(email) do
    assert_email_sent(fn sent ->
      assert [{_name, ^email}] = sent.to
      send(self(), {:code, code_in(sent.text_body)})
    end)

    assert_received {:code, code}
    code
  end

  defp signed_in_as(conn) do
    assert get_session(conn, :user_token)
    conn.assigns.current_user.id
  end

  defp connected(user, strategy) do
    user.id
    |> Core.read_user_identity_for_strategy!(strategy, authorize?: false)
    |> Enum.map(& &1.uid)
  end

  # `Phoenix.ConnTest` skips the protection by default (see `AuthRoutesTest`).
  defp with_csrf_protection(conn),
    do: conn |> put_private(:plug_skip_csrf_protection, false) |> put_private(:phoenix_recycled, true)

  defp capture_conn(fun) do
    test_pid = self()
    _log = capture_log(fn -> send(test_pid, {:provider_test_conn, fun.()}) end)
    assert_received {:provider_test_conn, conn}
    conn
  end

  defp put_env(app, key, value) do
    previous = Application.fetch_env(app, key)
    Application.put_env(app, key, value)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(app, key, value)
        :error -> Application.delete_env(app, key)
      end
    end)
  end
end
