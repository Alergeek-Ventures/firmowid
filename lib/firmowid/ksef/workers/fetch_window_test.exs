defmodule Firmowid.Ksef.Workers.FetchWindowTest do
  @moduledoc false

  # KSeF refuses an export spanning more than 100 days, so a history import walks forward in
  # windows of at most 90 days and continues each one where it ended.
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.SentryReports

  # credo:disable-for-next-line Checks.RejectDirectSentrySdk
  alias Elixir.Sentry.Integrations.Oban.ErrorReporter
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Services.Encryption
  alias Firmowid.Ksef.Workers.FetchWorker
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  # The first window of an organization's KSeF history, and the 90 days it covers.
  @history_start "2026-02-01T00:00:00Z"
  @first_window_end "2026-05-02T00:00:00Z"

  setup do
    admin = admin_fixture()
    organization_id = admin.member.organization_id

    Cachex.put(:ksef, {:access_token, organization_id}, "test-access-token", expire: to_timeout(minute: 5))

    original_ksef_config = Application.fetch_env!(:firmowid, :ksef)

    Application.put_env(
      :firmowid,
      :ksef,
      Keyword.merge(original_ksef_config,
        base_url: "https://ksef.example",
        request_options: [plug: {Req.Test, :ksef_api}]
      )
    )

    on_exit(fn ->
      Application.put_env(:firmowid, :ksef, original_ksef_config)
      Cachex.del(:ksef, {:access_token, organization_id})
    end)

    %{organization_id: organization_id}
  end

  test "requests 90 days from a historic start and leaves a recent export open", %{
    organization_id: organization_id
  } do
    Cachex.put(
      :ksef,
      {:public_key, "SymmetricKeyEncryption"},
      X509.Certificate.self_signed(X509.PrivateKey.new_rsa(2048), "/CN=KSeF Encryption")
    )

    on_exit(fn -> Cachex.del(:ksef, {:public_key, "SymmetricKeyEncryption"}) end)
    test_pid = self()

    Req.Test.stub(:ksef_api, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:export_filters, Jason.decode!(body)["filters"]})
      Req.Test.json(Plug.Conn.put_status(conn, 201), %{"referenceNumber" => "export-ref-history"})
    end)

    [poll_job] =
      Oban.Testing.with_testing_mode(:manual, fn ->
        assert {:ok, _job} = initiate_export(organization_id, @history_start)
        all_enqueued(worker: FetchWorker)
      end)

    assert_received {:export_filters, %{"subjectType" => "Subject2", "dateRange" => range}}
    assert range["dateType"] == "PermanentStorage"
    assert range["from"] == @history_start
    assert range["to"] == @first_window_end
    assert range["restrictToPermanentStorageHwmDate"] == true
    assert poll_job.args["date_to"] == @first_window_end

    recent_start = DateTime.utc_now() |> DateTime.shift(day: -10) |> DateTime.to_iso8601()

    Req.Test.stub(:ksef_api, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:export_filters, Jason.decode!(body)["filters"]})
      Req.Test.json(Plug.Conn.put_status(conn, 201), %{"referenceNumber" => "export-ref-recent"})
    end)

    [recent_poll_job] =
      Oban.Testing.with_testing_mode(:manual, fn ->
        assert {:ok, _job} = initiate_export(organization_id, recent_start)

        all_enqueued(worker: FetchWorker, args: %{"reference_number" => "export-ref-recent"})
      end)

    assert_received {:export_filters, %{"dateRange" => recent_range}}
    assert recent_range["from"] == recent_start
    refute Map.has_key?(recent_range, "to")
    refute Map.has_key?(recent_poll_job.args, "date_to")
  end

  test "continues a complete bounded window from its permanent storage HWM", %{
    organization_id: organization_id
  } do
    encryption_data = Encryption.generate_encryption_data()

    ksef_number = "KSEF-WINDOW-#{System.unique_integer([:positive])}"

    {zip_binary, encrypted_package} = build_encrypted_package(ksef_number, encryption_data)

    part = package_part(zip_binary, encrypted_package, "https://ksef.example/downloads/window")

    # KSeF reached only this far, though the window asked for @first_window_end.
    hwm = "2026-04-28T00:00:00Z"

    Req.Test.stub(:ksef_api, fn conn ->
      case conn.request_path do
        "/invoices/exports/export-ref-hwm" ->
          Req.Test.json(conn, %{
            "status" => %{"code" => 200},
            "package" => %{
              "parts" => [part],
              "isTruncated" => false,
              "permanentStorageHwmDate" => hwm
            }
          })

        "/downloads/window" ->
          Plug.Conn.send_resp(conn, 200, encrypted_package)
      end
    end)

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert :ok =
               perform_job(
                 FetchWorker,
                 poll_export_args(
                   organization_id,
                   encryption_data,
                   "export-ref-hwm",
                   @first_window_end
                 )
               )

      assert [%{args: args}] =
               all_enqueued(
                 worker: FetchWorker,
                 args: %{"action" => "initiate_export", "subject_type" => "Subject2"}
               )

      assert args["date_from"] == hwm
      assert args["continues"] == "export-ref-hwm"
      # The next window computes its own end.
      refute Map.has_key?(args, "date_to")

      # The window waiting to be continued keeps the dispatcher from starting a second export.
      assert :ok = Ksef.fetch_new_invoices(ksef_scope(organization_id))

      assert [_job] =
               all_enqueued(
                 worker: FetchWorker,
                 args: %{"action" => "initiate_export", "subject_type" => "Subject2"}
               )
    end)
  end

  test "continues a truncated bounded window from its last invoice inside the same window", %{
    organization_id: organization_id
  } do
    encryption_data = Encryption.generate_encryption_data()

    ksef_number = "KSEF-WINDOW-#{System.unique_integer([:positive])}"

    {zip_binary, encrypted_package} = build_encrypted_package(ksef_number, encryption_data)

    part = package_part(zip_binary, encrypted_package, "https://ksef.example/downloads/window")

    last_storage_date = "2026-03-06T12:34:56Z"

    Req.Test.stub(:ksef_api, fn conn ->
      case conn.request_path do
        "/invoices/exports/export-ref-truncated" ->
          Req.Test.json(conn, %{
            "status" => %{"code" => 200},
            "package" => %{
              "parts" => [part],
              "isTruncated" => true,
              "lastPermanentStorageDate" => last_storage_date,
              "permanentStorageHwmDate" => @first_window_end
            }
          })

        "/downloads/window" ->
          Plug.Conn.send_resp(conn, 200, encrypted_package)
      end
    end)

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert :ok =
               perform_job(
                 FetchWorker,
                 poll_export_args(
                   organization_id,
                   encryption_data,
                   "export-ref-truncated",
                   @first_window_end
                 )
               )

      assert [%{args: args}] =
               all_enqueued(
                 worker: FetchWorker,
                 args: %{"action" => "initiate_export", "subject_type" => "Subject2"}
               )

      assert args["date_from"] == last_storage_date
      assert args["date_to"] == @first_window_end
      assert args["continues"] == "export-ref-truncated"
    end)
  end

  test "enqueues nothing after a complete export from a recent date", %{
    organization_id: organization_id
  } do
    encryption_data = Encryption.generate_encryption_data()

    Req.Test.stub(:ksef_api, fn conn ->
      "/invoices/exports/export-ref-present" = conn.request_path

      Req.Test.json(conn, %{
        "status" => %{"code" => 200},
        "package" => %{"parts" => [], "isTruncated" => false}
      })
    end)

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert :ok =
               perform_job(
                 FetchWorker,
                 poll_export_args(organization_id, encryption_data, "export-ref-present")
               )

      refute_enqueued(worker: FetchWorker, args: %{"action" => "initiate_export"})
    end)
  end

  test "gives up on an export that keeps expiring, so that the next fetch may start", %{
    organization_id: organization_id
  } do
    receive_sentry_reports()
    report_failed_jobs()

    Cachex.put(
      :ksef,
      {:public_key, "SymmetricKeyEncryption"},
      X509.Certificate.self_signed(X509.PrivateKey.new_rsa(2048), "/CN=KSeF Encryption")
    )

    on_exit(fn -> Cachex.del(:ksef, {:public_key, "SymmetricKeyEncryption"}) end)
    test_pid = self()

    Req.Test.stub(:ksef_api, fn
      %{method: "POST"} = conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_pid, {:export_range, Jason.decode!(body)["filters"]["dateRange"]})

        Req.Test.json(Plug.Conn.put_status(conn, 201), %{
          "referenceNumber" => "export-ref-expired"
        })

      conn ->
        Req.Test.json(conn, %{"status" => %{"code" => 210}})
    end)

    Oban.Testing.with_testing_mode(:manual, fn ->
      scope = ksef_scope(organization_id)

      %{
        "action" => "initiate_export",
        "organization_id" => organization_id,
        "date_from" => @history_start
      }
      |> FetchWorker.new()
      |> Oban.insert!()

      # The request, the three polls that repeat it, and the attempts of the fourth one.
      assert %{success: 4, failure: 2, discard: 1} =
               Oban.drain_queue(queue: :ksef_fetch, with_scheduled: true, with_recursion: true)

      refute Ksef.fetching_invoices?(scope)
    end)

    # Every repeated export asks for the same window.
    for _export <- 1..4 do
      assert_received {:export_range, %{"from" => @history_start, "to" => @first_window_end}}
    end

    refute_received {:export_range, _range}

    assert_received {:sentry_report,
                     %{
                       tags: %{
                         error_kind: "export_keeps_expiring",
                         oban_worker: "Firmowid.Ksef.Workers.FetchWorker",
                         organization_id: ^organization_id
                       }
                     }}
  end

  # Production turns this integration on (config/prod.exs).
  defp report_failed_jobs do
    ErrorReporter.attach(oban_tags_to_sentry_tags: &Firmowid.JobTelemetry.context/1)
    on_exit(fn -> :telemetry.detach(ErrorReporter) end)
  end

  defp ksef_scope(organization_id) do
    %Scope{
      actor: %SystemActor{org_id: organization_id, role: :ksef_session},
      tenant: organization_id
    }
  end

  defp initiate_export(organization_id, date_from) do
    perform_job(FetchWorker, %{
      "action" => "initiate_export",
      "organization_id" => organization_id,
      "date_from" => date_from
    })
  end

  defp poll_export_args(organization_id, encryption_data, reference_number, date_to \\ nil) do
    then(
      %{
        "action" => "poll_export",
        "organization_id" => organization_id,
        "reference_number" => reference_number,
        "encryption_key" => Base.encode64(encryption_data.key),
        "encryption_iv" => Base.encode64(encryption_data.iv),
        "date_from" => @history_start
      },
      fn args -> if date_to, do: Map.put(args, "date_to", date_to), else: args end
    )
  end

  defp build_encrypted_package(ksef_number, encryption_data) do
    metadata =
      Jason.encode!(%{
        "invoices" => [
          %{"ksefNumber" => ksef_number, "permanentStorageDate" => "2026-03-06T12:34:56Z"}
        ]
      })

    zip_entries = [
      {~c"_metadata.json", metadata},
      {String.to_charlist("#{ksef_number}.xml"), invoice_xml()}
    ]

    {:ok, {_name, zip_binary}} = :zip.create(~c"ksef-export.zip", zip_entries, [:memory])

    encrypted_package =
      Encryption.encrypt_aes256_cbc(zip_binary, encryption_data.key, encryption_data.iv)

    {zip_binary, encrypted_package}
  end

  defp package_part(zip_binary, encrypted_package, url) do
    %{
      "ordinalNumber" => 1,
      "url" => url,
      "method" => "GET",
      "expirationDate" => DateTime.utc_now() |> DateTime.shift(hour: 1) |> DateTime.to_iso8601(),
      "partHash" => Base.encode64(:crypto.hash(:sha256, zip_binary)),
      "encryptedPartHash" => Base.encode64(:crypto.hash(:sha256, encrypted_package))
    }
  end

  defp invoice_xml do
    """
    <?xml version="1.0" encoding="utf-8"?>
    <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
      <Podmiot1>
        <DaneIdentyfikacyjne>
          <NIP>1111111111</NIP>
          <Nazwa>Acme Sp. z o.o.</Nazwa>
        </DaneIdentyfikacyjne>
        <Adres>
          <KodKraju>PL</KodKraju>
          <AdresL1>ul. Przykładowa 1, 00-001 Warszawa</AdresL1>
        </Adres>
      </Podmiot1>
      <Fa>
        <KodWaluty>PLN</KodWaluty>
        <P_1>2026-03-06</P_1>
        <P_2>WINDOW/2026/001</P_2>
        <P_15>123.45</P_15>
        <RodzajFaktury>VAT</RodzajFaktury>
        <FaWiersz>
          <NrWierszaFa>1</NrWierszaFa>
          <P_7>Imported line</P_7>
          <P_8B>1</P_8B>
          <P_9A>123.45</P_9A>
        </FaWiersz>
      </Fa>
    </Faktura>
    """
  end
end
