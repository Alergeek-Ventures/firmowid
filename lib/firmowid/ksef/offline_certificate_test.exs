defmodule Firmowid.Ksef.OfflineCertificateTest do
  @moduledoc false

  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures

  import Firmowid.Ksef.KsefTestHelpers,
    only: [jwt: 1, company_seal: 1, certificate_credentials: 2, random_nip: 0]

  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.CredentialMetadata
  alias Firmowid.Ksef.OfflineCertificate
  alias Firmowid.Ksef.Services.ApiClient
  alias Firmowid.Ksef.Workers.CertificateEnrollmentWorker
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @moduletag capture_log: true

  setup do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    original_config = Application.fetch_env!(:firmowid, :ksef)
    on_exit(fn -> Application.put_env(:firmowid, :ksef, original_config) end)

    %{
      organization_id: organization_id,
      admin_scope: %Scope{actor: admin, tenant: organization_id},
      scope: %Scope{
        actor: %SystemActor{org_id: organization_id, role: :ksef_session},
        tenant: organization_id
      },
      original_config: original_config
    }
  end

  describe "with KSeF stubbed" do
    setup %{organization_id: organization_id, original_config: original_config} do
      Application.put_env(
        :firmowid,
        :ksef,
        Keyword.merge(original_config,
          base_url: "https://ksef.example",
          request_options: [plug: {Req.Test, :ksef_offline_certificate_api}, retry: false]
        )
      )

      Cachex.put(:ksef, {:access_token, organization_id}, jwt(3_600))
      on_exit(fn -> Cachex.del(:ksef, {:access_token, organization_id}) end)
    end

    test "refuses offline mode for a connection by KSeF token", %{
      organization_id: organization_id,
      admin_scope: admin_scope,
      scope: scope
    } do
      Ash.Seed.seed!(Credential, %{
        organization_id: organization_id,
        status: :working,
        auth_type: :token,
        credentials: "token"
      })

      assert {:error, %Ash.Error.Invalid{errors: [error]}} =
               OfflineCertificate.request(scope: admin_scope)

      assert error.message == "Offline mode needs a KSeF connection with a certificate."
      assert OfflineCertificate.get!(scope: scope) == nil
    end

    test "issues an Offline certificate and keeps its key from the admin", %{
      organization_id: organization_id,
      admin_scope: admin_scope,
      scope: scope
    } do
      seed_certificate_credential(organization_id)
      {issued, _key} = certificate_material("Issued offline certificate")
      test_process = self()

      Req.Test.stub(
        :ksef_offline_certificate_api,
        &offline_enrollment_response(&1, issued, test_process)
      )

      Oban.Testing.with_testing_mode(:manual, fn ->
        assert {:ok, %OfflineCertificate{requested_at: %DateTime{}}} =
                 OfflineCertificate.request(scope: admin_scope)

        assert :ok =
                 perform_job(
                   CertificateEnrollmentWorker,
                   enqueued_args("request_offline_certificate")
                 )

        assert :ok =
                 perform_job(
                   CertificateEnrollmentWorker,
                   enqueued_args("poll_offline_certificate")
                 )
      end)

      stored = OfflineCertificate.get!(scope: scope)
      assert stored.requested_at == nil
      assert stored.expires_on == CredentialMetadata.valid_until(issued)

      assert %{"certificate" => certificate, "private_key" => private_key} =
               Jason.decode!(stored.certificate)

      assert String.trim_trailing(certificate) == String.trim_trailing(issued)
      # The key kept is the one KSeF certified: the CSR carried its public half.
      assert_received {:csr_public_key, csr_public_key}
      assert public_key(private_key) == csr_public_key

      assert %Ash.ForbiddenField{} = OfflineCertificate.get!(scope: admin_scope).certificate
    end

    test "cancels a job whose request was replaced", %{
      organization_id: organization_id,
      admin_scope: admin_scope
    } do
      seed_certificate_credential(organization_id)
      Req.Test.stub(:ksef_offline_certificate_api, fn _ -> flunk("stale job reached KSeF") end)

      Oban.Testing.with_testing_mode(:manual, fn ->
        OfflineCertificate.request!(scope: admin_scope)

        assert {:cancel, :stale_offline_certificate_request} =
                 perform_job(CertificateEnrollmentWorker, %{
                   "action" => "request_offline_certificate",
                   "organization_id" => organization_id,
                   "requested_at" => DateTime.to_iso8601(~U[2026-01-01 00:00:00.000000Z])
                 })
      end)
    end

    test "a first request that finally fails leaves offline mode off", %{
      organization_id: organization_id,
      admin_scope: admin_scope,
      scope: scope
    } do
      seed_certificate_credential(organization_id)
      Req.Test.stub(:ksef_offline_certificate_api, &Plug.Conn.send_resp(&1, 500, ""))

      Oban.Testing.with_testing_mode(:manual, fn ->
        OfflineCertificate.request!(scope: admin_scope)
        args = enqueued_args("request_offline_certificate")

        assert {:error, _reason} = perform_job(CertificateEnrollmentWorker, args, attempt: 1)
        assert %OfflineCertificate{} = OfflineCertificate.get!(scope: scope)

        assert {:error, _reason} = perform_job(CertificateEnrollmentWorker, args, attempt: 5)
        assert OfflineCertificate.get!(scope: scope) == nil
      end)
    end

    test "a first request is accepted while the connection rolls its certificate over", %{
      organization_id: organization_id,
      admin_scope: admin_scope
    } do
      credential = seed_certificate_credential(organization_id)
      Ash.Seed.update!(credential, %{status: :refreshing})

      Oban.Testing.with_testing_mode(:manual, fn ->
        assert {:ok, %OfflineCertificate{credential_id: credential_id}} =
                 OfflineCertificate.request(scope: admin_scope)

        assert credential_id == credential.id
      end)
    end

    test "the renewal trigger skips an expired connection", %{
      organization_id: organization_id,
      scope: scope
    } do
      credential = seed_certificate_credential(organization_id)

      Ash.Seed.seed!(OfflineCertificate, %{
        organization_id: organization_id,
        credential_id: credential.id,
        certificate: "{}",
        expires_on: Date.add(Date.utc_today(), 10)
      })

      Oban.Testing.with_testing_mode(:manual, fn ->
        expired = Ash.Seed.update!(credential, %{expires_on: Date.add(Date.utc_today(), -1)})
        AshOban.schedule_and_run_triggers({OfflineCertificate, :renew}, drain_queues?: true)
        assert OfflineCertificate.get!(scope: scope).requested_at == nil

        Ash.Seed.update!(expired, %{expires_on: Date.add(Date.utc_today(), 300)})
        AshOban.schedule_and_run_triggers({OfflineCertificate, :renew}, drain_queues?: true)
        assert %DateTime{} = OfflineCertificate.get!(scope: scope).requested_at
      end)
    end

    test "a final failed poll stores a certificate KSeF issued meanwhile", %{
      organization_id: organization_id,
      admin_scope: admin_scope,
      scope: scope
    } do
      seed_certificate_credential(organization_id)
      {issued, _key} = certificate_material("Issued offline certificate")
      stub_issued_after_failed_retrieval(issued, 1)

      Oban.Testing.with_testing_mode(:manual, fn ->
        poll_args = request_and_enqueue_poll(admin_scope)

        assert :ok = perform_job(CertificateEnrollmentWorker, poll_args, attempt: 5)
      end)

      stored = OfflineCertificate.get!(scope: scope)
      assert stored.requested_at == nil
      assert stored.expires_on == CredentialMetadata.valid_until(issued)
    end

    test "a final failed poll revokes a certificate it cannot store", %{
      organization_id: organization_id,
      admin_scope: admin_scope,
      scope: scope
    } do
      seed_certificate_credential(organization_id)
      {issued, _key} = certificate_material("Issued offline certificate")
      stub_issued_after_failed_retrieval(issued, :always)

      Oban.Testing.with_testing_mode(:manual, fn ->
        poll_args = request_and_enqueue_poll(admin_scope)

        assert {:error, _reason} = perform_job(CertificateEnrollmentWorker, poll_args, attempt: 5)
      end)

      assert_received :revoked_offline_serial
      assert OfflineCertificate.get!(scope: scope) == nil
    end

    test "a renewal that finally fails keeps the current certificate", %{
      organization_id: organization_id,
      scope: scope
    } do
      credential = seed_certificate_credential(organization_id)
      {current, key} = certificate_material("Current offline certificate")
      current_credentials = certificate_credentials(current, key)

      Ash.Seed.seed!(OfflineCertificate, %{
        organization_id: organization_id,
        credential_id: credential.id,
        certificate: current_credentials,
        expires_on: Date.add(Date.utc_today(), 10)
      })

      Req.Test.stub(:ksef_offline_certificate_api, &Plug.Conn.send_resp(&1, 500, ""))

      Oban.Testing.with_testing_mode(:manual, fn ->
        [scope: scope] |> OfflineCertificate.get!() |> OfflineCertificate.renew!(scope: scope)
        args = enqueued_args("request_offline_certificate")

        assert {:error, _reason} = perform_job(CertificateEnrollmentWorker, args, attempt: 5)
      end)

      kept = OfflineCertificate.get!(scope: scope)
      assert kept.requested_at == nil
      assert kept.certificate == current_credentials
    end
  end

  describe "against the KSeF test environment" do
    @describetag external: :keyless

    # KSeF test accepts a self-signed company seal for any valid NIP; a fresh NIP per run keeps
    # clear of its per-taxpayer certificate limits.
    @tag timeout: 180_000
    test "issues an Offline certificate KSeF signs for non-repudiation", %{
      organization_id: organization_id,
      admin_scope: admin_scope,
      scope: scope,
      original_config: original_config
    } do
      Application.put_env(:firmowid, :ksef, Keyword.put(original_config, :request_options, []))
      nip = random_nip()
      {seal, seal_key} = company_seal(nip)

      assert {:ok, %{access_token: access_token}} =
               ApiClient.auth_with_ksef_certificate(nip, seal, seal_key, nil)

      Cachex.put(:ksef, {:access_token, organization_id}, access_token)
      on_exit(fn -> Cachex.del(:ksef, {:access_token, organization_id}) end)

      Ash.Seed.seed!(Credential, %{
        organization_id: organization_id,
        status: :working,
        auth_type: :certificate,
        credentials: certificate_credentials(seal, seal_key)
      })

      Oban.Testing.with_testing_mode(:manual, fn ->
        OfflineCertificate.request!(scope: admin_scope)

        assert :ok =
                 perform_job(
                   CertificateEnrollmentWorker,
                   enqueued_args("request_offline_certificate")
                 )

        poll_until_issued(enqueued_args("poll_offline_certificate"), 30)
      end)

      stored = OfflineCertificate.get!(scope: scope)

      %{"certificate" => certificate, "private_key" => private_key} =
        Jason.decode!(stored.certificate)

      x509 = X509.Certificate.from_pem!(certificate)
      assert public_key(private_key) == X509.Certificate.public_key(x509)

      assert {:Extension, _oid, _critical, key_usage} =
               X509.Certificate.extension(x509, :key_usage)

      assert :nonRepudiation in key_usage
      assert stored.expires_on == CredentialMetadata.valid_until(certificate)
    end
  end

  defp poll_until_issued(args, attempts_left) do
    case perform_job(CertificateEnrollmentWorker, args) do
      :ok ->
        :ok

      {:snooze, _seconds} when attempts_left > 0 ->
        Process.sleep(2_000)
        poll_until_issued(args, attempts_left - 1)
    end
  end

  defp public_key(private_key_pem) do
    private_key_pem |> X509.PrivateKey.from_pem!() |> X509.PublicKey.derive()
  end

  defp enqueued_args(action) do
    [job | _] = all_enqueued(worker: CertificateEnrollmentWorker, args: %{action: action})
    job.args
  end

  defp seed_certificate_credential(organization_id) do
    {certificate, key} = certificate_material("Connection")

    Ash.Seed.seed!(Credential, %{
      organization_id: organization_id,
      status: :working,
      auth_type: :generated_certificate,
      credentials: certificate_credentials(certificate, key)
    })
  end

  defp certificate_material(common_name) do
    private_key = X509.PrivateKey.new_ec(:secp256r1)
    certificate = X509.Certificate.self_signed(private_key, "/C=PL/O=Firmowid/CN=#{common_name}")

    {X509.Certificate.to_pem(certificate), X509.PrivateKey.to_pem(private_key, wrap: true)}
  end

  defp request_and_enqueue_poll(admin_scope) do
    OfflineCertificate.request!(scope: admin_scope)
    :ok = perform_job(CertificateEnrollmentWorker, enqueued_args("request_offline_certificate"))
    enqueued_args("poll_offline_certificate")
  end

  # KSeF issues the certificate, but retrieving it fails `failures` times (or always).
  defp stub_issued_after_failed_retrieval(issued, failures) do
    test_process = self()
    retrievals = :counters.new(1, [])

    Req.Test.stub(:ksef_offline_certificate_api, fn conn ->
      case conn.request_path do
        "/certificates/retrieve" ->
          :counters.add(retrievals, 1, 1)

          if failures == :always or :counters.get(retrievals, 1) <= failures,
            do: Plug.Conn.send_resp(conn, 500, ""),
            else: offline_enrollment_response(conn, issued, test_process)

        "/certificates/offline-serial/revoke" ->
          send(test_process, :revoked_offline_serial)
          Plug.Conn.send_resp(conn, 204, "")

        _other ->
          offline_enrollment_response(conn, issued, test_process)
      end
    end)
  end

  defp offline_enrollment_response(conn, issued, test_process) do
    case conn.request_path do
      "/certificates/limits" ->
        Req.Test.json(conn, %{
          "canRequest" => true,
          "certificate" => %{"remaining" => 1},
          "enrollment" => %{"remaining" => 1}
        })

      "/certificates/enrollments/data" ->
        Req.Test.json(conn, %{
          "commonName" => "Acme",
          "countryName" => "PL",
          "organizationName" => "Acme Sp. z o.o.",
          "organizationIdentifier" => "VATPL-1234567890"
        })

      "/certificates/enrollments" ->
        assert %{
                 "certificateName" => "Firmowid-Offline-" <> _,
                 "certificateType" => "Offline",
                 "csr" => csr
               } = conn.body_params

        csr_public_key = csr |> Base.decode64!() |> X509.CSR.from_der!() |> X509.CSR.public_key()
        send(test_process, {:csr_public_key, csr_public_key})

        conn
        |> Plug.Conn.put_status(202)
        |> Req.Test.json(%{"referenceNumber" => "offline-reference"})

      "/certificates/enrollments/offline-reference" ->
        Req.Test.json(conn, %{
          "status" => %{"code" => 200},
          "certificateSerialNumber" => "offline-serial"
        })

      "/certificates/retrieve" ->
        assert %{"certificateSerialNumbers" => ["offline-serial"]} = conn.body_params

        der =
          issued |> X509.Certificate.from_pem!() |> X509.Certificate.to_der() |> Base.encode64()

        Req.Test.json(conn, %{"certificates" => [%{"certificate" => der}]})
    end
  end
end
