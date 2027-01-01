defmodule Firmowid.Ksef.CertificateAuthTest do
  @moduledoc false

  use Firmowid.DataCase, async: false

  import Ecto.Query, only: [from: 2]
  import Firmowid.AccountsFixtures
  import Firmowid.Ksef.KsefTestHelpers, only: [jwt: 1]

  alias Ash.Error.Invalid
  alias Firmowid.Core
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.KsefTestHelpers
  alias Firmowid.Ksef.Workers.FetchWorker
  alias Firmowid.Ksef.Workers.SessionWorker
  alias Firmowid.Repo
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  setup do
    admin = admin_fixture()
    scope = %Scope{actor: admin, tenant: admin.member.organization_id}
    credentials = certificate_credentials()
    access_token = jwt(3_600)
    refresh_token = jwt(7 * 86_400)
    original_config = Application.fetch_env!(:firmowid, :ksef)

    Application.put_env(
      :firmowid,
      :ksef,
      Keyword.merge(original_config,
        base_url: "https://ksef.example",
        auth_status_max_attempts: 2,
        auth_status_poll_interval_ms: 0,
        request_options: [plug: {Req.Test, :ksef_domain_certificate_api}]
      )
    )

    Cachex.put(
      :ksef,
      {:public_key, "SymmetricKeyEncryption"},
      credentials.ksef_public_key
    )

    Req.Test.stub(
      :ksef_domain_certificate_api,
      &successful_ksef_response(&1, access_token, refresh_token)
    )

    on_exit(fn ->
      Application.put_env(:firmowid, :ksef, original_config)
      Cachex.del(:ksef, {:access_token, admin.member.organization_id})
      Cachex.del(:ksef, {:public_key, "SymmetricKeyEncryption"})
    end)

    %{admin: admin, scope: scope, credentials: credentials, access_token: access_token}
  end

  test "persists encrypted certificate credentials as authenticating before session worker runs",
       %{
         admin: admin,
         scope: scope,
         credentials: credentials
       } do
    assert Ksef.get_credential!(scope: scope) == nil

    assert {:ok, credential} =
             Oban.Testing.with_testing_mode(:manual, fn ->
               Credential.authenticate_with_uploaded_certificate(
                 credentials.certificate,
                 credentials.private_key,
                 credentials.password,
                 scope: scope
               )
             end)

    assert credential.auth_type == :certificate
    assert credential.status == :authenticating
    assert %Ash.ForbiddenField{} = credential.credentials
    assert Ksef.get_credential!(scope: scope) == nil

    organization_id = admin.member.organization_id

    session = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :ksef_session},
      tenant: organization_id
    }

    assert {:ok,
            %{
              "certificate" => certificate,
              "private_key" => private_key,
              "private_key_password" => password
            }} = Jason.decode(Credential.get_internal!(scope: session).credentials)

    assert String.trim_trailing(certificate) == String.trim_trailing(credentials.certificate)
    assert String.trim_trailing(private_key) == String.trim_trailing(credentials.private_key)
    assert password == credentials.password
    assert credential.expires_on == certificate_expiration_date(credentials.certificate)

    raw_credentials = raw_credentials(admin.member.organization_id)
    refute raw_credentials =~ credentials.certificate
    refute raw_credentials =~ credentials.private_key
    refute raw_credentials =~ credentials.password

    assert {:ok, nil} = Cachex.get(:ksef, {:access_token, admin.member.organization_id})
  end

  test "session worker authenticates stored certificate credentials and marks them working", %{
    admin: admin,
    scope: scope,
    credentials: credentials,
    access_token: expected_access_token
  } do
    assert {:ok, _credential} =
             Oban.Testing.with_testing_mode(:manual, fn ->
               Credential.authenticate_with_uploaded_certificate(
                 credentials.certificate,
                 credentials.private_key,
                 credentials.password,
                 scope: scope
               )
             end)

    assert :ok =
             Oban.Testing.with_testing_mode(:manual, fn ->
               perform_job(SessionWorker, %{"organization_id" => admin.member.organization_id})
             end)

    assert {:ok, access_token} = Cachex.get(:ksef, {:access_token, admin.member.organization_id})
    assert access_token == expected_access_token
    assert %Credential{status: :working} = Ksef.get_credential!(scope: scope)
  end

  test "connecting fetches the whole KSeF history from the day it became mandatory", %{
    admin: admin,
    scope: scope,
    credentials: credentials
  } do
    assert {:ok, _credential} =
             Oban.Testing.with_testing_mode(:manual, fn ->
               Credential.authenticate_with_uploaded_certificate(
                 credentials.certificate,
                 credentials.private_key,
                 credentials.password,
                 scope: scope
               )
             end)

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert :ok =
               perform_job(SessionWorker, %{"organization_id" => admin.member.organization_id})

      assert %{
               "Subject1" => %{"date_from" => "2026-02-01T00:00:00Z"},
               "Subject2" => %{"date_from" => "2026-02-01T00:00:00Z"}
             } =
               Map.new(
                 all_enqueued(worker: FetchWorker),
                 &{&1.args["subject_type"], &1.args}
               )
    end)
  end

  test "refuses a private key that does not open with the password or belongs to another certificate",
       %{scope: scope, credentials: credentials} do
    other_key = :secp256r1 |> X509.PrivateKey.new_ec() |> X509.PrivateKey.to_pem()

    for {private_key, password} <- [{credentials.private_key, "incorrect"}, {other_key, nil}] do
      assert {:error, %Invalid{errors: [%{field: :private_key}]}} =
               Credential.authenticate_with_uploaded_certificate(
                 credentials.certificate,
                 private_key,
                 password,
                 scope: scope
               )
    end

    assert Credential.get_internal!(scope: scope) == nil
  end

  test "removes a stored credential at once when its private key belongs to another certificate",
       %{scope: scope, credentials: credentials} do
    other_key = :secp256r1 |> X509.PrivateKey.new_ec() |> X509.PrivateKey.to_pem()

    Ash.Seed.seed!(Credential, %{
      organization_id: scope.tenant,
      status: :authenticating,
      auth_type: :certificate,
      credentials: KsefTestHelpers.certificate_credentials(credentials.certificate, other_key)
    })

    assert {:cancel, :certificate_key_mismatch} =
             perform_job(SessionWorker, %{"organization_id" => scope.tenant})

    assert Credential.get_internal!(scope: scope) == nil
    assert Ksef.get_credential!(scope: scope) == nil
  end

  describe "a first connection while KSeF is down" do
    setup %{scope: scope, credentials: credentials} do
      Oban.Testing.with_testing_mode(:manual, fn -> connect!(credentials, scope) end)

      answer_challenge_with(503)
      %{args: %{"organization_id" => scope.tenant}}
    end

    test "connects once KSeF answers again, after three failed attempts",
         %{scope: scope, args: args, access_token: access_token} do
      Oban.Testing.with_testing_mode(:manual, fn ->
        assert [%{id: job_id}] = all_enqueued(worker: SessionWorker, args: args)

        for _attempt <- 1..3 do
          make_job_available(job_id)
          Oban.drain_queue(queue: :ksef_sessions)
        end

        # The next run is the second of three attempts: one is left if a deploy cuts it off.
        assert %{state: "scheduled", attempt: 1, max_attempts: 3} =
                 Repo.get!(Oban.Job, job_id, oban_jobs: true)

        assert %{status: :authenticating} = Credential.get_internal!(scope: scope)

        Req.Test.stub(
          :ksef_domain_certificate_api,
          &successful_ksef_response(&1, access_token, jwt(7 * 86_400))
        )

        make_job_available(job_id)
        assert %{success: 1} = Oban.drain_queue(queue: :ksef_sessions)
        assert %{status: :working} = Credential.get_internal!(scope: scope)
        assert_enqueued(worker: FetchWorker, args: args)
      end)
    end

    test "gives up after a day, so that the company can connect again",
         %{scope: scope, args: args, credentials: credentials} do
      assert {:error, {:unexpected_response, 503, _body}} =
               perform_job(SessionWorker, args, attempt: 3, meta: %{"snoozed" => 288})

      assert Credential.get_internal!(scope: scope) == nil

      Oban.Testing.with_testing_mode(:manual, fn ->
        assert %{status: :authenticating} = connect!(credentials, scope)
      end)
    end

    test "does not wait a day for an expired certificate", %{
      scope: scope,
      args: args,
      access_token: access_token
    } do
      Req.Test.stub(
        :ksef_domain_certificate_api,
        &successful_ksef_response(&1, access_token, jwt(7 * 86_400))
      )

      private_key = X509.PrivateKey.new_ec(:secp256r1)
      validity = X509.Certificate.Validity.new(~U[2025-01-01 00:00:00Z], ~U[2026-01-01 00:00:00Z])

      certificate =
        X509.Certificate.self_signed(private_key, "/C=PL/O=Firmowid/CN=KSeF Test", validity: validity)

      Ash.Seed.update!(Credential.get_internal!(scope: scope), %{
        credentials:
          KsefTestHelpers.certificate_credentials(
            X509.Certificate.to_pem(certificate),
            X509.PrivateKey.to_pem(private_key)
          )
      })

      assert {:error, :certificate_expired} = perform_job(SessionWorker, args, attempt: 3)
      assert Credential.get_internal!(scope: scope) == nil
    end

    test "does not wait when KSeF refuses the request, but keeps a working connection",
         %{scope: scope, args: args} do
      answer_challenge_with(400)
      working = Ash.Seed.update!(Credential.get_internal!(scope: scope), %{status: :working})

      assert {:error, _reason} = perform_job(SessionWorker, args, attempt: 3)
      assert %{status: :working} = Credential.get_internal!(scope: scope)

      Ash.Seed.update!(working, %{status: :authenticating})
      assert {:error, _reason} = perform_job(SessionWorker, args, attempt: 3)
      assert Credential.get_internal!(scope: scope) == nil
    end
  end

  defp connect!(credentials, scope) do
    Credential.authenticate_with_uploaded_certificate!(
      credentials.certificate,
      credentials.private_key,
      credentials.password,
      scope: scope
    )
  end

  # Without Req's own retries, which would wait seconds between the requests.
  defp answer_challenge_with(status) do
    config = Application.fetch_env!(:firmowid, :ksef)
    options = Keyword.put(config[:request_options], :retry, false)
    Application.put_env(:firmowid, :ksef, Keyword.put(config, :request_options, options))

    Req.Test.stub(:ksef_domain_certificate_api, &Plug.Conn.send_resp(&1, status, ""))
  end

  defp make_job_available(job_id) do
    Repo.update_all(
      from(j in Oban.Job, where: j.id == ^job_id),
      [set: [state: "available", scheduled_at: DateTime.utc_now()]],
      oban_jobs: true
    )
  end

  test "a token connection ends on the day KSeF gives for the token, and keeps it when KSeF does not answer",
       %{scope: scope, credentials: credentials, access_token: access_token} do
    Application.put_env(:firmowid, :now, ~U[2027-01-05 12:00:00Z])
    Cachex.put(:ksef, {:public_key, "KsefTokenEncryption"}, credentials.ksef_public_key)

    on_exit(fn ->
      Application.delete_env(:firmowid, :now)
      Cachex.del(:ksef, {:public_key, "KsefTokenEncryption"})
    end)

    nip = Core.get_organization!(scope.tenant, scope: scope).nip
    token = "20270105-EC-0000000000-0000000000-00|nip-#{nip}|0000"
    session = %{scope | actor: %SystemActor{org_id: scope.tenant, role: :ksef_session}}

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert %{expires_on: ~D[2027-04-05]} =
               Credential.authenticate_with_token!(token, scope: scope)

      stub_token_validity(access_token, fn conn ->
        Req.Test.json(conn, %{"validTo" => "2027-12-31T22:59:59.9999999+00:00"})
      end)

      assert :ok = perform_job(SessionWorker, %{"organization_id" => scope.tenant})

      assert %{status: :working, expires_on: ~D[2027-12-31]} =
               Credential.get_internal!(scope: session)

      stub_token_validity(access_token, &Plug.Conn.send_resp(&1, 403, ""))
      assert :ok = perform_job(SessionWorker, %{"organization_id" => scope.tenant})

      assert %{status: :working, expires_on: ~D[2027-12-31]} =
               Credential.get_internal!(scope: session)
    end)
  end

  defp stub_token_validity(access_token, respond) do
    Req.Test.stub(:ksef_domain_certificate_api, fn conn ->
      case conn.request_path do
        "/tokens/rev2/20270105-EC-0000000000-0000000000-00" ->
          assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer #{access_token}"]
          respond.(conn)

        "/auth/ksef-token" ->
          conn
          |> Plug.Conn.put_status(202)
          |> Req.Test.json(%{
            "referenceNumber" => "authentication-ref",
            "authenticationToken" => %{"token" => "temporary-token"}
          })

        _path ->
          successful_ksef_response(conn, access_token, jwt(7 * 86_400))
      end
    end)
  end

  test "renews the session after a certificate rollover instead of failing during it",
       %{scope: scope, credentials: credentials} do
    Ash.Seed.seed!(Credential, %{
      organization_id: scope.tenant,
      status: :refreshing,
      auth_type: :certificate,
      credentials: KsefTestHelpers.certificate_credentials(credentials.certificate, credentials.private_key)
    })

    args = %{"organization_id" => scope.tenant}

    assert {:snooze, _seconds} = perform_job(SessionWorker, args)
    assert %Credential{status: :refreshing} = Credential.get_internal!(scope: scope)

    assert {:error, :certificate_refreshing} =
             perform_job(SessionWorker, args, meta: %{"snoozed" => 24})
  end

  test "rejects an uploaded certificate that is not a PEM certificate", %{
    scope: scope,
    credentials: credentials
  } do
    assert {:error, %Invalid{errors: [%{field: :certificate}]}} =
             Credential.authenticate_with_uploaded_certificate(
               "not a certificate",
               credentials.private_key,
               credentials.password,
               scope: scope
             )

    assert Credential.get_internal!(scope: scope) == nil
  end

  test "rejects certificate and key files whose bytes are not PEM text", %{
    scope: scope,
    credentials: credentials
  } do
    private_key = X509.PrivateKey.new_ec(:secp256r1)
    certificate = X509.Certificate.self_signed(private_key, "/C=PL/O=Firmowid/CN=KSeF Test")

    assert {:error, %Invalid{errors: [%{field: :certificate}]}} =
             Credential.authenticate_with_uploaded_certificate(
               X509.Certificate.to_der(certificate),
               credentials.private_key,
               credentials.password,
               scope: scope
             )

    assert {:error, %Invalid{errors: [%{field: :certificate}]}} =
             Credential.authenticate_with_uploaded_certificate(
               X509.Certificate.to_pem(certificate) <> <<255, 254>>,
               credentials.private_key,
               credentials.password,
               scope: scope
             )

    assert {:error, %Invalid{errors: [%{field: :private_key}]}} =
             Credential.authenticate_with_uploaded_certificate(
               X509.Certificate.to_pem(certificate),
               X509.PrivateKey.to_der(private_key),
               credentials.password,
               scope: scope
             )

    assert Credential.get_internal!(scope: scope) == nil
  end

  defp certificate_credentials do
    password = "certificate-password"
    private_key = X509.PrivateKey.new_ec(:secp256r1)
    certificate = X509.Certificate.self_signed(private_key, "/C=PL/O=Firmowid/CN=KSeF Test")
    ksef_public_key = X509.PrivateKey.new_rsa(2048)
    ksef_public_certificate = X509.Certificate.self_signed(ksef_public_key, "/CN=KSeF Encryption")

    path = Briefly.create!(extname: ".pem")
    File.write!(path, X509.PrivateKey.to_pem(private_key, wrap: true))

    {encrypted_private_key, 0} =
      System.cmd(
        "openssl",
        [
          "pkcs8",
          "-topk8",
          "-v2",
          "aes-256-cbc",
          "-in",
          path,
          "-passout",
          "pass:#{password}"
        ],
        stderr_to_stdout: true
      )

    %{
      certificate: X509.Certificate.to_pem(certificate),
      private_key: encrypted_private_key,
      password: password,
      ksef_public_key: ksef_public_certificate
    }
  end

  defp certificate_expiration_date(certificate) do
    {:Validity, _not_before, not_after} =
      certificate
      |> X509.Certificate.from_pem!()
      |> X509.Certificate.validity()

    not_after
    |> X509.DateTime.to_datetime()
    |> DateTime.to_date()
  end

  defp successful_ksef_response(conn, access_token, refresh_token) do
    case conn.request_path do
      "/auth/challenge" ->
        Req.Test.json(conn, %{"challenge" => "challenge", "timestamp" => "2026-01-01T00:00:00Z"})

      "/auth/xades-signature" ->
        conn
        |> Plug.Conn.put_status(202)
        |> Req.Test.json(%{
          "referenceNumber" => "authentication-ref",
          "authenticationToken" => %{"token" => "temporary-token"}
        })

      "/auth/rev2/authentication-ref" ->
        Req.Test.json(conn, %{"status" => %{"code" => 200}})

      "/auth/token/redeem" ->
        Req.Test.json(conn, %{
          "accessToken" => %{"token" => access_token},
          "refreshToken" => %{"token" => refresh_token}
        })

      "/invoices/exports" ->
        Req.Test.json(conn, %{"error" => "fetch intentionally disabled in authentication test"})

      path ->
        Plug.Conn.send_resp(conn, 404, "unexpected request: #{path}")
    end
  end

  defp raw_credentials(organization_id) do
    %{rows: [[credentials]]} =
      Repo.query!(
        "SELECT credentials FROM ksef_credentials WHERE organization_id::text = $1",
        [organization_id]
      )

    credentials
  end
end
