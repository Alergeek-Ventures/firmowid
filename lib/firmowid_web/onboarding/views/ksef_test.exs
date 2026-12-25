defmodule FirmowidWeb.Onboarding.Views.KsefTest do
  @moduledoc "The KSeF step of the sign-up flow: skipping, going on while it connects, and the answer of KSeF."

  use FirmowidWeb.ConnCase, async: false

  import Firmowid.Ksef.KsefTestHelpers, only: [company_seal: 1, jwt: 1]
  import Phoenix.LiveViewTest

  alias Firmowid.Core
  alias Firmowid.Core.Services.CompanyLookupRateLimiter
  alias Firmowid.OnboardingFixtures

  @moduletag capture_log: true

  # The steps follow the account: whoever opens them is logged in already.
  defp visitor_conn, do: log_in_user(build_conn(), Firmowid.AccountsFixtures.user_without_company_fixture())

  @nip "9991792098"
  # What the stamp sends itself to move on to the next step.
  @go_on {:go_on, :ksef}

  setup do
    # The visitors of the tests share one address, and its limit.
    :ets.delete_all_objects(CompanyLookupRateLimiter)
    original_config = Application.fetch_env!(:firmowid, :ksef)

    Application.put_env(
      :firmowid,
      :ksef,
      Keyword.merge(original_config,
        base_url: "https://ksef.example",
        auth_status_max_attempts: 2,
        auth_status_poll_interval_ms: 0
      )
    )

    on_exit(fn -> Application.put_env(:firmowid, :ksef, original_config) end)
  end

  defp draft_at_ksef do
    conn = get(visitor_conn(), "/rejestracja/start")
    token = get_session(conn, "onboarding_draft_token")

    draft =
      OnboardingFixtures.onboarding_draft!(%{
        token: token,
        nip: "9991792098",
        name: "Acme Sp. z o.o.",
        address: "ul. Przykładowa 1, Warszawa",
        legal_form: :limited_company,
        is_vat_payer: true,
        email: "biuro@example.com",
        industry: :services,
        last_step: :company
      })

    {recycle(conn), token, draft}
  end

  # What KSeF's answer does to the draft, whichever process wrote it.
  defp answer(view, draft, attrs) do
    Ash.Seed.update!(draft, attrs)
    send(view.pid, {:onboarding_draft_changed, %{id: draft.id}})
  end

  test "the instructions link to the Trusted Profile and to KSeF, in a new tab, as the old first steps did" do
    {conn, _token, _draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")

    assert has_element?(
             view,
             ~s(#ksef-request-form a[href="https://podpis.gov.pl/podpisz-dokument-elektronicznie/"][target=_blank][rel="noopener noreferrer"])
           )

    assert has_element?(view, "#download-ksef-request")

    view |> element("#ksef-tab-certificate") |> render_click()

    assert has_element?(
             view,
             ~s(#ksef-certificate-form a[href="https://ap.ksef.mf.gov.pl/web/"][target=_blank][rel="noopener noreferrer"])
           )
  end

  test "not now marks the step skipped and the bank follows with no KSeF stamp" do
    {conn, token, _draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")
    assert has_element?(view, "#ksef-request-form")

    view |> element("#ksef-skip") |> render_click()
    assert_patch(view, "/rejestracja/bank")

    assert {:ok, %{ksef_state: :skipped, last_step: :ksef}} = Core.get_onboarding_draft(token)
    {:ok, _bank, html} = live(conn, "/rejestracja/bank")
    refute html =~ "stamp-press"
  end

  test "while KSeF connects the visitor goes on, and the stamp comes by itself when it answers" do
    {conn, token, draft} = draft_at_ksef()
    Ash.Seed.update!(draft, %{ksef_state: :connecting})
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")

    assert has_element?(view, "#ksef-next")
    view |> element("#ksef-next") |> render_click()
    assert_patch(view, "/rejestracja/bank")
    assert {:ok, %{ksef_state: :connecting, last_step: :ksef}} = Core.get_onboarding_draft(token)

    {:ok, ksef, _html} = live(conn, "/rejestracja/ksef")
    answer(ksef, draft, %{ksef_state: :connected})
    assert render(ksef) =~ "stamp-press"
    assert_patch(ksef, "/rejestracja/bank", 2_000)
  end

  test "while KSeF connects the steps give way to its progress, and the wrong file can be given up" do
    {conn, token, draft} = draft_at_ksef()

    Ash.Seed.update!(draft, %{
      ksef_state: :connecting,
      ksef_attempt: Ash.UUID.generate(),
      ksef_auth_type: :generated_certificate
    })

    {:ok, view, _html} = live(conn, "/rejestracja/ksef")

    assert has_element?(view, "#ksef-connecting ol li", "KSeF wystawia certyfikat dla Firmowida")
    refute has_element?(view, "#ksef-request-form")
    assert has_element?(view, "#ksef-submit[disabled]", "Łączymy z KSeF…")

    view |> element("#ksef-reupload") |> render_click()

    assert {:ok, %{ksef_state: :none, ksef_attempt: nil, ksef_auth_type: nil}} =
             Core.get_onboarding_draft(token)

    assert has_element?(view, "#ksef-request-form")
    refute has_element?(view, "#ksef-connecting")
    assert has_element?(view, "#ksef-skip")
  end

  test "after the wrong file is given up the request is downloaded and signed again, and the step says so" do
    Req.Test.stub(:ksef_api, fn conn ->
      Req.Test.json(conn, %{"challenge" => "challenge", "timestamp" => "2026-01-01T00:00:00Z"})
    end)

    {conn, token, draft} = draft_at_ksef()

    Ash.Seed.update!(draft, %{
      ksef_state: :connecting,
      ksef_attempt: Ash.UUID.generate(),
      ksef_auth_type: :generated_certificate,
      ksef_challenge: "challenge-of-the-first-request"
    })

    {:ok, view, _html} = live(conn, "/rejestracja/ksef")
    refute has_element?(view, "#ksef-restart-notice")

    view |> element("#ksef-reupload") |> render_click()
    assert {:ok, %{ksef_challenge: nil}} = Core.get_onboarding_draft(token)

    assert has_element?(
             view,
             "#ksef-restart-notice",
             "Pobierz wniosek ponownie i podpisz go – poprzedni nie będzie już ważny."
           )

    view |> element("#download-ksef-request") |> render_click()
    refute has_element?(view, "#ksef-restart-notice")
  end

  test "a signed file with no request downloaded is refused with its own words, and KSeF is not asked" do
    {conn, token, _draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")

    # No stub: a request to KSeF would fail the test.
    upload_request(view, "<AuthTokenRequest><Signature/></AuthTokenRequest>")

    assert has_element?(
             view,
             "#ksef-notice[data-kind=error]",
             "Najpierw pobierz wniosek o dostęp, podpisz go i wgraj podpisany plik."
           )

    refute render(view) =~ "Plik nie ma ważnego podpisu"
    assert {:ok, %{ksef_state: :none}} = Core.get_onboarding_draft(token)
  end

  test "after a certificate is given up the files and the key password are to be given again" do
    {conn, _token, draft} = draft_at_ksef()

    Ash.Seed.update!(draft, %{
      ksef_state: :connecting,
      ksef_attempt: Ash.UUID.generate(),
      ksef_auth_type: :certificate
    })

    {:ok, view, _html} = live(conn, "/rejestracja/ksef")
    view |> element("#ksef-reupload") |> render_click()
    view |> element("#ksef-tab-certificate") |> render_click()

    refute has_element?(view, "#ksef-restart-notice")
    refute has_element?(view, ~s(#ksef-certificate-form [data-part="file-row"]))
    refute has_element?(view, ~s|#ksef-key-password[value]:not([value=""])|)
    assert has_element?(view, "#ksef-certificate-form button[disabled]", "Połącz z KSeF")
  end

  test "an answer that came before the wrong file was given up stands" do
    {conn, token, draft} = draft_at_ksef()
    Ash.Seed.update!(draft, %{ksef_state: :connecting, ksef_attempt: Ash.UUID.generate()})
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")

    Ash.Seed.update!(draft, %{ksef_state: :connected})
    render_click(view, "wgraj-ponownie", %{})

    assert {:ok, %{ksef_state: :connected}} = Core.get_onboarding_draft(token)
  end

  test "a refusal from KSeF is told on the step, and a new try is open" do
    {conn, _token, draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")

    answer(view, draft, %{ksef_state: :failed, ksef_failure: :invalid_credentials})
    assert has_element?(view, "#ksef-notice[data-kind=error]")
    refute has_element?(view, "#ksef-next")
  end

  test "a key that is not one and a wrong password are refused on the step, and the right ones connect" do
    {certificate, key} = company_seal(@nip)
    key_password = Firmowid.AccountsFixtures.valid_user_password()

    encrypted =
      key |> X509.PrivateKey.from_pem!() |> X509.PrivateKey.to_pem(password: key_password)

    stub_certificate_login()
    {conn, token, _draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")
    view |> element("#ksef-tab-certificate") |> render_click()

    upload_certificate(view, certificate, "this is no key")
    submit_certificate(view, "")
    assert has_element?(view, "#ksef-notice[data-kind=error]")
    assert {:ok, %{ksef_state: :none}} = Core.get_onboarding_draft(token)

    upload_certificate(view, certificate, encrypted)
    submit_certificate(view, key_password <> "-wrong")
    assert has_element?(view, "#ksef-notice[data-kind=error]")
    assert {:ok, %{ksef_state: :none}} = Core.get_onboarding_draft(token)

    upload_certificate(view, certificate, encrypted)
    submit_certificate(view, key_password)
    refute has_element?(view, "#ksef-notice[data-kind=error]")
    assert render(view) =~ "stamp-press"

    assert {:ok, %{ksef_state: :connected, ksef_auth_type: :certificate}} =
             Core.get_onboarding_draft(token)
  end

  # A refused attempt is given up whole: as the password is cleared, both files go too, so the
  # visitor uploads the pair again instead of meeting one file left behind.
  test "after a refused certificate the files stay, and only the key password is typed again" do
    {conn, _token, _draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")
    view |> element("#ksef-tab-certificate") |> render_click()

    upload_certificate(view, "this is no certificate", "this is no key")
    submit_certificate(view, "junk123")

    assert has_element?(view, "#ksef-notice[data-kind=error]")
    assert has_element?(view, ~s|#ksef-certificate-form p[title="pieczec.crt"]|)
    assert has_element?(view, ~s|#ksef-certificate-form p[title="pieczec.key"]|)
    refute has_element?(view, ~s|#ksef-key-password[value]:not([value=""])|)
  end

  # KSeF's refusal of a file is worded in Polish, though the validation writes it in English.
  test "the refusal of a certificate is worded in the language of the step" do
    {certificate, _key} = company_seal(@nip)
    {conn, _token, _draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")
    view |> element("#ksef-tab-certificate") |> render_click()

    upload_certificate(view, certificate, "this is no key")
    submit_certificate(view, "")

    assert has_element?(view, "#ksef-notice[data-kind=error]", "Nie udało się zalogować do KSeF")
  end

  test "a request that was not signed is refused on the step, and the signed one goes on" do
    Req.Test.stub(:ksef_api, fn conn ->
      case conn.request_path do
        "/auth/challenge" ->
          Req.Test.json(conn, %{"challenge" => "challenge", "timestamp" => "2026-01-01T00:00:00Z"})

        "/auth/xades-signature" ->
          conn
          |> Plug.Conn.put_status(202)
          |> Req.Test.json(%{
            "referenceNumber" => "ref",
            "authenticationToken" => %{"token" => "temporary"}
          })

        # KSeF has not finished the authentication: the connection waits.
        "/auth/rev2/ref" ->
          Req.Test.json(conn, %{"status" => %{"code" => 100}})
      end
    end)

    {conn, token, _draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")

    view |> element("#download-ksef-request") |> render_click()
    assert_push_event(view, "download-ksef-auth-token-request", %{content: unsigned})

    upload_request(view, unsigned)
    assert has_element?(view, "#ksef-notice[data-kind=error]")
    assert {:ok, %{ksef_state: :none}} = Core.get_onboarding_draft(token)

    signed = String.replace(unsigned, "</AuthTokenRequest>", "<Signature/></AuthTokenRequest>")
    upload_request(view, signed)
    refute has_element?(view, "#ksef-notice[data-kind=error]")
    assert has_element?(view, "#ksef-connecting")

    assert {:ok, %{ksef_state: :connecting, ksef_auth_type: :generated_certificate}} =
             Core.get_onboarding_draft(token)
  end

  test "two windows on the same draft both follow the connection to its stamp" do
    {certificate, key} = company_seal(@nip)
    stub_certificate_login()
    {conn, token, draft} = draft_at_ksef()
    {:ok, first, _html} = live(conn, "/rejestracja/ksef")
    {:ok, second, _html} = live(recycle(conn), "/rejestracja/ksef")

    # The connection starts in the test, so that its job waits there until the answer of KSeF is let in.
    Oban.Testing.with_testing_mode(:manual, fn ->
      Core.connect_onboarding_ksef_with_certificate!(draft, certificate, key, nil)
      assert {:ok, %{ksef_state: :connecting}} = Core.get_onboarding_draft(token)

      for view <- [first, second] do
        assert has_element?(view, "#ksef-connecting")
        refute has_element?(view, "#ksef-request-form")
      end

      Oban.drain_queue(queue: :ksef_sessions)
    end)

    for view <- [first, second], do: assert(render(view) =~ "stamp-press")
    for view <- [first, second], do: assert_patch(view, "/rejestracja/bank", 2_000)
  end

  test "the last screen of a company whose KSeF was connected in the steps does not send them to the settings for it" do
    {certificate, key} = company_seal(@nip)
    stub_certificate_login()
    user = Firmowid.AccountsFixtures.admin_fixture()
    {_conn, _token, draft} = draft_at_ksef()
    draft = OnboardingFixtures.put_onboarding_draft!(draft, %{last_step: :plan})
    Core.connect_onboarding_ksef_with_certificate!(draft, certificate, key, nil)

    # The company's credential has only been saved: its session worker has not signed in yet.
    organization =
      Oban.Testing.with_testing_mode(:manual, fn ->
        {:ok, %{organization: organization, ksef_state: :connected}} =
          Core.finalize_onboarding_draft(draft.id, user, actor: user)

        organization
      end)

    {:ok, _view, html} =
      live(log_in_user(build_conn(), user), "/rejestracja/gotowe?firma=#{organization.id}")

    refute html =~ "KSeF i bank połączysz"
    refute html =~ "KSeF połączysz"
  end

  test "the last screen stamps KSeF by itself when its connection finishes after the company is founded" do
    {certificate, key} = company_seal(@nip)
    stub_certificate_login()
    user = Firmowid.AccountsFixtures.admin_fixture()
    {_conn, _token, draft} = draft_at_ksef()
    draft = OnboardingFixtures.put_onboarding_draft!(draft, %{last_step: :plan})

    # The connection runs on while the screen is open, and its job finishes in the test.
    Oban.Testing.with_testing_mode(:manual, fn ->
      Core.connect_onboarding_ksef_with_certificate!(draft, certificate, key, nil)

      {:ok, %{organization: organization, ksef_state: :connecting}} =
        Core.finalize_onboarding_draft(draft.id, user, actor: user)

      {:ok, view, html} =
        live(log_in_user(build_conn(), user), "/rejestracja/gotowe?firma=#{organization.id}")

      assert html =~ "KSeF: łączy się"

      Oban.drain_queue(queue: :ksef_sessions)
      assert render(view) =~ "KSeF: GOTOWE"
    end)
  end

  test "over the limit of asking KSeF, the download and the connection are refused and nothing is sent" do
    {certificate, key} = company_seal(@nip)
    {conn, token, _draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")
    for _hit <- 1..20, do: CompanyLookupRateLimiter.hit("ksef:127.0.0.1", to_timeout(hour: 1), 20)

    # No stub: a request to KSeF would fail the test.
    view |> element("#download-ksef-request") |> render_click()
    assert render(view) =~ "Nie udało się pobrać dokumentu z KSeF."

    view |> element("#ksef-tab-certificate") |> render_click()
    upload_certificate(view, certificate, key)
    html = submit_certificate(view, "")

    assert has_element?(view, "#ksef-notice[data-kind=error]", "Nie udało się zalogować do KSeF")
    refute html =~ "127.0.0.1"
    assert {:ok, %{ksef_state: :none, ksef_challenge: nil}} = Core.get_onboarding_draft(token)
  end

  test "the previews of the states do nothing outside development" do
    {conn, _token, _draft} = draft_at_ksef()

    for state <- ~w(polaczono laczenie blad) do
      {:ok, view, html} = live(conn, "/rejestracja/ksef?stan=#{state}")
      refute html =~ "stamp-press"
      assert has_element?(view, "#ksef-request-form")
      refute has_element?(view, "#ksef-connecting")
    end
  end

  test "a visitor who has not been through the NIP step is sent to it" do
    {conn, _token, draft} = draft_at_ksef()
    Ash.Seed.update!(draft, %{last_step: nil})

    assert {:error, {:live_redirect, %{to: "/rejestracja/nip"}}} =
             live(conn, "/rejestracja/ksef")
  end

  test "a certificate without its key is not sent, and the step asks for both files" do
    {certificate, _key} = company_seal(@nip)
    {conn, token, _draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")
    view |> element("#ksef-tab-certificate") |> render_click()

    view
    |> file_input("#ksef-certificate-form", :ksef_credentials, [
      %{name: "pieczec.crt", content: certificate, type: "application/x-x509-ca-cert"}
    ])
    |> render_upload("pieczec.crt")

    assert has_element?(view, "#ksef-certificate-form", "pieczec.crt")
    assert has_element?(view, "#ksef-certificate-form button[disabled]", "Połącz z KSeF")

    # No stub: a request to KSeF would fail the test.
    submit_certificate(view, "")
    assert has_element?(view, "#ksef-notice", "Wybierz certyfikat i klucz prywatny.")
    assert {:ok, %{ksef_state: :none}} = Core.get_onboarding_draft(token)
  end

  test "a step skipped after a refusal is clean when the visitor comes back to it" do
    {conn, token, draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")
    answer(view, draft, %{ksef_state: :failed, ksef_failure: :invalid_credentials})
    assert has_element?(view, "#ksef-notice[data-kind=error]")

    view |> element("#ksef-skip") |> render_click()
    assert_patch(view, "/rejestracja/bank")
    assert {:ok, %{ksef_state: :skipped, ksef_failure: nil}} = Core.get_onboarding_draft(token)

    view |> element("#bank-back") |> render_click()
    assert_patch(view, "/rejestracja/ksef")
    refute has_element?(view, "#ksef-notice")
    refute has_element?(view, "#ksef-connecting")
    refute render(view) =~ "stamp-press"
    assert has_element?(view, "#ksef-request-form")
    assert has_element?(view, "#ksef-skip")
  end

  test "another NIP gives up the connection under way, and the step is open again" do
    {conn, token, draft} = draft_at_ksef()

    Ash.Seed.update!(draft, %{
      ksef_state: :connecting,
      ksef_attempt: Ash.UUID.generate(),
      ksef_auth_type: :certificate
    })

    {:ok, view, _html} = live(conn, "/rejestracja/ksef")
    assert has_element?(view, "#ksef-connecting")

    # The NIP is changed on its own step, in another window of the same draft.
    {:ok, draft} = Core.get_onboarding_draft(token)
    Core.update_onboarding_draft!(draft, %{nip: "1234563218"})

    assert {:ok, %{ksef_state: :none, ksef_attempt: nil}} = Core.get_onboarding_draft(token)
    refute has_element?(view, "#ksef-connecting")
    refute render(view) =~ "stamp-press"
    # The tab of the method that was used stays open.
    assert has_element?(view, "#ksef-certificate-form")
    assert has_element?(view, "#ksef-skip")
  end

  test "back from KSeF leads to the NIP, and back from the bank to KSeF" do
    {conn, _token, draft} = draft_at_ksef()
    Ash.Seed.update!(draft, %{ksef_state: :skipped, last_step: :ksef})
    {:ok, view, _html} = live(conn, "/rejestracja/bank")

    view |> element("#bank-back") |> render_click()
    assert_patch(view, "/rejestracja/ksef")
    assert has_element?(view, "#ksef-request-form")

    view |> element("#ksef-back") |> render_click()
    assert_patch(view, "/rejestracja/nip")
    assert has_element?(view, "#nip-form")
  end

  test "a visitor who goes back before the stamp moves on stays where they went" do
    {conn, _token, draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")
    answer(view, draft, %{ksef_state: :connected})
    assert render(view) =~ "stamp-press"

    view |> element("#ksef-back") |> render_click()
    assert_patch(view, "/rejestracja/nip")

    send(view.pid, @go_on)
    assert has_element?(view, "#nip-form")
  end

  test "after KSeF connects, the stamp takes the visitor on to the bank once" do
    {conn, token, draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")

    answer(view, draft, %{ksef_state: :connected})
    # Another word of the connected draft does not press the stamp again.
    send(view.pid, {:onboarding_draft_changed, %{id: draft.id}})
    assert render(view) =~ "stamp-press"
    assert {:ok, %{last_step: :ksef}} = Core.get_onboarding_draft(token)

    send(view.pid, @go_on)
    assert_patch(view, "/rejestracja/bank")
    assert has_element?(view, "#bank-back")
  end

  test "a connected step entered again stays, and its button goes on" do
    {conn, _token, draft} = draft_at_ksef()
    Ash.Seed.update!(draft, %{ksef_state: :connected, last_step: :bank})
    {:ok, view, _html} = live(conn, "/rejestracja/bank")

    view |> element("#bank-back") |> render_click()
    assert_patch(view, "/rejestracja/ksef")
    refute render(view) =~ "stamp-press"

    view |> element("#ksef-continue") |> render_click()
    assert_patch(view, "/rejestracja/bank")
  end

  test "a second press of the skip does not skip the bank too" do
    {conn, token, _draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")

    view |> element("#ksef-skip") |> render_click()
    assert_patch(view, "/rejestracja/bank")
    render_click(view, "pomin", %{"step" => "ksef"})

    assert has_element?(view, "#bank-skip")
    assert {:ok, %{bank_state: :none}} = Core.get_onboarding_draft(token)
  end

  defp upload_certificate(view, certificate, key) do
    input =
      file_input(view, "#ksef-certificate-form", :ksef_credentials, [
        %{name: "pieczec.crt", content: certificate, type: "application/x-x509-ca-cert"},
        %{name: "pieczec.key", content: key, type: "application/octet-stream"}
      ])

    render_upload(input, "pieczec.crt")
    render_upload(input, "pieczec.key")
  end

  defp submit_certificate(view, password) do
    view
    |> form("#ksef-certificate-form", %{"private_key_password" => password})
    |> render_submit()
  end

  defp upload_request(view, xml) do
    input =
      file_input(view, "#ksef-request-form", :signed_request, [
        %{name: "wniosek.xml", content: xml, type: "text/xml"}
      ])

    render_upload(input, "wniosek.xml")
    view |> form("#ksef-request-form") |> render_submit()
  end

  # KSeF signs in whoever presents a certificate: the test environment takes the self-signed seal.
  defp stub_certificate_login do
    Req.Test.stub(:ksef_api, fn conn ->
      case conn.request_path do
        "/auth/challenge" ->
          Req.Test.json(conn, %{"challenge" => "challenge", "timestamp" => "2026-01-01T00:00:00Z"})

        "/auth/xades-signature" ->
          conn
          |> Plug.Conn.put_status(202)
          |> Req.Test.json(%{
            "referenceNumber" => "ref",
            "authenticationToken" => %{"token" => "temporary"}
          })

        "/auth/rev2/ref" ->
          Req.Test.json(conn, %{"status" => %{"code" => 200}})

        "/auth/token/redeem" ->
          Req.Test.json(conn, %{
            "accessToken" => %{"token" => jwt(900)},
            "refreshToken" => %{"token" => jwt(86_400)}
          })
      end
    end)
  end
end
