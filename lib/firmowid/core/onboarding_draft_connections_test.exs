defmodule Firmowid.Core.OnboardingDraftConnectionsTest do
  @moduledoc false

  use Firmowid.DataCase, async: false

  import Ecto.Query

  import Firmowid.AccountsFixtures,
    only: [admin_fixture: 0, unique_user_email: 0, valid_user_password: 0]

  import Firmowid.Ksef.KsefTestHelpers, only: [company_seal: 1, jwt: 1]

  alias Firmowid.Core
  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Core.OnboardingDraft.Token
  alias Firmowid.Core.Workers.ExpungeExpiredOnboardingDraftsWorker
  alias Firmowid.Finances
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Credential
  alias Firmowid.OnboardingFixtures
  alias Firmowid.Repo
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @token String.duplicate("c", 43)
  @nip "9991792098"
  @requisition_id "0b6c0f6e-5d0e-4b1f-9a5c-3f1f6a9c1d11"

  setup do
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

  test "a company founded with KSeF and the bank skipped gets neither connection" do
    draft = complete_draft()

    draft =
      draft |> Core.skip_onboarding_ksef!() |> Core.skip_onboarding_bank!()

    user = new_user()

    assert {:ok, %{organization: organization, ksef_state: :skipped, bank_state: :skipped}} =
             Core.finalize_onboarding_draft(draft.id, user, actor: user)

    assert Credential.get_internal!(scope: ksef_scope(organization)) == nil
    assert Finances.list_requisitions!(scope: bank_scope(organization)) == []
    assert draft_gone?(draft)
  end

  test "skipping KSeF while its connection is running keeps the draft skipped" do
    {certificate, private_key} = company_seal(@nip)
    draft = complete_draft()

    stub_ksef(fn ->
      Core.skip_onboarding_ksef!(Core.get_onboarding_draft!(@token))
    end)

    Oban.Testing.with_testing_mode(:manual, fn ->
      Core.connect_onboarding_ksef_with_certificate!(draft, certificate, private_key, nil)
      Oban.drain_queue(queue: :ksef_sessions)
    end)

    assert {:ok, %{ksef_state: :skipped, ksef_attempt: nil, ksef_auth_type: nil, ksef_credentials: nil}} =
             Core.get_onboarding_draft_for_connection(draft.id, scope: connection_scope())
  end

  test "a company founded while KSeF is answering gets the connection" do
    {certificate, private_key} = company_seal(@nip)
    draft = complete_draft()
    user = new_user()

    stub_ksef(fn ->
      {:ok, %{organization: organization}} =
        Core.finalize_onboarding_draft(draft.id, user, actor: user)

      send(self(), {:founded, organization})
    end)

    Oban.Testing.with_testing_mode(:manual, fn ->
      Core.connect_onboarding_ksef_with_certificate!(draft, certificate, private_key, nil)
      Oban.drain_queue(queue: :ksef_sessions)
    end)

    assert_received {:founded, organization}
    assert %Credential{} = Credential.get_internal!(scope: ksef_scope(organization))
    assert draft_gone?(draft)
  end

  test "a company that is not a VAT payer starts exempt under art. 113" do
    draft = Core.update_onboarding_draft!(complete_draft(), %{is_vat_payer: false})
    user = new_user()

    assert {:ok, %{organization: organization}} =
             Core.finalize_onboarding_draft(draft.id, user, actor: user)

    assert organization.vat_exemption_type == :art_113
  end

  test "another account's user does not found the company of the actor" do
    draft = complete_draft()

    assert {:ok, %{error: :not_yours}} =
             Core.finalize_onboarding_draft(draft.id, new_user(), actor: new_user())

    refute draft_gone?(draft)
  end

  test "a KSeF connection that finishes after the company was founded is handed to it" do
    {certificate, private_key} = company_seal(@nip)
    stub_ksef()
    draft = complete_draft()
    user = new_user()

    organization =
      Oban.Testing.with_testing_mode(:manual, fn ->
        draft =
          Core.connect_onboarding_ksef_with_certificate!(draft, certificate, private_key, nil)

        assert draft.ksef_state == :connecting

        {:ok, %{organization: organization, ksef_state: :connecting}} =
          Core.finalize_onboarding_draft(draft.id, user, actor: user)

        refute draft_gone?(draft)
        assert Credential.get_internal!(scope: ksef_scope(organization)) == nil

        # A page still open on the draft changes nothing of the attempt that goes to the company.
        assert {:error, _stale} =
                 Core.update_onboarding_draft(draft, %{nip: "5261040828", step: :company})

        # Only the verification job runs: the session job it leaves is not drained.
        Oban.drain_queue(queue: :ksef_sessions)
        organization
      end)

    assert %Credential{auth_type: :certificate} =
             Credential.get_internal!(scope: ksef_scope(organization))

    assert draft_gone?(draft)
  end

  test "a page left open on the NIP before the draft got another one does not start KSeF for it" do
    {certificate, private_key} = company_seal(@nip)
    draft = complete_draft()
    Core.update_onboarding_draft!(draft, %{nip: "5261040828", step: :company})

    assert {:error, _stale} =
             Core.connect_onboarding_ksef_with_certificate(draft, certificate, private_key, nil)

    assert %{ksef_state: :none, ksef_attempt: nil} = Core.get_onboarding_draft!(@token)
  end

  test "giving an attempt up drops it, and its job records nothing, not even beside a new attempt with the same NIP" do
    {certificate, private_key} = company_seal(@nip)
    stub_ksef()
    draft = complete_draft()

    Oban.Testing.with_testing_mode(:manual, fn ->
      draft = Core.connect_onboarding_ksef_with_certificate!(draft, certificate, private_key, nil)
      assert %{ksef_state: :connecting, ksef_attempt: first} = draft
      assert first

      draft = Core.restart_onboarding_ksef!(draft)
      assert %{ksef_state: :none, ksef_attempt: nil, ksef_auth_type: nil} = draft

      # The same NIP tried again, while the job of the first attempt still waits: it is told apart.
      draft = Core.connect_onboarding_ksef_with_certificate!(draft, certificate, private_key, nil)
      assert %{ksef_state: :connecting, ksef_attempt: second} = draft
      refute second == first

      assert %{success: 1, cancelled: 1} = Oban.drain_queue(queue: :ksef_sessions)
      assert %{ksef_state: :connected, ksef_attempt: ^second} = Core.get_onboarding_draft!(@token)
    end)
  end

  test "an outcome that comes in after the attempt was given up is not recorded, nor over a new attempt" do
    {certificate, private_key} = company_seal(@nip)
    draft = complete_draft()

    Oban.Testing.with_testing_mode(:manual, fn ->
      connect = &Core.connect_onboarding_ksef_with_certificate!(&1, certificate, private_key, nil)

      # KSeF refuses the certificate, but only after the visitor gave the attempt up.
      Req.Test.stub(:ksef_api, fn conn ->
        Core.restart_onboarding_ksef!(Core.get_onboarding_draft!(@token))
        conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{})
      end)

      connect.(draft)
      assert %{success: 1} = Oban.drain_queue(queue: :ksef_sessions)
      assert %{ksef_state: :none, ksef_failure: nil} = Core.get_onboarding_draft!(@token)

      # And after a new attempt was started in its place.
      Req.Test.stub(:ksef_api, fn conn ->
        draft =
          Core.restart_onboarding_ksef!(Core.get_onboarding_draft!(@token))

        connect.(draft)
        conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{})
      end)

      first = connect.(Core.get_onboarding_draft!(@token))
      assert %{success: 1} = Oban.drain_queue(queue: :ksef_sessions)

      assert %{ksef_state: :connecting, ksef_failure: nil, ksef_attempt: attempt} =
               Core.get_onboarding_draft!(@token)

      refute attempt == first.ksef_attempt
    end)
  end

  test "KSeF and the bank connected before the login belong to the company founded after it" do
    {certificate, private_key} = company_seal(@nip)
    stub_ksef()
    stub_gocardless()

    draft = complete_draft()
    Core.subscribe_onboarding_draft(draft.id)

    # The visitor's job signs in to KSeF with the uploaded files, which is the check of step 06.
    draft = Core.connect_onboarding_ksef_with_certificate!(draft, certificate, private_key, nil)
    assert %Ash.ForbiddenField{} = draft.ksef_credentials
    assert_receive {:onboarding_draft_changed, %{ksef_state: :connected}}

    link =
      Core.start_onboarding_bank!(
        draft,
        "SANDBOXFINANCE_SFIN0000",
        90,
        "https://firmowid.example/rejestracja/bank/powrot"
      )

    assert link == "https://bank.example/login"

    # GoCardless brings the visitor back with the requisition alone: no cookie, no token.
    assert %{bank_state: :connected} = Core.handle_onboarding_bank_return!(@requisition_id)
    assert %{ksef_state: :connected, bank_state: :connected} = Core.get_onboarding_draft!(@token)

    user = new_user()

    organization =
      Oban.Testing.with_testing_mode(:manual, fn ->
        {:ok, %{organization: organization, ksef_state: :connected, bank_state: :connected}} =
          Core.finalize_onboarding_draft(draft.id, user, actor: user)

        organization
      end)

    credential = Credential.get_internal!(scope: ksef_scope(organization))
    assert credential.status == :authenticating
    assert credential.auth_type == :certificate
    assert %{"certificate" => stored} = Jason.decode!(credential.credentials)
    assert String.trim_trailing(stored) == String.trim_trailing(certificate)

    assert [%{id: @requisition_id, status: :pending}] =
             Finances.list_requisitions!(scope: bank_scope(organization))

    assert draft_gone?(draft)
  end

  test "the document signed with Profil Zaufany takes the draft to a certificate KSeF issues, and the company gets it" do
    stub_ksef()
    draft = complete_draft()

    unsigned = Core.request_onboarding_ksef_document!(draft)
    draft = Core.get_onboarding_draft!(@token)
    assert draft.ksef_challenge == "challenge"

    Core.connect_onboarding_ksef_with_signed_document!(draft, sign(unsigned))

    assert %{ksef_state: :connected, ksef_auth_type: :generated_certificate, ksef_failure: nil} =
             Core.get_onboarding_draft!(@token)

    user = new_user()

    organization =
      Oban.Testing.with_testing_mode(:manual, fn ->
        {:ok, %{organization: organization, ksef_state: :connected}} =
          Core.finalize_onboarding_draft(draft.id, user, actor: user)

        organization
      end)

    credential = Credential.get_internal!(scope: ksef_scope(organization))
    assert credential.auth_type == :generated_certificate

    assert %{"certificate" => certificate, "private_key" => private_key} =
             Jason.decode!(credential.credentials)

    assert {:ok, _certificate} = X509.Certificate.from_pem(certificate)
    assert {:ok, _key} = X509.PrivateKey.from_pem(private_key)
    assert draft_gone?(draft)
  end

  test "a request signed too late is refused once, and a newly downloaded one connects" do
    stub_ksef()
    draft = complete_draft()
    late = sign(Core.request_onboarding_ksef_document!(draft))

    Req.Test.stub(:ksef_api, fn conn ->
      conn
      |> Plug.Conn.put_status(400)
      |> Req.Test.json(%{
        "exception" => %{
          "exceptionDetailList" => [
            %{
              "exceptionCode" => 21_111,
              "exceptionDescription" => "Nieprawidłowe wyzwanie autoryzacyjne."
            }
          ]
        }
      })
    end)

    Oban.Testing.with_testing_mode(:manual, fn ->
      Core.connect_onboarding_ksef_with_signed_document!(Core.get_onboarding_draft!(@token), late)
      assert %{cancelled: 1, failure: 0} = Oban.drain_queue(queue: :ksef_sessions)
    end)

    assert %{ksef_state: :failed, ksef_failure: :request_expired, ksef_challenge: nil} =
             draft = Core.get_onboarding_draft!(@token)

    stub_ksef()
    signed = sign(Core.request_onboarding_ksef_document!(draft))
    Core.connect_onboarding_ksef_with_signed_document!(Core.get_onboarding_draft!(@token), signed)

    assert %{ksef_state: :connected, ksef_failure: nil} = Core.get_onboarding_draft!(@token)
  end

  test "a connection that fails after the company was founded leaves the company without a credential and no draft behind" do
    {certificate, private_key} = company_seal(@nip)
    draft = complete_draft()
    user = new_user()

    organization =
      Oban.Testing.with_testing_mode(:manual, fn ->
        draft =
          Core.connect_onboarding_ksef_with_certificate!(draft, certificate, private_key, nil)

        {:ok, %{organization: organization, ksef_state: :connecting}} =
          Core.finalize_onboarding_draft(draft.id, user, actor: user)

        refute draft_gone?(draft)

        # KSeF refuses the certificate, but only after the company stands.
        Req.Test.stub(:ksef_api, fn conn ->
          conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{})
        end)

        assert %{cancelled: 1} = Oban.drain_queue(queue: :ksef_sessions)

        organization
      end)

    assert Credential.get_internal!(scope: ksef_scope(organization)) == nil
    assert draft_gone?(draft)

    owner = Scope.new!(Core.load_member(user, organization.id), organization.id)
    refute Ksef.connected?(owner)
  end

  test "a signed-in owner adding another company gets KSeF on the new company only" do
    {certificate, private_key} = company_seal(@nip)
    stub_ksef()
    owner = admin_fixture()
    old_organization = %{id: owner.member.organization_id}
    InvoicingFixtures.connect_ksef!(old_organization.id)
    old = Credential.get_internal!(scope: ksef_scope(old_organization))

    draft = complete_draft(%{user_id: owner.id})
    Core.connect_onboarding_ksef_with_certificate!(draft, certificate, private_key, nil)
    assert %{ksef_state: :connected} = Core.get_onboarding_draft!(@token)

    organization =
      Oban.Testing.with_testing_mode(:manual, fn ->
        {:ok, %{organization: organization}} =
          Core.finalize_onboarding_draft(draft.id, owner, actor: owner)

        organization
      end)

    refute organization.id == old_organization.id

    assert %Credential{auth_type: :certificate} =
             Credential.get_internal!(scope: ksef_scope(organization))

    assert %Credential{id: old_id, auth_type: :token} =
             Credential.get_internal!(scope: ksef_scope(old_organization))

    assert old_id == old.id
  end

  test "the draft of one account is not founded by another, and its KSeF goes to no company" do
    {certificate, private_key} = company_seal(@nip)
    stub_ksef()
    owner = admin_fixture()
    other = new_user()

    draft = complete_draft(%{user_id: owner.id})
    Core.connect_onboarding_ksef_with_certificate!(draft, certificate, private_key, nil)

    assert {:ok, %{error: :not_yours}} =
             Core.finalize_onboarding_draft(draft.id, other, actor: other)

    refute draft_gone?(draft)
    assert %{ksef_state: :connected} = Core.get_onboarding_draft!(@token)

    refute Repo.exists?(from(credential in "ksef_credentials", where: credential.auth_type == "certificate"))
  end

  test "a changed NIP voids a connected KSeF with its certificate, and the company founded next has none" do
    {certificate, private_key} = company_seal(@nip)
    stub_ksef()
    draft = complete_draft()
    Core.connect_onboarding_ksef_with_certificate!(draft, certificate, private_key, nil)
    assert %{ksef_state: :connected} = draft = Core.get_onboarding_draft!(@token)

    draft = Core.update_onboarding_draft!(draft, %{nip: "5261040828"})
    assert %{ksef_state: :none, ksef_attempt: nil, ksef_auth_type: nil, ksef_failure: nil} = draft

    # The certificate itself is gone, not only hidden: the actor that carries it sees nothing.
    assert {:ok, %{ksef_state: :none, ksef_credentials: nil}} =
             Core.get_onboarding_draft_for_connection(draft.id, scope: connection_scope())

    # The later answers went with the NIP: the visitor gives them again, and skips KSeF's step this time.
    draft =
      OnboardingFixtures.put_onboarding_draft!(draft, %{
        ksef_state: :skipped,
        last_step: :plan
      })

    user = new_user()

    organization =
      Oban.Testing.with_testing_mode(:manual, fn ->
        {:ok, %{organization: organization, ksef_state: :skipped}} =
          Core.finalize_onboarding_draft(draft.id, user, actor: user)

        organization
      end)

    assert organization.nip == "5261040828"
    assert Credential.get_internal!(scope: ksef_scope(organization)) == nil
  end

  test "a changed NIP voids a connection still under way, and the job of the earlier NIP records nothing" do
    {certificate, private_key} = company_seal(@nip)
    stub_ksef()
    draft = complete_draft()

    Oban.Testing.with_testing_mode(:manual, fn ->
      draft = Core.connect_onboarding_ksef_with_certificate!(draft, certificate, private_key, nil)
      assert draft.ksef_state == :connecting

      draft = Core.update_onboarding_draft!(draft, %{nip: "5261040828"})
      assert %{ksef_state: :none, ksef_attempt: nil} = draft

      assert %{cancelled: 1} = Oban.drain_queue(queue: :ksef_sessions)
      assert %{ksef_state: :none, ksef_failure: nil} = Core.get_onboarding_draft!(@token)
    end)
  end

  test "a draft that expires takes the KSeF certificate it held with it" do
    {certificate, private_key} = company_seal(@nip)
    stub_ksef()
    draft = complete_draft()
    Core.connect_onboarding_ksef_with_certificate!(draft, certificate, private_key, nil)
    assert %{ksef_state: :connected} = Core.get_onboarding_draft!(@token)

    Repo.update_all(
      from(d in OnboardingDraft, where: d.token_hash == ^Token.hash(@token)),
      set: [last_activity_at: DateTime.shift(DateTime.utc_now(), day: -31)]
    )

    assert {:ok, nil} = Core.get_onboarding_draft(@token)
    refute draft_gone?(draft)

    assert :ok = ExpungeExpiredOnboardingDraftsWorker.perform(%Oban.Job{})

    assert draft_gone?(draft)
  end

  test "the certificate of a draft is read only by the actors that carry it to the company" do
    {certificate, private_key} = company_seal(@nip)
    stub_ksef()
    draft = complete_draft()
    Core.connect_onboarding_ksef_with_certificate!(draft, certificate, private_key, nil)

    # The visitor, who holds the token, and a system actor of another role see the state, never the certificate.
    assert {:ok, %{ksef_state: :connected, ksef_credentials: %Ash.ForbiddenField{}}} =
             Core.get_onboarding_draft(@token)

    other_role = %Scope{actor: %SystemActor{org_id: nil, role: :ksef_session}, tenant: nil}

    assert {:ok, %{ksef_credentials: %Ash.ForbiddenField{}}} =
             Core.get_onboarding_draft(@token, scope: other_role)

    assert {:ok, %{ksef_credentials: credentials}} =
             Core.get_onboarding_draft_for_connection(draft.id, scope: connection_scope())

    assert %{"certificate" => _certificate} = Jason.decode!(credentials)

    # Nobody lists the drafts, and no other token opens this one.
    assert {:error, %Ash.Error.Forbidden{}} = Core.read_onboarding_drafts()
    assert {:ok, nil} = Core.get_onboarding_draft(String.duplicate("d", 43))
  end

  defp complete_draft(attrs \\ %{}) do
    OnboardingFixtures.onboarding_draft!(
      Map.merge(
        %{
          token: @token,
          nip: @nip,
          name: "Acme Sp. z o.o.",
          address: "ul. Testowa 1, 00-001 Warszawa",
          legal_form: :limited_company,
          last_step: :plan
        },
        attrs
      )
    )
  end

  defp connection_scope, do: %Scope{actor: %SystemActor{org_id: nil, role: :onboarding_connection}, tenant: nil}

  defp new_user do
    Core.register_with_password!(%{email: unique_user_email(), password: valid_user_password()},
      authorize?: false,
      actor: %{}
    )
  end

  defp draft_gone?(draft) do
    scope = %Scope{actor: %SystemActor{org_id: nil, role: :onboarding_connection}, tenant: nil}
    Core.get_onboarding_draft_for_connection(draft.id, scope: scope) == {:ok, nil}
  end

  defp ksef_scope(organization),
    do: %Scope{actor: %SystemActor{org_id: organization.id, role: :ksef_session}, tenant: organization.id}

  defp bank_scope(organization),
    do: %Scope{actor: %SystemActor{org_id: organization.id, role: :bank_sync}, tenant: organization.id}

  defp sign(unsigned), do: String.replace(unsigned, "</AuthTokenRequest>", "<Signature/></AuthTokenRequest>")

  defp stub_ksef(on_challenge \\ fn -> :ok end) do
    Req.Test.stub(:ksef_api, fn conn ->
      case conn.request_path do
        "/auth/challenge" ->
          on_challenge.()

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

        _certificate_enrollment ->
          enrollment_response(conn)
      end
    end)
  end

  # The Profil Zaufany path: the certificate KSeF issues once signed in.
  defp enrollment_response(conn) do
    case conn.request_path do
      "/certificates/limits" ->
        Req.Test.json(conn, %{
          "canRequest" => true,
          "certificate" => %{"remaining" => 1},
          "enrollment" => %{"remaining" => 1}
        })

      "/certificates/enrollments/data" ->
        Req.Test.json(conn, %{
          "commonName" => "Acme Test",
          "surname" => "Test",
          "serialNumber" => "6161525811",
          "countryName" => "PL",
          "organizationName" => "Acme",
          "givenName" => "Kira",
          "uniqueIdentifier" => "test-id",
          "organizationIdentifier" => "VATPL-6161525811"
        })

      "/certificates/enrollments" ->
        conn |> Plug.Conn.put_status(202) |> Req.Test.json(%{"referenceNumber" => "enrollment"})

      "/certificates/enrollments/enrollment" ->
        Req.Test.json(conn, %{
          "status" => %{"code" => 200},
          "certificateSerialNumber" => "serial"
        })

      "/certificates/retrieve" ->
        {issued, _key} = company_seal(@nip)

        der =
          issued |> X509.Certificate.from_pem!() |> X509.Certificate.to_der() |> Base.encode64()

        Req.Test.json(conn, %{"certificates" => [%{"certificate" => der}]})
    end
  end

  defp stub_gocardless do
    Req.Test.stub(:bank_data_requisition, fn conn ->
      case {conn.method, conn.request_path} do
        {"POST", "/api/v2/agreements/enduser/"} ->
          Req.Test.json(conn, %{"id" => "agreement-1"})

        {"POST", "/api/v2/requisitions/"} ->
          Req.Test.json(conn, %{"id" => @requisition_id, "link" => "https://bank.example/login"})

        {"GET", "/api/v2/requisitions/" <> @requisition_id} ->
          Req.Test.json(conn, %{"status" => "LN", "accounts" => []})
      end
    end)
  end
end
