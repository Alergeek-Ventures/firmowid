defmodule Firmowid.Ksef.Workers.FetchWindowTest do
  @moduledoc false

  # The history import walks forward window by window because KSeF refuses an export spanning
  # more than 100 days. These tests cover the export range and the export that follows it.
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.Test.Support.OpenAIEnrichmentTestHelpers

  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Services.Encryption
  alias Firmowid.Ksef.Workers.FetchWorker
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query

  # The first window of an organization connected when KSeF became mandatory, and the 90 days
  # it covers (KSeF's own limit is 100).
  @window_start "2026-02-01T00:00:00Z"
  @window_end "2026-05-02T00:00:00Z"

  setup do
    admin = admin_fixture()
    organization_id = admin.member.organization_id

    Cachex.put(:ksef, {:access_token, organization_id}, "test-access-token", expire: to_timeout(minute: 5))

    original_ksef_config = Application.fetch_env!(:firmowid, :ksef)
    original_openai_enrichment = Application.get_env(:firmowid, :openai_enrichment)

    Application.put_env(
      :firmowid,
      :ksef,
      Keyword.merge(original_ksef_config,
        base_url: "https://ksef.example",
        request_options: [plug: {Req.Test, :ksef_api}]
      )
    )

    Application.put_env(
      :firmowid,
      :openai_enrichment,
      request_options: [plug: {Req.Test, :openai_enrichment}]
    )

    stub_openai_enrichment_request()

    on_exit(fn ->
      Application.put_env(:firmowid, :ksef, original_ksef_config)
      restore_env(:openai_enrichment, original_openai_enrichment)
      Cachex.del(:ksef, {:access_token, organization_id})
    end)

    %{organization_id: organization_id, scope: ksef_scope(organization_id)}
  end

  defp restore_env(key, nil), do: Application.delete_env(:firmowid, key)
  defp restore_env(key, value), do: Application.put_env(:firmowid, key, value)

  test "caps an export at 90 days so KSeF's 100-day limit is never reached", %{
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
      Req.Test.json(Plug.Conn.put_status(conn, 201), %{"referenceNumber" => "export-ref-window"})
    end)

    [poll_job] =
      Oban.Testing.with_testing_mode(:manual, fn ->
        assert {:ok, _job} =
                 perform_job(FetchWorker, %{
                   "action" => "initiate_export",
                   "organization_id" => organization_id,
                   "date_from" => @window_start
                 })

        all_enqueued(worker: FetchWorker)
      end)

    assert_received {:export_filters, %{"subjectType" => "Subject2", "dateRange" => range}}
    assert range["dateType"] == "PermanentStorage"
    assert range["from"] == @window_start
    assert range["to"] == @window_end
    assert range["restrictToPermanentStorageHwmDate"] == true

    assert poll_job.args["date_to"] == @window_end
    assert poll_job.args["more_history"] == true
  end

  test "starts the next window where a fully imported one ended, holding the one-export guard", %{
    organization_id: organization_id,
    scope: scope
  } do
    ksef_number = "KSEF-WINDOW-#{System.unique_integer([:positive])}"
    encryption_data = Encryption.generate_encryption_data()
    {zip_binary, encrypted_package} = build_encrypted_package(ksef_number, encryption_data)
    part = package_part(zip_binary, encrypted_package, "https://ksef.example/downloads/window")

    Req.Test.stub(:ksef_api, fn conn ->
      case conn.request_path do
        "/invoices/exports/export-ref-window" ->
          Req.Test.json(conn, %{
            "status" => %{"code" => 200},
            "package" => %{"parts" => [part], "isTruncated" => false}
          })

        "/downloads/window" ->
          Plug.Conn.send_resp(conn, 200, encrypted_package)
      end
    end)

    Oban.Testing.with_testing_mode(:manual, fn ->
      # The job waits in the database while it runs, as it does in production.
      job =
        organization_id
        |> poll_export_args(encryption_data, "export-ref-window", @window_end, true)
        |> FetchWorker.new()
        |> Oban.insert!()

      assert :ok = FetchWorker.perform(job)

      assert [%{args: args}] =
               all_enqueued(
                 worker: FetchWorker,
                 args: %{"action" => "initiate_export", "subject_type" => "Subject2"}
               )

      assert args["date_from"] == @window_end
      assert args["continues"] == "export-ref-window"
      # The new window computes its own end, so it must not inherit this one.
      refute Map.has_key?(args, "date_to")
      refute Map.has_key?(args, "more_history")

      # The queued window keeps the one-export-at-a-time guard: the dispatcher adds no second one.
      assert :ok = Ksef.fetch_new_invoices(ksef_scope(organization_id))

      assert [_job] =
               all_enqueued(
                 worker: FetchWorker,
                 args: %{"action" => "initiate_export", "subject_type" => "Subject2"}
               )
    end)

    assert [_invoice] = cost_invoices_by_ksef_number([ksef_number], scope)
  end

  test "starts no window after an export that reached the present", %{
    organization_id: organization_id,
    scope: scope
  } do
    ksef_number = "KSEF-PRESENT-#{System.unique_integer([:positive])}"
    encryption_data = Encryption.generate_encryption_data()
    {zip_binary, encrypted_package} = build_encrypted_package(ksef_number, encryption_data)
    part = package_part(zip_binary, encrypted_package, "https://ksef.example/downloads/present")
    reached_now = DateTime.to_iso8601(DateTime.utc_now())

    Req.Test.stub(:ksef_api, fn conn ->
      case conn.request_path do
        "/invoices/exports/export-ref-present" ->
          Req.Test.json(conn, %{
            "status" => %{"code" => 200},
            "package" => %{"parts" => [part], "isTruncated" => false}
          })

        "/downloads/present" ->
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
                   "export-ref-present",
                   reached_now,
                   false
                 )
               )

      refute_enqueued(worker: FetchWorker, args: %{"action" => "initiate_export"})
    end)

    assert [_invoice] = cost_invoices_by_ksef_number([ksef_number], scope)
  end

  defp poll_export_args(organization_id, encryption_data, reference_number, date_to, more_history?) do
    %{
      "action" => "poll_export",
      "organization_id" => organization_id,
      "reference_number" => reference_number,
      "encryption_key" => Base.encode64(encryption_data.key),
      "encryption_iv" => Base.encode64(encryption_data.iv),
      "date_from" => @window_start,
      "date_to" => date_to,
      "more_history" => more_history?
    }
  end

  defp build_encrypted_package(ksef_number, encryption_data) do
    zip_entries = [
      {~c"_metadata.json", metadata_json(ksef_number)},
      {String.to_charlist("#{ksef_number}.xml"), invoice_xml()}
    ]

    {:ok, {_name, zip_binary}} = :zip.create(~c"ksef-export.zip", zip_entries, [:memory])

    encrypted_package =
      Encryption.encrypt_aes256_cbc(zip_binary, encryption_data.key, encryption_data.iv)

    {zip_binary, encrypted_package}
  end

  defp metadata_json(ksef_number) do
    Jason.encode!(%{
      "invoices" => [
        %{"ksefNumber" => ksef_number, "permanentStorageDate" => "2026-03-06T12:34:56Z"}
      ]
    })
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
          <NIP>7191575524</NIP>
          <Nazwa>Mocked Supplier</Nazwa>
        </DaneIdentyfikacyjne>
        <Adres>
          <KodKraju>PL</KodKraju>
          <AdresL1>ul. Mockowana 10, 00-100 Warszawa</AdresL1>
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

  defp cost_invoices_by_ksef_number(ksef_numbers, scope) do
    CostInvoice
    |> Ash.Query.filter(ksef_number in ^ksef_numbers)
    |> Ash.Query.load([:blob])
    |> then(&CostInvoice.list!(scope: scope, query: &1))
  end

  defp ksef_scope(organization_id) do
    %Scope{
      actor: %SystemActor{org_id: organization_id, role: :ksef_session},
      tenant: organization_id
    }
  end
end
