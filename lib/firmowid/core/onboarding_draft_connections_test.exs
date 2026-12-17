defmodule Firmowid.Core.OnboardingDraftConnectionsTest do
  @moduledoc false

  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures, only: [unique_user_email: 0, valid_user_password: 0]
  import Firmowid.Ksef.KsefTestHelpers, only: [company_seal: 1, jwt: 1]

  alias Firmowid.Analysis.IndustryTemplate
  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Ksef.Credential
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
      Core.update_onboarding_draft!(draft, %{
        skipped_steps: [:ksef, :bank],
        ksef_state: :skipped,
        bank_state: :skipped
      })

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
      Core.update_onboarding_draft!(draft, %{skipped_steps: [:ksef], ksef_state: :skipped})
    end)

    Oban.Testing.with_testing_mode(:manual, fn ->
      Core.connect_onboarding_ksef_with_certificate!(draft, certificate, private_key, nil)
      Oban.drain_queue(queue: :ksef_sessions)
    end)

    assert %{ksef_state: :skipped} = Core.get_onboarding_draft!(@token)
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

        # Only the verification job runs: the session job it leaves is not drained.
        Oban.drain_queue(queue: :ksef_sessions)
        organization
      end)

    assert %Credential{auth_type: :certificate} =
             Credential.get_internal!(scope: ksef_scope(organization))

    assert draft_gone?(draft)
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

  defp complete_draft do
    Core.start_onboarding_draft!(%{
      token: @token,
      nip: @nip,
      name: "Acme Sp. z o.o.",
      address: "ul. Testowa 1, 00-001 Warszawa",
      legal_form: :limited_company,
      email: "kontakt@acme.example",
      industry: hd(IndustryTemplate.industries()),
      last_step: :plan
    })
  end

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

        "/auth/ref" ->
          Req.Test.json(conn, %{"status" => %{"code" => 200}})

        "/auth/token/redeem" ->
          Req.Test.json(conn, %{
            "accessToken" => %{"token" => jwt(900)},
            "refreshToken" => %{"token" => jwt(86_400)}
          })
      end
    end)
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
