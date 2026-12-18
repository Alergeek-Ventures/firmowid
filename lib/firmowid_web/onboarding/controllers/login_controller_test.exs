defmodule FirmowidWeb.Onboarding.Controllers.LoginControllerTest do
  @moduledoc "The ways into the app that begin in the sign-up flow other than the link: Google, a password and a login in the middle of the steps."

  # Swaps the application's Google credentials and HTTP adapter.
  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions

  alias Assent.HTTPAdapter.HTTPResponse
  alias Firmowid.Core
  alias Firmowid.OnboardingFixtures

  @moduletag capture_log: true

  defmodule FakeGoogle do
    @moduledoc "Answers the strategy's requests to Google; the nonce of the request comes back as the code and in the ID token."
    @behaviour Assent.HTTPAdapter

    @issuer "https://accounts.google.com"

    @impl true
    def request(:get, @issuer <> "/.well-known/openid-configuration", _body, _headers, _opts) do
      json(%{
        "issuer" => @issuer,
        "authorization_endpoint" => @issuer <> "/o/oauth2/v2/auth",
        "token_endpoint" => "https://oauth2.googleapis.com/token",
        "jwks_uri" => "https://www.googleapis.com/oauth2/v3/certs",
        "id_token_signing_alg_values_supported" => ["RS256"],
        "token_endpoint_auth_methods_supported" => ["client_secret_post"]
      })
    end

    def request(:get, "https://www.googleapis.com/oauth2/v3/certs", _body, _headers, opts) do
      {_fields, key} = opts |> Keyword.fetch!(:key) |> JOSE.JWK.to_public_map()
      json(%{"keys" => [Map.merge(key, %{"kid" => "test", "alg" => "RS256", "use" => "sig"})]})
    end

    def request(:post, "https://oauth2.googleapis.com/token", body, _headers, opts) do
      %{"code" => nonce} = URI.decode_query(body)
      now = System.system_time(:second)

      claims = %{
        "iss" => @issuer,
        "aud" => "test-client-id",
        "sub" => "google-sub-#{opts[:email]}",
        "iat" => now,
        "exp" => now + 300,
        "nonce" => nonce,
        "email" => opts[:email],
        "email_verified" => true
      }

      {_fields, id_token} =
        opts
        |> Keyword.fetch!(:key)
        |> JOSE.JWT.sign(%{"alg" => "RS256", "kid" => "test"}, claims)
        |> JOSE.JWS.compact()

      json(%{
        "access_token" => "test-access-token",
        "token_type" => "Bearer",
        "id_token" => id_token
      })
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
    %{key: JOSE.JWK.generate_key({:rsa, 2048})}
  end

  setup :set_swoosh_global

  setup %{key: key} do
    google = [google_client_id: "test-client-id", google_client_secret: "test-client-secret"]
    old_google = for {k, _v} <- google, do: {k, Application.get_env(:firmowid, k)}
    Enum.each(google, fn {k, v} -> Application.put_env(:firmowid, k, v) end)
    old_adapter = Application.get_env(:ash_authentication, :http_adapter)

    on_exit(fn ->
      Enum.each(old_google, fn {k, v} -> Application.put_env(:firmowid, k, v) end)
      Application.put_env(:ash_authentication, :http_adapter, old_adapter)
    end)

    %{key: key}
  end

  defp unique_email, do: "jan#{System.unique_integer([:positive])}@acme.pl"

  defp visitor do
    conn = get(build_conn(), "/rejestracja")
    {recycle(conn), get_session(conn, "onboarding_draft_token")}
  end

  defp draft(token, attrs) do
    OnboardingFixtures.onboarding_draft!(
      Map.merge(
        %{
          token: token,
          nip: unique_nip(),
          name: "Acme Sp. z o.o.",
          address: "ul. Przykładowa 1, Warszawa",
          legal_form: :limited_company,
          is_vat_payer: true,
          email: unique_email(),
          industry: :services,
          bills_hourly: true,
          last_step: :plan
        },
        attrs
      )
    )
  end

  # Follows a Google login from the page of the flow that starts it, as the browser does, with Google
  # answering as `email`.
  defp google_from(conn, start_path, email, key) do
    Application.put_env(:ash_authentication, :http_adapter, {FakeGoogle, key: key, email: email})

    # The flow's own screens post to its controller (the old pages' buttons are links to the app's start).
    conn =
      if String.starts_with?(start_path, "/rejestracja"),
        do: post(conn, start_path),
        else: get(conn, start_path)

    # The flow's own controller hands over to the app's Google start; a button of the old pages starts it itself.
    conn =
      if redirected_to(conn) =~ "/auth/user/google",
        do: conn |> recycle() |> get(redirected_to(conn)),
        else: conn

    query = conn |> redirected_to() |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

    conn
    |> recycle()
    |> get(~p"/auth/user/google/callback", code: query["nonce"], state: query["state"])
  end

  defp organizations_with(nip), do: Enum.filter(Core.list_organizations!(authorize?: false), &(&1.nip == nip))

  defp draft_gone?(token), do: match?({:ok, nil}, Core.get_onboarding_draft(token))

  defp registration_text(msgid),
    do:
      Gettext.with_locale(Firmowid.Gettext, "pl", fn ->
        Gettext.dpgettext(Firmowid.Gettext, "default", "registration", msgid, %{})
      end)

  test "Google on the address of the draft makes the account, founds the company and leads to the end",
       %{key: key} do
    {conn, token} = visitor()
    draft = draft(token, %{})

    conn = google_from(conn, ~p"/rejestracja/google", to_string(draft.email), key)

    assert [organization] = organizations_with(draft.nip)
    assert redirected_to(conn) == "/rejestracja/gotowe?firma=#{organization.id}"
    assert is_nil(organization.invoice_email)
    assert draft_gone?(token)

    owner = Core.get_user!(organization.owner_id, authorize?: false)
    assert to_string(owner.email) == to_string(draft.email)
  end

  test "Google on another address: the account is Google's, the address of the steps stays with the company",
       %{key: key} do
    {conn, token} = visitor()
    draft = draft(token, %{})
    google_email = unique_email()

    conn = google_from(conn, ~p"/rejestracja/google", google_email, key)

    assert [organization] = organizations_with(draft.nip)
    assert redirected_to(conn) =~ organization.id
    assert to_string(organization.invoice_email) == to_string(draft.email)

    assert to_string(Core.get_user!(organization.owner_id, authorize?: false).email) ==
             google_email
  end

  test "a Google account that has a company gets the new one beside it", %{key: key} do
    existing = admin_fixture()
    Ash.Seed.update!(existing, %{confirmed_at: DateTime.utc_now()})
    {conn, token} = visitor()
    draft = draft(token, %{email: to_string(existing.email)})

    conn = google_from(conn, ~p"/rejestracja/google", to_string(existing.email), key)

    assert [organization] = organizations_with(draft.nip)
    assert redirected_to(conn) =~ organization.id
    assert length(Core.list_active_members(existing)) == 2
  end

  test "a link cannot mark a session: the logins that leave the flow are posts, never gets" do
    {conn, token} = visitor()
    draft(token, %{})

    for path <-
          ~w(/rejestracja/google /rejestracja/logowanie/google?z=plan /rejestracja/zespol/google?kod=x /rejestracja/zespol/haslem?kod=x) do
      got = get(conn, path)
      assert got.status == 404
    end
  end

  test "a Google login that the flow did not begin founds nothing, whatever draft the browser has",
       %{key: key} do
    {conn, token} = visitor()
    draft = draft(token, %{})

    conn = google_from(conn, ~p"/auth/user/google?strona=zaloguj", to_string(draft.email), key)

    assert organizations_with(draft.nip) == []
    refute redirected_to(conn) =~ "/rejestracja/gotowe"
    refute draft_gone?(token)
  end

  test "a password makes the account with the company and asks to confirm the address" do
    {conn, token} = visitor()
    draft = draft(token, %{})
    email = to_string(draft.email)

    {:ok, view, _html} = live(conn, "/rejestracja/haslo")
    assert render(view) =~ "Acme"

    too_short = String.slice(valid_user_password(), 0, 4)
    view |> form("#password-form", user: %{password: too_short}) |> render_submit()
    assert has_element?(view, "#password-error")
    assert organizations_with(draft.nip) == []

    # The message goes once the visitor writes another.
    view |> form("#password-form", user: %{password: valid_user_password()}) |> render_change()
    refute has_element?(view, "#password-error")

    form = form(view, "#password-form", user: %{password: valid_user_password()})
    render_submit(form)
    handed_over = submit_form(form, conn)
    assert redirected_to(handed_over, 307) == "/auth/user/password/register"

    Firmowid.Test.Support.AuthEmailHelpers.drain_sent_emails()

    registered =
      post(recycle(handed_over), ~p"/auth/user/password/register", %{
        "user" => %{"email" => email, "password" => "a-long-password"}
      })

    assert [organization] = organizations_with(draft.nip)
    assert redirected_to(registered) == "/rejestracja/gotowe?firma=#{organization.id}"
    assert draft_gone?(token)

    assert_email_sent(fn mail -> send(self(), {:mail, mail}) end)
    assert_received {:mail, %{to: [{_name, ^email}]}}
  end

  test "an address that has an account is neither made again nor given a new password" do
    existing = admin_fixture()
    {conn, token} = visitor()
    draft = draft(token, %{email: to_string(existing.email)})

    handed_over =
      post(conn, ~p"/rejestracja/zaloz-konto", %{
        "user" => %{"email" => to_string(existing.email)}
      })

    registered =
      post(recycle(handed_over), ~p"/auth/user/password/register", %{
        "user" => %{"email" => to_string(existing.email), "password" => "another-password"}
      })

    assert redirected_to(registered) == "/rejestracja/konto-istnieje"
    assert organizations_with(draft.nip) == []
    refute draft_gone?(token)

    assert Core.get_user!(existing.id, authorize?: false).hashed_password ==
             existing.hashed_password

    {:ok, _view, html} = live(recycle(registered), "/rejestracja/konto-istnieje")
    assert html =~ to_string(existing.email)
  end

  test "logging in from the header in the middle of the steps ties the draft to the account and returns to the step",
       %{
         key: key
       } do
    {conn, token} = visitor()
    draft = draft(token, %{last_step: :bank})

    {:ok, view, _html} = live(conn, "/rejestracja/branza")
    assert has_element?(view, ~s(#onboarding-header a[href="/rejestracja/logowanie?z=branza"]))

    {:ok, _login, html} = live(conn, "/rejestracja/logowanie?z=branza")
    assert html =~ "Acme"

    conn = google_from(conn, ~p"/rejestracja/logowanie/google?z=branza", unique_email(), key)

    assert redirected_to(conn) == "/rejestracja/branza"
    assert organizations_with(draft.nip) == []
    assert {:ok, %{user_id: user_id}} = Core.get_onboarding_draft(token)
    assert user_id

    # The company is founded after the last step, as for anyone who is signed in.
    conn = recycle(conn)
    {:ok, plan, _html} = live(conn, "/rejestracja/plan")
    render_click(plan, "kontynuuj")
    assert [organization] = organizations_with(draft.nip)
    assert organization.owner_id == user_id
  end

  test "logging in in the middle of the steps to another account than the draft's says so and leaves the draft" do
    owner = admin_fixture()
    other = admin_fixture()
    {conn, token} = visitor()

    draft =
      draft(token, %{industry: nil, bills_hourly: nil, last_step: :company, user_id: owner.id})

    left = post(conn, ~p"/rejestracja/logowanie/haslem?z=branza")
    assert redirected_to(left) == "/zaloguj-haslem"

    conn =
      post(recycle(left), ~p"/auth/user/password/sign_in", %{
        "user" => %{"email" => to_string(other.email), "password" => valid_user_password()}
      })

    assert redirected_to(conn) == "/rejestracja"

    assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
             registration_text("This company is being set up on another account. Log in with that account to finish it.")

    assert get_session(conn, :user_token)
    assert organizations_with(draft.nip) == []
    assert {:ok, %{user_id: owner_id}} = Core.get_onboarding_draft(token)
    assert owner_id == owner.id
  end
end
