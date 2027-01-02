defmodule Firmowid.Ksef.Workers.FetchWorkerTest do
  @moduledoc false
  use Firmowid.DataCase, async: false

  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.CostInvoiceTransfers
  alias Firmowid.Invoicing.CurrencyRates
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SkippedKsefCostInvoice
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Services.Encryption
  alias Firmowid.Ksef.Services.SalesInvoiceImport.SkippedInvoicesError
  alias Firmowid.Ksef.Workers.FetchWorker
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Taxes.Forecast.Documents
  alias Firmowid.Taxes.Forecast.IncomeEntries
  alias Firmowid.Taxes.Forecast.VatEntries

  require Ash.Query

  @foreign_buyer_xml "<DaneIdentyfikacyjne><BrakID>1</BrakID><Nazwa>Acme GmbH</Nazwa></DaneIdentyfikacyjne>" <>
                       "<Adres><KodKraju>DE</KodKraju><AdresL1>Musterstraße 1, 10115 Berlin</AdresL1></Adres>"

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

    %{organization_id: organization_id, scope: ksef_scope(organization_id)}
  end

  test "imports invoices from a mocked completed export package", %{
    organization_id: organization_id,
    scope: scope
  } do
    ksef_number = "KSEF-IMPORT-#{System.unique_integer([:positive])}"
    storage_date = "2026-03-06T12:34:56Z"
    encryption_data = Encryption.generate_encryption_data()

    # The amount due includes a bottle deposit, which FA(3) adds to P_15 as a charge (Rozliczenie).
    xml =
      invoice_xml(invoice_identifier: "FETCH/2026/001", total_amount: "123.45", deposit: "5.50")

    {zip_binary, encrypted_package} =
      build_encrypted_package(
        [%{ksef_number: ksef_number, xml: xml, permanent_storage_date: storage_date}],
        encryption_data
      )

    part = package_part(zip_binary, encrypted_package, "https://ksef.example/downloads/package-1")

    Req.Test.stub(:ksef_api, fn conn ->
      case conn.request_path do
        "/invoices/exports/export-ref-1" ->
          Req.Test.json(conn, %{
            "status" => %{"code" => 200},
            "package" => %{"parts" => [part], "isTruncated" => false}
          })

        "/downloads/package-1" ->
          Plug.Conn.send_resp(conn, 200, encrypted_package)

        _ ->
          Plug.Conn.send_resp(conn, 404, "unexpected request: #{conn.request_path}")
      end
    end)

    assert :ok =
             perform_job(
               FetchWorker,
               poll_export_args(organization_id, encryption_data, "export-ref-1")
             )

    [invoice] = cost_invoices_by_ksef_number([ksef_number], scope)

    assert invoice.ksef_number == ksef_number
    assert invoice.invoice_identifier == "FETCH/2026/001"
    assert Decimal.equal?(Money.to_decimal(invoice.amount), Decimal.new("-128.95"))
    assert {:ok, permanent_storage_date, 0} = DateTime.from_iso8601(storage_date)
    assert invoice.ksef_permanent_storage_date == DateTime.to_naive(permanent_storage_date)
    assert %DateTime{} = invoice.ksef_downloaded_at
    assert invoice.blob_id
  end

  test "keeps the export key out of the queued poll job in plain text and imports with it", %{
    organization_id: organization_id,
    scope: scope
  } do
    ksef_private_key = X509.PrivateKey.new_rsa(2048)
    ksef_certificate = X509.Certificate.self_signed(ksef_private_key, "/CN=KSeF Encryption")
    Cachex.put(:ksef, {:public_key, "SymmetricKeyEncryption"}, ksef_certificate)
    on_exit(fn -> Cachex.del(:ksef, {:public_key, "SymmetricKeyEncryption"}) end)
    test_pid = self()

    Req.Test.stub(:ksef_api, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:export_encryption, Jason.decode!(body)["encryption"]})
      Req.Test.json(Plug.Conn.put_status(conn, 201), %{"referenceNumber" => "export-ref-sealed"})
    end)

    [poll_job] =
      Oban.Testing.with_testing_mode(:manual, fn ->
        assert {:ok, _job} =
                 perform_job(FetchWorker, %{
                   "action" => "initiate_export",
                   "organization_id" => organization_id,
                   "date_from" => "2026-03-01T00:00:00Z"
                 })

        all_enqueued(worker: FetchWorker)
      end)

    assert_received {:export_encryption, %{"encryptedSymmetricKey" => sent_key, "initializationVector" => iv}}

    key =
      sent_key
      |> Base.decode64!()
      |> :public_key.decrypt_private(ksef_private_key,
        rsa_padding: :rsa_pkcs1_oaep_padding,
        rsa_mgf1_md: :sha256,
        rsa_oaep_md: :sha256
      )

    refute Jason.encode!(poll_job.args) =~ Base.encode64(key)

    ksef_number = "KSEF-SEALED-#{System.unique_integer([:positive])}"
    xml = invoice_xml(invoice_identifier: "FETCH/2026/SEALED", total_amount: "100.00")

    {zip_binary, encrypted_package} =
      build_encrypted_package(
        [%{ksef_number: ksef_number, xml: xml, permanent_storage_date: "2026-03-06T12:34:56Z"}],
        %{key: key, iv: Base.decode64!(iv)}
      )

    part = package_part(zip_binary, encrypted_package, "https://ksef.example/downloads/sealed")

    Req.Test.stub(:ksef_api, fn conn ->
      case conn.request_path do
        "/invoices/exports/export-ref-sealed" ->
          Req.Test.json(conn, %{
            "status" => %{"code" => 200},
            "package" => %{
              "parts" => [part],
              "isTruncated" => false,
              "permanentStorageHwmDate" => "2026-05-30T00:00:00Z"
            }
          })

        "/downloads/sealed" ->
          Plug.Conn.send_resp(conn, 200, encrypted_package)

        _ ->
          Plug.Conn.send_resp(conn, 404, "unexpected request: #{conn.request_path}")
      end
    end)

    assert :ok = perform_job(FetchWorker, poll_job.args)
    assert [_invoice] = cost_invoices_by_ksef_number([ksef_number], scope)
  end

  # The amount is what the document leaves to pay: P_15 of a settlement invoice (ROZ) is negative
  # when the advances exceed it, and any invoice may deduct an earlier overpayment (Rozliczenie).
  test "imports an invoice the seller owes a refund for, and never asks to pay it", %{
    organization_id: organization_id,
    scope: scope
  } do
    suffix = System.unique_integer([:positive])
    encryption_data = Encryption.generate_encryption_data()

    # Issued today: an older one would be settled as history, never asked to be paid.
    issue_date = Date.to_iso8601(Date.utc_today())

    documents = [
      {"ROZ", [kind: "ROZ", total_amount: "-2027.08"], "2027.08"},
      {"VAT", [total_amount: "-40.00"], "40.00"},
      {"VAT-OVERPAID", [total_amount: "100.00", deduction: "130.00"], "30.00"},
      {"UPR-OVERPAID", [kind: "UPR", total_amount: "100.00", deduction: "130.00"], "30.00"},
      {"ZAL-OVERPAID", [kind: "ZAL", total_amount: "100.00", deduction: "130.00"], "30.00"},
      {"VAT-COVERED", [total_amount: "100.00", deduction: "100.00"], "0.00"},
      {"VAT-PAYABLE", [total_amount: "100.00", deduction: "60.00"], "-40.00"}
    ]

    {zip_binary, encrypted_package} =
      build_encrypted_package(
        for {name, opts, _amount} <- documents do
          %{
            ksef_number: "KSEF-#{name}-#{suffix}",
            xml: invoice_xml([invoice_identifier: name, issue_date: issue_date] ++ opts),
            permanent_storage_date: "2026-03-06T12:34:56Z"
          }
        end,
        encryption_data
      )

    part =
      package_part(zip_binary, encrypted_package, "https://ksef.example/downloads/package-roz")

    Req.Test.stub(:ksef_api, fn conn ->
      case conn.request_path do
        "/invoices/exports/export-ref-roz" ->
          Req.Test.json(conn, %{
            "status" => %{"code" => 200},
            "package" => %{"parts" => [part], "isTruncated" => false}
          })

        "/downloads/package-roz" ->
          Plug.Conn.send_resp(conn, 200, encrypted_package)

        _ ->
          Plug.Conn.send_resp(conn, 404, "unexpected request: #{conn.request_path}")
      end
    end)

    assert :ok =
             perform_job(
               FetchWorker,
               poll_export_args(organization_id, encryption_data, "export-ref-roz")
             )

    amounts =
      for {name, _opts, _amount} <- documents, into: %{} do
        [invoice] = cost_invoices_by_ksef_number(["KSEF-#{name}-#{suffix}"], scope)

        {name, {invoice.invoice_type, invoice.amount |> Money.to_decimal() |> Decimal.round(2) |> Decimal.to_string()}}
      end

    assert amounts ==
             Map.new(documents, fn {name, opts, amount} ->
               {name, {%{"ROZ" => :roz, "UPR" => :upr, "ZAL" => :zal}[opts[:kind]] || :vat, amount}}
             end)

    assert [%{transfer: %{amount: to_pay}}] = CostInvoiceTransfers.list(scope)
    assert Money.equal?(to_pay, Money.new(:PLN, "40.00"))

    assert [%{invoice_identifier: "VAT-PAYABLE"}] =
             Invoicing.list_cost_invoices!(%{overdue_on: ~D[2026-04-01], merge_corrections: true},
               scope: scope
             )
  end

  test "lists each cost invoice it fails to import in the job meta and still counts as a fetch",
       %{
         organization_id: organization_id,
         scope: scope
       } do
    started_at = DateTime.utc_now()
    imported_number = "KSEF-OK-#{System.unique_integer([:positive])}"
    failed_number = "KSEF-FAILED-#{System.unique_integer([:positive])}"
    encryption_data = Encryption.generate_encryption_data()

    # An invoice without a number cannot be saved.
    {zip_binary, encrypted_package} =
      build_encrypted_package(
        [
          %{
            ksef_number: imported_number,
            xml: invoice_xml(invoice_identifier: "FV/2026/001", total_amount: "10.00"),
            permanent_storage_date: "2026-03-06T12:34:56Z"
          },
          %{
            ksef_number: failed_number,
            xml: invoice_xml(invoice_identifier: "", total_amount: "10.00"),
            permanent_storage_date: "2026-03-06T12:34:56Z"
          }
        ],
        encryption_data
      )

    part =
      package_part(zip_binary, encrypted_package, "https://ksef.example/downloads/package-failed")

    Req.Test.stub(:ksef_api, fn conn ->
      case conn.request_path do
        "/invoices/exports/export-ref-failed" ->
          Req.Test.json(conn, %{
            "status" => %{"code" => 200},
            "package" => %{"parts" => [part], "isTruncated" => false}
          })

        "/downloads/package-failed" ->
          Plug.Conn.send_resp(conn, 200, encrypted_package)
      end
    end)

    # A job stored in the database, so the meta the worker stamps can be read back.
    Oban.Testing.with_testing_mode(:manual, fn ->
      job =
        organization_id
        |> poll_export_args(encryption_data, "export-ref-failed")
        |> Map.put("subject_type", "Subject2")
        |> FetchWorker.new()
        |> Oban.insert!()

      assert {%{failure: 1}, _log} = with_log(fn -> Oban.drain_queue(queue: :ksef_fetch) end)

      assert %{
               errors: [%{"error" => error}],
               meta: %{
                 "created" => 1,
                 "failed" => 1,
                 "failed_invoices" => [%{"ksef_number" => ^failed_number, "reason" => reason}]
               }
             } = Repo.get!(Oban.Job, job.id, prefix: "oban")

      kind =
        "Elixir.Ash.Error.Invalid:Elixir.Ash.Error.Changes.InvalidChanges" <>
          ":field=seller+sale_date+issue_date+items_list+amount+invoice_identifier"

      assert error =~ ~s(UnsavedInvoicesError{count: 1, error_kinds: ["create:#{kind}"]})
      assert reason =~ "stage=create error_kind=#{kind}"

      # The job failed, but the package was read, so newer invoices are not missing.
      assert %DateTime{} = Ksef.last_cost_fetch_at(scope, started_at)
    end)
  end

  test "a fetch that could not save the newest cost invoice counts only once a retry saves it", %{
    organization_id: organization_id,
    scope: scope
  } do
    started_at = DateTime.utc_now()
    encryption_data = Encryption.generate_encryption_data()
    older_number = "KSEF-OLDER-#{System.unique_integer([:positive])}"
    newest_number = "KSEF-NEWEST-#{System.unique_integer([:positive])}"

    stub_package = fn newest_identifier ->
      {zip_binary, encrypted_package} =
        build_encrypted_package(
          [
            %{
              ksef_number: older_number,
              xml: invoice_xml(invoice_identifier: "FV/2026/001", total_amount: "10.00"),
              permanent_storage_date: "2026-03-06T12:34:56Z"
            },
            %{
              ksef_number: newest_number,
              xml: invoice_xml(invoice_identifier: newest_identifier, total_amount: "20.00"),
              permanent_storage_date: "2026-03-07T12:34:56Z"
            }
          ],
          encryption_data
        )

      part = package_part(zip_binary, encrypted_package, "https://ksef.example/downloads/newest")

      Req.Test.stub(:ksef_api, fn conn ->
        case conn.request_path do
          "/invoices/exports/export-ref-newest" ->
            Req.Test.json(conn, %{
              "status" => %{"code" => 200},
              "package" => %{"parts" => [part], "isTruncated" => false}
            })

          "/downloads/newest" ->
            Plug.Conn.send_resp(conn, 200, encrypted_package)
        end
      end)
    end

    Oban.Testing.with_testing_mode(:manual, fn ->
      job =
        organization_id
        |> poll_export_args(encryption_data, "export-ref-newest")
        |> Map.put("subject_type", "Subject2")
        |> FetchWorker.new()
        |> Oban.insert!()

      # An invoice without a number cannot be saved.
      stub_package.("")
      assert {%{failure: 1}, _log} = with_log(fn -> Oban.drain_queue(queue: :ksef_fetch) end)
      assert Ksef.last_cost_fetch_at(scope, started_at) == nil

      stub_package.("FV/2026/002")
      :ok = Oban.retry_job(job.id)
      assert %{success: 1} = Oban.drain_queue(queue: :ksef_fetch)
      assert %DateTime{} = Ksef.last_cost_fetch_at(scope, started_at)
    end)
  end

  for {newer?, name} <- [
        {false, "a later fetch imports a cost invoice that failed to save, once its cause is fixed"},
        {true, "a later fetch imports a cost invoice that failed to save, also when a newer one was saved"}
      ] do
    @tag newer?: newer?
    test name, %{organization_id: organization_id, scope: scope, newer?: newer?} do
      session_actor = %SystemActor{org_id: organization_id, role: :ksef_session}
      session_scope = %{scope | actor: session_actor}

      put_ksef_encryption_certificate()

      failing_number = "KSEF-FAILING-#{System.unique_integer([:positive])}"
      newer_number = "KSEF-NEWER-#{System.unique_integer([:positive])}"
      now = DateTime.utc_now(:second)

      # An invoice without a number cannot be saved.
      failing = fn identifier ->
        %{
          ksef_number: failing_number,
          xml: invoice_xml(invoice_identifier: identifier, total_amount: "10.00"),
          permanent_storage_date: now |> DateTime.shift(day: -3) |> DateTime.to_iso8601()
        }
      end

      newer = %{
        ksef_number: newer_number,
        xml: invoice_xml(invoice_identifier: "FV/2026/002", total_amount: "20.00"),
        permanent_storage_date: now |> DateTime.shift(day: -2) |> DateTime.to_iso8601()
      }

      newer = if newer?, do: [newer], else: []

      # An invoice imported earlier, so the fetch starts there and not at the start of the history.
      organization_id
      |> insert_existing_cost_invoice!("KSEF-EARLIER-#{System.unique_integer([:positive])}")
      |> Ecto.Changeset.change(ksef_permanent_storage_date: now |> DateTime.shift(day: -10) |> DateTime.to_naive())
      |> Repo.update!()

      Oban.Testing.with_testing_mode(:manual, fn ->
        # The first fetch: the job uses up its attempts on the failing invoice.
        first = run_cost_fetch!(scope, [failing.("") | newer])
        assert first.state == "discarded"
        assert first.meta["failed"] == 1

        saved = cost_invoices_by_ksef_number([failing_number, newer_number], scope)
        assert Enum.map(saved, & &1.ksef_number) == Enum.map(newer, & &1.ksef_number)

        assert [%{ksef_number: ^failing_number}] =
                 SkippedKsefCostInvoice.read!(scope: session_scope)

        # The next one, with the cause fixed: KSeF would now serve an invoice that imports.
        second = run_cost_fetch!(scope, [failing.("FV/2026/001") | newer])
        assert second.state == "completed"

        assert length(cost_invoices_by_ksef_number([failing_number], scope)) == 1,
               "not fetched again: the export started from #{second.args["date_from"]}"

        assert SkippedKsefCostInvoice.read!(scope: session_scope) == []
      end)
    end
  end

  # The job queues the next page before it saves this one, so the next page is saved also when this
  # job never gets past the crash.
  test "a later fetch imports the cost invoices a job that crashed on every attempt never saved",
       %{
         organization_id: organization_id,
         scope: scope
       } do
    put_ksef_encryption_certificate()

    suffix = System.unique_integer([:positive])
    now = DateTime.utc_now(:second)
    stored_at = fn days_ago -> now |> DateTime.shift(day: -days_ago) |> DateTime.to_iso8601() end

    invoices =
      for number <- 1..4 do
        %{
          ksef_number: "KSEF-PAGE-#{number}-#{suffix}",
          xml: invoice_xml(invoice_identifier: "FV/2026/#{number}", total_amount: "10.00"),
          permanent_storage_date: stored_at.(6 - number)
        }
      end

    [first, second, third, next_page] = Enum.map(invoices, & &1.ksef_number)

    saved = fn ->
      [first, second, third, next_page]
      |> cost_invoices_by_ksef_number(scope)
      |> Enum.map(& &1.ksef_number)
      |> Enum.sort()
    end

    # An invoice imported earlier, so the fetch starts there and not at the start of the history.
    organization_id
    |> insert_existing_cost_invoice!("KSEF-EARLIER-#{suffix}")
    |> Ecto.Changeset.change(ksef_permanent_storage_date: now |> DateTime.shift(day: -10) |> DateTime.to_naive())
    |> Repo.update!()

    Oban.Testing.with_testing_mode(:manual, fn ->
      start_cost_fetch!(scope, invoices, 3)
      restore_storage = break_storage_after_next_cost_invoice()

      # The export, then the three attempts of its first page.
      with_log(fn ->
        for _drain <- 1..4, do: Oban.drain_queue(queue: :ksef_fetch, with_scheduled: true)
      end)

      assert [%{state: "discarded", errors: [_, _, _]}, _next_page] = cost_fetch_pages(scope)
      assert saved.() == [first]

      restore_storage.()
      # A page starts at the last invoice of the one before it, so that one arrives again.
      assert [_crashed, %{state: "completed"}] = finish_cost_fetch!(scope)
      assert saved.() == [first, third, next_page]

      # The next fetch goes back to the crashed page, no further, and saves what is missing.
      start_cost_fetch!(scope, invoices, 3)
      assert [%{state: "completed", args: args} | _] = finish_cost_fetch!(scope)

      assert saved.() == [first, second, third, next_page],
             "not fetched again: the export started from #{args["date_from"]}"

      assert args["date_from"] == stored_at.(5)
      assert SkippedKsefCostInvoice.read!(scope: scope) == []

      # Nothing is missing any more, so the one after it starts from the newest invoice.
      start_cost_fetch!(scope, invoices, 3)
      assert [%{args: args}] = finish_cost_fetch!(scope)
      assert args["date_from"] == stored_at.(2)
    end)
  end

  # Runs a whole fetch as the dispatcher starts it, against a KSeF that holds `invoices`.
  # Returns the finished poll job.
  defp run_cost_fetch!(scope, invoices) do
    start_cost_fetch!(scope, invoices, length(invoices))
    [poll] = finish_cost_fetch!(scope)
    poll
  end

  # Queues a fetch as the dispatcher does. KSeF exports the invoices stored from the requested date
  # on, at most `page_size` at a time, encrypted with the key of the job that polls for them.
  defp start_cost_fetch!(scope, invoices, page_size) do
    {:ok, packages} = Agent.start_link(fn -> %{} end)

    Req.Test.stub(:ksef_api, fn conn ->
      case {conn.method, conn.path_info} do
        {"POST", ["invoices", "exports"]} ->
          reference = "export-ref-#{System.unique_integer([:positive])}"
          Req.Test.json(Plug.Conn.put_status(conn, 201), %{"referenceNumber" => reference})

        {"GET", ["invoices", "exports", reference]} ->
          {package, encrypted_package} = export_page(reference, invoices, page_size)
          Agent.update(packages, &Map.put(&1, reference, encrypted_package))
          Req.Test.json(conn, %{"status" => %{"code" => 200}, "package" => package})

        {"GET", ["downloads", reference]} ->
          Plug.Conn.send_resp(conn, 200, Agent.get(packages, &Map.fetch!(&1, reference)))
      end
    end)

    Repo.delete_all(Oban.Job, oban_jobs: true)
    assert :ok = Ksef.fetch_new_invoices(scope)

    Repo.delete_all(
      from(j in Oban.Job, where: fragment("?->>'subject_type'", j.args) == "Subject1"),
      oban_jobs: true
    )
  end

  defp export_page(reference, invoices, page_size) do
    [%{args: args}] =
      Repo.all(
        from(j in Oban.Job, where: fragment("?->>'reference_number'", j.args) == ^reference),
        oban_jobs: true
      )

    {:ok, from, _offset} = DateTime.from_iso8601(args["date_from"])

    {page, rest} =
      invoices
      |> Enum.reject(fn %{permanent_storage_date: date} ->
        {:ok, date, _offset} = DateTime.from_iso8601(date)
        DateTime.before?(date, from)
      end)
      |> Enum.split(page_size)

    encryption_data = %{
      key: args["export_key"] |> Base.decode64!() |> Firmowid.Vault.decrypt!(),
      iv: Base.decode64!(args["encryption_iv"])
    }

    {zip_binary, encrypted_package} = build_encrypted_package(page, encryption_data)

    package = %{
      "parts" => [
        package_part(zip_binary, encrypted_package, "https://ksef.example/downloads/#{reference}")
      ],
      "isTruncated" => rest != [],
      "lastPermanentStorageDate" => List.last(page).permanent_storage_date,
      "permanentStorageHwmDate" => DateTime.to_iso8601(DateTime.utc_now())
    }

    {package, encrypted_package}
  end

  # Runs the queued jobs of a fetch with all their attempts. Returns its poll jobs, one per page.
  defp finish_cost_fetch!(scope) do
    with_log(fn ->
      Oban.drain_queue(queue: :ksef_fetch, with_scheduled: true, with_recursion: true)
    end)

    cost_fetch_pages(scope)
  end

  defp cost_fetch_pages(scope) do
    Repo.all(
      from(j in Oban.Job,
        where:
          fragment("?->>'action'", j.args) == "poll_export" and
            fragment("?->>'organization_id'", j.args) == ^scope.tenant,
        order_by: j.id
      ),
      oban_jobs: true
    )
  end

  # Uploading an invoice's file raises while the storage does not answer. Returns a function that
  # brings the storage back.
  defp break_storage_after_next_cost_invoice do
    s3_config = Application.fetch_env!(:firmowid, :s3)
    handler = "break-storage-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:firmowid, :repo, :query],
      fn _event, _measurements, %{query: query}, _config ->
        if query =~ ~r/^INSERT INTO ("public"\.)?"cost_invoices"/ do
          Application.put_env(:firmowid, :s3, Keyword.put(s3_config, :port, 1))
        end
      end,
      nil
    )

    restore = fn ->
      :telemetry.detach(handler)
      Application.put_env(:firmowid, :s3, s3_config)
    end

    on_exit(restore)
    restore
  end

  defp put_ksef_encryption_certificate do
    Cachex.put(
      :ksef,
      {:public_key, "SymmetricKeyEncryption"},
      X509.Certificate.self_signed(X509.PrivateKey.new_rsa(2048), "/CN=KSeF Encryption")
    )

    on_exit(fn -> Cachex.del(:ksef, {:public_key, "SymmetricKeyEncryption"}) end)
  end

  test "skips already imported KSeF invoices while importing new ones from a mocked export", %{
    organization_id: organization_id,
    scope: scope
  } do
    existing_ksef_number = "KSEF-DUP-#{System.unique_integer([:positive])}"
    new_ksef_number = "KSEF-NEW-#{System.unique_integer([:positive])}"
    storage_date = "2026-03-07T08:00:00Z"
    encryption_data = Encryption.generate_encryption_data()

    insert_existing_cost_invoice!(organization_id, existing_ksef_number)

    {zip_binary, encrypted_package} =
      build_encrypted_package(
        [
          %{
            ksef_number: existing_ksef_number,
            xml: invoice_xml(invoice_identifier: "FETCH/DUPLICATE/001", total_amount: "50.00"),
            permanent_storage_date: storage_date
          },
          %{
            ksef_number: new_ksef_number,
            xml: invoice_xml(invoice_identifier: "FETCH/NEW/002", total_amount: "75.50"),
            permanent_storage_date: storage_date
          }
        ],
        encryption_data
      )

    part = package_part(zip_binary, encrypted_package, "https://ksef.example/downloads/package-2")

    Req.Test.stub(:ksef_api, fn conn ->
      case conn.request_path do
        "/invoices/exports/export-ref-2" ->
          Req.Test.json(conn, %{
            "status" => %{"code" => 200},
            "package" => %{"parts" => [part], "isTruncated" => false}
          })

        "/downloads/package-2" ->
          Plug.Conn.send_resp(conn, 200, encrypted_package)

        _ ->
          Plug.Conn.send_resp(conn, 404, "unexpected request: #{conn.request_path}")
      end
    end)

    assert :ok =
             perform_job(
               FetchWorker,
               poll_export_args(organization_id, encryption_data, "export-ref-2")
             )

    invoices = cost_invoices_by_ksef_number([existing_ksef_number, new_ksef_number], scope)

    assert Enum.count(invoices, &(&1.ksef_number == existing_ksef_number)) == 1

    imported_invoice = Enum.find(invoices, &(&1.ksef_number == new_ksef_number))
    assert imported_invoice
    assert imported_invoice.invoice_identifier == "FETCH/NEW/002"
    assert Decimal.equal?(Money.to_decimal(imported_invoice.amount), Decimal.new("-75.50"))
  end

  test "imports sales invoices issued outside Firmowid and skips its own", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    storage_date = "2026-03-08T09:00:00Z"

    confirmed =
      seed_sales_invoice!(organization_id, "FV/OWN/#{suffix}", ksef_number: "KSEF-OWN-#{suffix}")

    pending =
      seed_sales_invoice!(organization_id, "FV/PENDING/#{suffix}", locked_at: DateTime.utc_now())

    package = [
      %{ksef_number: confirmed.ksef_number, number: confirmed.invoice_number, kind: "VAT"},
      %{ksef_number: "KSEF-PENDING-#{suffix}", number: pending.invoice_number, kind: "VAT"},
      %{
        ksef_number: "KSEF-OTHER-#{suffix}",
        number: "OTHER/#{suffix}",
        kind: "VAT",
        seller_vat_prefix: "PL",
        swift: "WBKPPLPP",
        bank_name: "Bank Przykładowy",
        account_description: "Rachunek VAT",
        split_payment: true,
        payment_description: String.duplicate("x", 256)
      },
      %{ksef_number: "KSEF-UPR-#{suffix}", number: "UPR/#{suffix}", kind: "UPR"}
    ]

    package
    |> Enum.map(fn invoice ->
      %{
        ksef_number: invoice.ksef_number,
        xml:
          sales_invoice_xml(invoice.number,
            kind: invoice.kind,
            seller_vat_prefix: invoice[:seller_vat_prefix],
            swift: invoice[:swift],
            bank_name: invoice[:bank_name],
            account_description: invoice[:account_description],
            split_payment: invoice[:split_payment],
            payment_description: invoice[:payment_description]
          ),
        permanent_storage_date: storage_date
      }
    end)
    |> import_sales_package!(organization_id)
    |> skipped_ksef_numbers()
    |> then(&assert &1 == ["KSEF-UPR-#{suffix}"])

    invoices =
      SalesInvoice
      |> Ash.Query.load(:sales_invoice_items)
      |> then(
        &SalesInvoice.list!(%{documents: true},
          scope: sales_invoice_scope(organization_id),
          query: &1
        )
      )
      |> Map.new(&{&1.invoice_number, &1})

    assert map_size(invoices) == 3

    assert invoices[confirmed.invoice_number].ksef_permanent_storage_date ==
             ~N[2026-03-08 09:00:00]

    assert is_nil(invoices[pending.invoice_number].ksef_number)

    imported = invoices["OTHER/#{suffix}"]
    assert imported.ksef_number == "KSEF-OTHER-#{suffix}"
    assert imported.issue_date == ~D[2026-03-06]
    assert imported.seller_display_name == "Other Software Seller"
    assert imported.seller_vat_prefix == "PL"
    assert imported.buyer_full_name == "Kupiec Sp. z o.o."
    assert imported.seller_account_number == "12345678901234567890123456"
    assert imported.seller_account_swift == "WBKPPLPP"
    assert imported.seller_account_bank_name == "Bank Przykładowy"
    assert imported.seller_account_description == "Rachunek VAT"
    assert imported.split_payment
    assert imported.payment_method == nil
    assert imported.payment_description == String.duplicate("x", 256)

    assert [%{name: "Usługa", unit_price: unit_price, vat_rate: "23"}] =
             imported.sales_invoice_items

    assert Decimal.equal?(unit_price, Decimal.new("100.00"))

    # The skipped invoice stays listed for the organization until an import records it.
    assert [%{ksef_number: ksef_number, invoice_number: "UPR/" <> _, issue_date: ~D[2026-03-06]}] =
             Invoicing.list_skipped_ksef_sales_invoices!(scope: sales_invoice_scope(organization_id))

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: ksef_number,
                   xml: sales_invoice_xml("UPR/#{suffix}", []),
                   permanent_storage_date: storage_date
                 }
               ],
               organization_id
             )

    assert [] =
             Invoicing.list_skipped_ksef_sales_invoices!(scope: sales_invoice_scope(organization_id))
  end

  # An advance invoice documents a payment the buyer already made: its value is what was paid (P_15)
  # and, like one issued here, its payment is expected as a transaction the bank sync will match.
  test "imports an advance invoice for a payment received, expecting its payment", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    ksef_number = "KSEF-ZAL-#{suffix}"

    xml =
      sales_invoice_xml("ZAL-IMPORT/#{suffix}",
        kind: "ZAL",
        rows: "",
        order_xml: """
        <Zamowienie>
          <WartoscZamowienia>123.00</WartoscZamowienia>
          <ZamowienieWiersz>
            <NrWierszaZam>1</NrWierszaZam>
            <P_7Z>Usługa</P_7Z>
            <P_8AZ>szt.</P_8AZ>
            <P_8BZ>1</P_8BZ>
            <P_9AZ>100.00</P_9AZ>
            <P_11NettoZ>100.00</P_11NettoZ>
            <P_11VatZ>23.00</P_11VatZ>
            <P_12Z>23</P_12Z>
          </ZamowienieWiersz>
        </Zamowienie>
        """
      )

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: ksef_number,
                   xml: xml,
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    [invoice] =
      SalesInvoice
      |> Ash.Query.filter(ksef_number == ^ksef_number)
      |> Ash.Query.load(:sales_invoice_items)
      |> then(
        &SalesInvoice.list!(%{documents: true},
          scope: sales_invoice_scope(organization_id),
          query: &1
        )
      )

    invoice =
      Ash.load!(
        invoice,
        [
          :is_paid_on_issue,
          :gross_value,
          :amount_due,
          :expected_transactions,
          sales_invoice_items: [:net_value, :vat_value]
        ],
        scope: sales_invoice_scope(organization_id)
      )

    assert invoice.ksef_invoice_kind == :advance
    assert invoice.is_paid_on_issue
    assert is_nil(invoice.due_date)
    assert Decimal.equal?(invoice.gross_value, Decimal.new("123.00"))
    assert Decimal.equal?(Money.to_decimal(invoice.amount_due), Decimal.new("123.00"))

    assert [%{name: "Usługa", vat_rate: "23", net_value: net, vat_value: vat}] =
             invoice.sales_invoice_items

    assert Decimal.equal?(net, Decimal.new("100.00"))
    assert Decimal.equal?(vat, Decimal.new("23.00"))

    assert [%{date: ~D[2026-03-06], amount: amount}] = invoice.expected_transactions
    assert Decimal.equal?(Money.to_decimal(amount), Decimal.new("123.00"))
  end

  # A settlement invoice (ROZ, art. 106f ust. 3) states the whole order in its lines and only what
  # is left to pay after the advances in its totals, so the import deducts each advance it names.
  test "imports a settlement invoice, deducting the advance it settles", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    advance_number = "ZAL-ROZ/#{suffix}"
    advance_ksef_number = "KSEF-ZAL-ROZ-#{suffix}"
    settlement_ksef_number = "KSEF-ROZ-#{suffix}"

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml: settlement_advance_xml(advance_number),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 }
               ],
               organization_id
             )

    advance = imported_invoice(advance_ksef_number, organization_id)

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: settlement_ksef_number,
                   xml: settlement_xml("ROZ/#{suffix}", advance_ksef_number),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    settlement =
      settlement_ksef_number
      |> imported_invoice(organization_id)
      |> Ash.load!(
        [
          :gross_value,
          :amount_due,
          :expected_transactions,
          settlement_entries: [:advance_invoice]
        ],
        scope: sales_invoice_scope(organization_id)
      )

    assert settlement.ksef_invoice_kind == :settlement
    assert Decimal.equal?(settlement.gross_value, Decimal.new("123.00"))
    assert Decimal.equal?(Money.to_decimal(settlement.amount_due), Decimal.new("43.00"))
    assert settlement.expected_transactions == []

    assert [
             %{
               kind: :deduction,
               amount: deduction,
               reason: "Zaliczka nr " <> ^advance_number,
               advance_invoice: %{id: advance_id}
             }
           ] = settlement.settlement_entries

    assert advance_id == advance.id
    assert Decimal.equal?(deduction, Decimal.new("80.00"))

    # A transfer pays what it leaves, so payment matching lists it like a VAT invoice.
    assert settlement.id in Enum.map(
             Invoicing.list_sales_invoices!(%{},
               query: Ash.Query.filter(SalesInvoice, do: SalesInvoice.payable_filter()),
               scope: sales_invoice_scope(organization_id)
             ),
             & &1.id
           )
  end

  # Without lines the document states only what is left to pay, so that becomes the invoice. Deducting
  # the advance from it too would count the advance twice.
  test "imports a settlement invoice without lines at the amount it leaves to pay", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    advance_ksef_number = "KSEF-ZAL-NO-LINES-#{suffix}"

    settlement = fn ksef_number, net, vat, gross ->
      %{
        ksef_number: ksef_number,
        xml:
          sales_invoice_xml("#{ksef_number}/FV",
            kind: "ROZ",
            rows: "",
            totals: {Decimal.new(net), Decimal.new(vat)},
            gross_total: Decimal.new(gross),
            advances_xml: advances_xml(advance_ksef_number)
          ),
        permanent_storage_date: "2026-03-08T09:00:00Z"
      }
    end

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml: settlement_advance_xml("ZAL-NO-LINES/#{suffix}"),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 },
                 settlement.("KSEF-ROZ-LEFT-#{suffix}", "34.96", "8.04", "43.00"),
                 settlement.("KSEF-ROZ-PAID-#{suffix}", "0.00", "0.00", "0.00")
               ],
               organization_id
             )

    for {ksef_number, net, vat, gross} <- [
          {"KSEF-ROZ-LEFT-#{suffix}", "34.96", "8.04", "43.00"},
          {"KSEF-ROZ-PAID-#{suffix}", "0.00", "0.00", "0.00"}
        ] do
      invoice =
        ksef_number
        |> imported_invoice(organization_id)
        |> Ash.load!([:amount_due, :settlement_entries],
          scope: sales_invoice_scope(organization_id)
        )

      assert invoice.ksef_invoice_kind == :settlement
      assert invoice.settlement_entries == []
      assert Decimal.equal?(Money.to_decimal(invoice.amount_due), Decimal.new(gross))
      assert invoice.invoice_note == "Rozliczenie faktur zaliczkowych nr #{advance_ksef_number}."

      assert [{"Pozostała część zamówienia (stawka 23)", "1", ^net, ^net, ^vat, ^gross}] =
               line_amounts(invoice, organization_id)
    end
  end

  test "settles a settlement invoice its advance covers in full, leaving nothing to match", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    # Recent, so the reconciliation the import queues does not skip it as history.
    issue_date = Date.to_iso8601(Firmowid.LocalDate.today())
    advance_ksef_number = "KSEF-ZAL-ROZ-FULL-#{suffix}"
    settlement_ksef_number = "KSEF-ROZ-FULL-#{suffix}"

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml:
                     sales_invoice_xml("ZAL-ROZ-FULL/#{suffix}",
                       kind: "ZAL",
                       issue_date: issue_date,
                       lines: [{"Zaliczka", "100.00", false}]
                     ),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 },
                 %{
                   ksef_number: settlement_ksef_number,
                   xml:
                     sales_invoice_xml("ROZ-FULL/#{suffix}",
                       kind: "ROZ",
                       issue_date: issue_date,
                       totals: {Decimal.new("0.00"), Decimal.new("0.00")},
                       gross_total: Decimal.new("0.00"),
                       advances_xml:
                         "<FakturaZaliczkowa><NrKSeFFaZaliczkowej>#{advance_ksef_number}</NrKSeFFaZaliczkowej></FakturaZaliczkowa>"
                     ),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    scope = sales_invoice_scope(organization_id)
    settlement = imported_invoice(settlement_ksef_number, organization_id)

    matched = Invoicing.list_sales_invoices!(%{reconciliation: :matched}, scope: scope)
    assert settlement.id in Enum.map(matched, & &1.id)

    # Skipping it by hand still wins.
    skipped = Ash.Seed.update!(settlement, %{skip_invoicing: true}, tenant: organization_id)

    assert %{reconciliation_status: :skipped} =
             Ash.load!(skipped, :reconciliation_status, scope: scope)
  end

  # An advance invoice may be corrected before a settlement invoice settles it, as a settlement of a
  # lower order does, and then settles the advance the correction leaves.
  test "settles a corrected advance at the amount the correction leaves", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    advance_number = "ZAL-LOWERED/#{suffix}"
    advance_ksef_number = "KSEF-ZAL-LOWERED-#{suffix}"
    correction_ksef_number = "KSEF-KOR-ZAL-LOWERED-#{suffix}"
    settlement_ksef_number = "KSEF-ROZ-LOWERED-#{suffix}"

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml: settlement_advance_xml(advance_number),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 }
               ],
               organization_id
             )

    # The advance of 80.00 for the order of 123.00 is corrected to the 60.00 paid.
    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: correction_ksef_number,
                   xml:
                     sales_invoice_xml("KOR-ZAL-LOWERED/#{suffix}",
                       kind: "KOR_ZAL",
                       corrects: advance_ksef_number,
                       lines: [{"Zaliczka", "65.04", true}, {"Zaliczka", "48.78", false}],
                       amount_before: "80.00"
                     ),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    # The settlement states the 63.00 left to pay after the corrected advance.
    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: settlement_ksef_number,
                   xml:
                     sales_invoice_xml("ROZ-LOWERED/#{suffix}",
                       kind: "ROZ",
                       totals: {Decimal.new("51.22"), Decimal.new("11.78")},
                       gross_total: Decimal.new("63.00"),
                       advances_xml:
                         "<FakturaZaliczkowa><NrKSeFFaZaliczkowej>#{advance_ksef_number}</NrKSeFFaZaliczkowej></FakturaZaliczkowa>"
                     ),
                   permanent_storage_date: "2026-03-09T09:00:00Z"
                 }
               ],
               organization_id
             )

    scope = sales_invoice_scope(organization_id)

    settlement =
      settlement_ksef_number
      |> imported_invoice(organization_id)
      |> Ash.load!([:amount_due, settlement_entries: [:advance_invoice]], scope: scope)

    assert settlement.ksef_invoice_kind == :settlement
    assert Decimal.equal?(Money.to_decimal(settlement.amount_due), Decimal.new("63.00"))

    assert [
             %{
               kind: :deduction,
               amount: deduction,
               reason: "Zaliczka nr " <> ^advance_number,
               advance_invoice: %{ksef_number: ^advance_ksef_number}
             }
           ] = settlement.settlement_entries

    assert Decimal.equal?(deduction, Decimal.new("60.00"))
    assert Invoicing.list_skipped_ksef_sales_invoices!(scope: scope) == []
  end

  # KSeF stored the settlement before the correction, but it reaches Firmowid after it, as one
  # skipped at first does. Its document deducts the advance as it stood when KSeF stored it.
  test "settles an advance as it was before a correction KSeF stored later", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    advance_ksef_number = "KSEF-ZAL-BEFORE-#{suffix}"
    settlement_ksef_number = "KSEF-ROZ-BEFORE-#{suffix}"

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml: settlement_advance_xml("ZAL-BEFORE/#{suffix}"),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 },
                 %{
                   ksef_number: "KSEF-KOR-ZAL-BEFORE-#{suffix}",
                   xml:
                     sales_invoice_xml("KOR-ZAL-BEFORE/#{suffix}",
                       kind: "KOR_ZAL",
                       corrects: advance_ksef_number,
                       lines: [{"Zaliczka", "65.04", true}, {"Zaliczka", "48.78", false}],
                       amount_before: "80.00"
                     ),
                   permanent_storage_date: "2026-03-09T09:00:00Z"
                 }
               ],
               organization_id
             )

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: settlement_ksef_number,
                   xml: settlement_xml("ROZ-BEFORE/#{suffix}", advance_ksef_number),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    assert_settles(settlement_ksef_number, organization_id, deducted: "80.00", due: "43.00")

    assert_forecast(settlement_ksef_number, organization_id, net: "34.96", vat: "8.04")

    assert Invoicing.list_skipped_ksef_sales_invoices!(scope: sales_invoice_scope(organization_id)) ==
             []
  end

  # A collective correction states no part of its differences per invoice and rate, so each advance
  # it corrects takes a share of its totals.
  test "settles an advance a collective correction changed", %{organization_id: organization_id} do
    suffix = System.unique_integer([:positive])
    advance_ksef_number = "KSEF-ZAL-COL-#{suffix}"
    other_ksef_number = "KSEF-ZAL-COL-OTHER-#{suffix}"
    settlement_ksef_number = "KSEF-ROZ-COL-#{suffix}"

    collective = fn number, stored_at ->
      %{
        ksef_number: "KSEF-#{number}-#{suffix}",
        xml:
          sales_invoice_xml("#{number}/#{suffix}",
            kind: "KOR_ZAL",
            corrects: [advance_ksef_number, other_ksef_number],
            rows: "",
            totals: {"-20.00", "-4.60"},
            gross_total: "-24.60"
          ),
        permanent_storage_date: stored_at
      }
    end

    # Each of the two advances of 80.00 takes 12.30 of each correction. KSeF stored the second one
    # after the settlement, which deducts the 67.70 the first one leaves.
    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml: settlement_advance_xml("ZAL-COL/#{suffix}"),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 },
                 %{
                   ksef_number: other_ksef_number,
                   xml: settlement_advance_xml("ZAL-COL-OTHER/#{suffix}"),
                   permanent_storage_date: "2026-03-07T10:00:00Z"
                 },
                 collective.("KOR-COL-BEFORE", "2026-03-08T09:00:00Z"),
                 collective.("KOR-COL-AFTER", "2026-03-10T09:00:00Z")
               ],
               organization_id
             )

    settlement = fn net, vat, gross ->
      %{
        ksef_number: settlement_ksef_number,
        xml:
          sales_invoice_xml("ROZ-COL/#{suffix}",
            kind: "ROZ",
            totals: {Decimal.new(net), Decimal.new(vat)},
            gross_total: Decimal.new(gross),
            advances_xml: advances_xml(advance_ksef_number)
          ),
        permanent_storage_date: "2026-03-09T09:00:00Z"
      }
    end

    # Its totals are still compared: the same gross with 0.02 moved from net to VAT is skipped.
    assert {:error, error} =
             import_sales_package!([settlement.("44.94", "10.36", "55.30")], organization_id)

    assert skipped_ksef_numbers({:error, error}) == [settlement_ksef_number]

    assert :ok = import_sales_package!([settlement.("44.96", "10.34", "55.30")], organization_id)

    assert_settles(settlement_ksef_number, organization_id, deducted: "67.70", due: "55.30")
    assert_forecast(settlement_ksef_number, organization_id, net: "44.96", vat: "10.34")
  end

  # An issuer rounding the VAT of each line states 2.30 twice where Firmowid has 4.61 for the group,
  # so what is left to pay after the advance of 12.30 is a grosz lower in the document.
  test "imports a settlement invoice whose issuer rounds the VAT of each line", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    advance_ksef_number = "KSEF-ZAL-GROSZ-#{suffix}"
    settlement_ksef_number = "KSEF-ROZ-GROSZ-#{suffix}"

    settlement = fn gross ->
      %{
        ksef_number: settlement_ksef_number,
        xml:
          sales_invoice_xml("ROZ-GROSZ/#{suffix}",
            kind: "ROZ",
            lines: [{"Usługa", "10.02", false}, {"Dostawa", "10.02", false}],
            totals: {Decimal.new("10.04"), Decimal.new("2.30")},
            gross_total: Decimal.new(gross),
            advances_xml: advances_xml(advance_ksef_number)
          ),
        permanent_storage_date: "2026-03-08T09:00:00Z"
      }
    end

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml:
                     sales_invoice_xml("ZAL-GROSZ/#{suffix}",
                       kind: "ZAL",
                       lines: [{"Zaliczka", "10.00", false}]
                     ),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 }
               ],
               organization_id
             )

    scope = sales_invoice_scope(organization_id)

    # Two grosze off is more than the rounding of its one rate group explains.
    assert {:error, _error} = import_sales_package!([settlement.("12.33")], organization_id)

    assert [%{reason: "ksef_gross_total: " <> _}] =
             Invoicing.list_skipped_ksef_sales_invoices!(scope: scope)

    assert :ok = import_sales_package!([settlement.("12.34")], organization_id)

    # The lines stay as the document states them, and the deduction takes the grosz.
    assert_settles(settlement_ksef_number, organization_id, deducted: "12.31", due: "12.34")
    assert Invoicing.list_skipped_ksef_sales_invoices!(scope: scope) == []
  end

  test "imports a settlement invoice once the advance it settles is saved", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    advance_ksef_number = "KSEF-ZAL-LATE-#{suffix}"
    settlement_ksef_number = "KSEF-ROZ-LATE-#{suffix}"

    settlement = %{
      ksef_number: settlement_ksef_number,
      xml: settlement_xml("ROZ-LATE/#{suffix}", advance_ksef_number),
      permanent_storage_date: "2026-03-08T09:00:00Z"
    }

    assert {:error, error} = import_sales_package!([settlement], organization_id)
    assert skipped_ksef_numbers({:error, error}) == [settlement_ksef_number]

    assert [%{reason: "advance_invoice_ksef_numbers: " <> _}] =
             Invoicing.list_skipped_ksef_sales_invoices!(scope: sales_invoice_scope(organization_id))

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml: settlement_advance_xml("ZAL-LATE/#{suffix}"),
                   permanent_storage_date: "2026-03-09T09:00:00Z"
                 }
               ],
               organization_id
             )

    assert :ok = import_sales_package!([settlement], organization_id)

    assert [] =
             Invoicing.list_skipped_ksef_sales_invoices!(scope: sales_invoice_scope(organization_id))
  end

  # An advance issued outside KSeF leaves the order unreconciled, so its settlement states only the
  # amount left to pay and names the advance it settles.
  test "imports a settlement invoice that settles an advance issued outside KSeF", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    ksef_number = "KSEF-ROZ-OUTSIDE-#{suffix}"

    xml =
      sales_invoice_xml("ROZ-OUTSIDE/#{suffix}",
        kind: "ROZ",
        totals: {Decimal.new("34.96"), Decimal.new("8.04")},
        gross_total: Decimal.new("43.00"),
        advances_xml:
          "<FakturaZaliczkowa><NrKSeFZN>1</NrKSeFZN><NrFaZaliczkowej>ZAL/9/2026</NrFaZaliczkowej></FakturaZaliczkowa>"
      )

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: ksef_number,
                   xml: xml,
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    settlement =
      ksef_number
      |> imported_invoice(organization_id)
      |> Ash.load!(
        [:amount_due, :invoice_note, :settlement_entries],
        scope: sales_invoice_scope(organization_id)
      )

    assert settlement.ksef_invoice_kind == :settlement
    assert settlement.invoice_note == "Rozliczenie faktur zaliczkowych nr ZAL/9/2026."
    assert settlement.settlement_entries == []
    assert Decimal.equal?(Money.to_decimal(settlement.amount_due), Decimal.new("43.00"))

    assert [
             %{
               name: "Pozostała część zamówienia (stawka 23)",
               net_value: net,
               vat_value: vat
             }
           ] = settlement.sales_invoice_items

    assert Decimal.equal?(net, Decimal.new("34.96"))
    assert Decimal.equal?(vat, Decimal.new("8.04"))
  end

  # The foreign template states VAT as not applicable, while a settlement invoice may state its VAT
  # only in its totals.
  test "gives a foreign buyer's settlement invoice without lines the template of its totals", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])

    cases = [
      {"TAXED", "<P_13_1>100.00</P_13_1><P_14_1>23.00</P_14_1>", "123.00", :poland},
      {"UNTAXED", "<P_13_8>100.00</P_13_8>", "100.00", :foreign}
    ]

    assert :ok =
             cases
             |> Enum.map(fn {name, groups, gross, _type} ->
               %{
                 ksef_number: "KSEF-ROZ-#{name}-#{suffix}",
                 xml:
                   sales_invoice_xml("ROZ-#{name}/#{suffix}",
                     kind: "ROZ",
                     buyer: @foreign_buyer_xml,
                     rows: "",
                     groups_xml: groups,
                     gross_total: gross,
                     advances_xml:
                       "<FakturaZaliczkowa><NrKSeFZN>1</NrKSeFZN><NrFaZaliczkowej>ZAL/9/2026</NrFaZaliczkowej></FakturaZaliczkowa>"
                   ),
                 permanent_storage_date: "2026-03-08T09:00:00Z"
               }
             end)
             |> import_sales_package!(organization_id)

    for {name, _groups, _gross, type} <- cases do
      invoice = imported_invoice("KSEF-ROZ-#{name}-#{suffix}", organization_id)
      assert {name, invoice.invoice_type} == {name, type}
    end
  end

  # A correction of an advance invoice (KOR_ZAL) that states only its order changes the advance's
  # groups, so an advance imported from its order rows takes the change as a "Zaliczka" line.
  test "imports a correction of an advance invoice that states only its order", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    advance_ksef_number = "KSEF-ZAL-KOR-#{suffix}"
    correction_ksef_number = "KSEF-KOR-ZAL-#{suffix}"

    xml =
      sales_invoice_xml("ZAL-KOR/#{suffix}",
        kind: "ZAL",
        rows: "",
        order_xml: """
        <Zamowienie>
          <WartoscZamowienia>123.00</WartoscZamowienia>
          <ZamowienieWiersz>
            <NrWierszaZam>1</NrWierszaZam>
            <P_7Z>Usługa</P_7Z>
            <P_8AZ>szt.</P_8AZ>
            <P_8BZ>1</P_8BZ>
            <P_9AZ>100.00</P_9AZ>
            <P_11NettoZ>100.00</P_11NettoZ>
            <P_11VatZ>23.00</P_11VatZ>
            <P_12Z>23</P_12Z>
          </ZamowienieWiersz>
        </Zamowienie>
        """
      )

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml: xml,
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 }
               ],
               organization_id
             )

    advance = imported_invoice(advance_ksef_number, organization_id)

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: correction_ksef_number,
                   xml:
                     sales_invoice_xml("KOR-ZAL/#{suffix}",
                       kind: "KOR_ZAL",
                       corrects: advance_ksef_number,
                       rows: "",
                       order_xml: """
                       <Zamowienie>
                         <WartoscZamowienia>98.40</WartoscZamowienia>
                         <ZamowienieWiersz>
                           <NrWierszaZam>1</NrWierszaZam>
                           <P_7Z>Usługa</P_7Z>
                           <P_8AZ>szt.</P_8AZ>
                           <P_8BZ>1</P_8BZ>
                           <P_9AZ>100.00</P_9AZ>
                           <P_11NettoZ>100.00</P_11NettoZ>
                           <P_11VatZ>23.00</P_11VatZ>
                           <P_12Z>23</P_12Z>
                           <StanPrzedZ>1</StanPrzedZ>
                         </ZamowienieWiersz>
                         <ZamowienieWiersz>
                           <NrWierszaZam>2</NrWierszaZam>
                           <P_7Z>Usługa</P_7Z>
                           <P_8AZ>szt.</P_8AZ>
                           <P_8BZ>1</P_8BZ>
                           <P_9AZ>80.00</P_9AZ>
                           <P_11NettoZ>80.00</P_11NettoZ>
                           <P_11VatZ>18.40</P_11VatZ>
                           <P_12Z>23</P_12Z>
                         </ZamowienieWiersz>
                       </Zamowienie>
                       """,
                       totals: {Decimal.new("-20.00"), Decimal.new("-4.60")},
                       gross_total: Decimal.new("-24.60"),
                       amount_before: "123.00"
                     ),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    scope = sales_invoice_scope(organization_id)

    correction =
      correction_ksef_number
      |> imported_invoice(organization_id)
      |> Ash.load!([:gross_value], scope: scope)

    advance = Ash.load!(advance, [:effective_amount], scope: scope)

    assert correction.ksef_invoice_kind == :kor_advance
    assert correction.corrected_invoice_id == advance.id
    assert Decimal.equal?(correction.gross_value, Decimal.new("98.40"))
    assert lines(correction) == [{"Usługa", "100.00"}, {"Zaliczka (stawka 23)", "-20.00"}]
    # The line a difference adds has one unit.
    assert quantities(correction) == ["1", "1"]
    # The advance invoice stands at the advance the correction leaves.
    assert Decimal.equal?(Money.to_decimal(advance.effective_amount), Decimal.new("98.40"))

    assert Invoicing.list_skipped_ksef_sales_invoices!(scope: scope) == []
  end

  # An advance for part of an order is invoiced by rate group, so its "Zaliczka" line is what a
  # correction that repeats the order unchanged changes.
  test "imports a correction of a group advance invoice that repeats its order unchanged", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    advance_ksef_number = "KSEF-ZAL-GROUP-#{suffix}"
    correction_ksef_number = "KSEF-KOR-ZAL-GROUP-#{suffix}"

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml: group_advance_xml("ZAL-GROUP/#{suffix}"),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 }
               ],
               organization_id
             )

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: correction_ksef_number,
                   xml:
                     sales_invoice_xml("KOR-ZAL-GROUP/#{suffix}",
                       kind: "KOR_ZAL",
                       corrects: advance_ksef_number,
                       rows: "",
                       order_xml: order_xml([{"100.00", true}, {"100.00", false}]),
                       totals: {Decimal.new("-10.00"), Decimal.new("-2.30")},
                       gross_total: Decimal.new("-12.30"),
                       amount_before: "36.90"
                     ),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    assert_grouped_correction_imported(
      correction_ksef_number,
      advance_ksef_number,
      organization_id
    )
  end

  # A correction that states neither its lines nor its order changes only the advance's groups.
  test "imports a correction of a group advance invoice that states no lines", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    advance_ksef_number = "KSEF-ZAL-GROUP-EMPTY-#{suffix}"
    correction_ksef_number = "KSEF-KOR-ZAL-GROUP-EMPTY-#{suffix}"

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml: group_advance_xml("ZAL-GROUP-EMPTY/#{suffix}"),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 }
               ],
               organization_id
             )

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: correction_ksef_number,
                   xml:
                     sales_invoice_xml("KOR-ZAL-GROUP-EMPTY/#{suffix}",
                       kind: "KOR_ZAL",
                       corrects: advance_ksef_number,
                       rows: "",
                       totals: {Decimal.new("-10.00"), Decimal.new("-2.30")},
                       gross_total: Decimal.new("-12.30"),
                       amount_before: "36.90"
                     ),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    assert_grouped_correction_imported(
      correction_ksef_number,
      advance_ksef_number,
      organization_id
    )
  end

  defp assert_grouped_correction_imported(correction_ksef_number, advance_ksef_number, organization_id) do
    scope = sales_invoice_scope(organization_id)

    correction =
      correction_ksef_number
      |> imported_invoice(organization_id)
      |> Ash.load!([:gross_value], scope: scope)

    advance =
      advance_ksef_number
      |> imported_invoice(organization_id)
      |> Ash.load!([:effective_amount], scope: scope)

    assert correction.ksef_invoice_kind == :kor_advance
    assert correction.corrected_invoice_id == advance.id
    assert Decimal.equal?(correction.gross_value, Decimal.new("24.60"))
    assert lines(correction) == [{"Zaliczka (stawka 23)", "20.00"}]
    assert quantities(correction) == ["1"]
    assert Decimal.equal?(Money.to_decimal(advance.effective_amount), Decimal.new("24.60"))
    assert Invoicing.list_skipped_ksef_sales_invoices!(scope: scope) == []
  end

  # Such a correction changes the price of the advance's one unit, however many of them follow.
  test "keeps the quantity of a group advance invoice that several corrections change", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    advance_ksef_number = "KSEF-ZAL-TWICE-#{suffix}"

    correction = fn index, amount_before ->
      %{
        ksef_number: "KSEF-KOR-ZAL-TWICE-#{index}-#{suffix}",
        xml:
          sales_invoice_xml("KOR-ZAL-TWICE-#{index}/#{suffix}",
            kind: "KOR_ZAL",
            corrects: advance_ksef_number,
            rows: "",
            totals: {"-10.00", "-2.30"},
            gross_total: "-12.30",
            amount_before: amount_before
          ),
        permanent_storage_date: "2026-03-0#{7 + index}T09:00:00Z"
      }
    end

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml: group_advance_xml("ZAL-TWICE/#{suffix}"),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 },
                 correction.(1, "36.90"),
                 correction.(2, "24.60")
               ],
               organization_id
             )

    for {index, price, vat, gross} <- [
          {1, "20.00", "4.60", "24.60"},
          {2, "10.00", "2.30", "12.30"}
        ] do
      assert [line] =
               "KSEF-KOR-ZAL-TWICE-#{index}-#{suffix}"
               |> imported_invoice(organization_id)
               |> line_amounts(organization_id)

      assert line == {"Zaliczka (stawka 23)", "1", price, price, vat, gross}
    end
  end

  test "imports a correction of a group advance invoice that changes only its VAT", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    advance_ksef_number = "KSEF-ZAL-VAT-#{suffix}"
    correction_ksef_number = "KSEF-KOR-ZAL-VAT-#{suffix}"

    # The 8% group states zeros, so it changes nothing and adds no line.
    groups_xml =
      "<P_13_1>0.00</P_13_1><P_14_1>-0.90</P_14_1><P_13_2>0.00</P_13_2><P_14_2>0.00</P_14_2>"

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml: group_advance_xml("ZAL-VAT/#{suffix}"),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 },
                 %{
                   ksef_number: correction_ksef_number,
                   xml:
                     sales_invoice_xml("KOR-ZAL-VAT/#{suffix}",
                       kind: "KOR_ZAL",
                       corrects: advance_ksef_number,
                       rows: "",
                       groups_xml: groups_xml,
                       gross_total: "-0.90",
                       amount_before: "36.90"
                     ),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    correction = imported_invoice(correction_ksef_number, organization_id)

    assert line_amounts(correction, organization_id) ==
             [{"Zaliczka (stawka 23)", "1", "30.00", "30.00", "6.00", "36.00"}]

    assert Invoicing.list_skipped_ksef_sales_invoices!(scope: sales_invoice_scope(organization_id)) == []
  end

  # A change of VAT alone does not tell 23% from 22% or 8% from 7%, which share a total in FA(3), so the
  # advance's own line does.
  test "changes only the VAT of a group advance invoice at 22% or 7%", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])

    cases = [
      {"22", 1, "6.60", "36.60", "5.70", "35.70"},
      {"7", 2, "2.10", "32.10", "1.20", "31.20"}
    ]

    assert :ok =
             cases
             |> Enum.flat_map(fn {rate, group, vat, gross, _vat_after, _gross_after} ->
               advance_ksef_number = "KSEF-ZAL-#{rate}-#{suffix}"

               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml:
                     sales_invoice_xml("ZAL-#{rate}/#{suffix}",
                       kind: "ZAL",
                       rows: "",
                       groups_xml: "<P_13_#{group}>30.00</P_13_#{group}><P_14_#{group}>#{vat}</P_14_#{group}>",
                       gross_total: gross
                     ),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 },
                 %{
                   ksef_number: "KSEF-KOR-ZAL-#{rate}-#{suffix}",
                   xml:
                     sales_invoice_xml("KOR-ZAL-#{rate}/#{suffix}",
                       kind: "KOR_ZAL",
                       corrects: advance_ksef_number,
                       rows: "",
                       groups_xml: "<P_13_#{group}>0.00</P_13_#{group}><P_14_#{group}>-0.90</P_14_#{group}>",
                       gross_total: "-0.90",
                       amount_before: gross
                     ),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ]
             end)
             |> import_sales_package!(organization_id)

    for {rate, _group, _vat, _gross, vat_after, gross_after} <- cases do
      correction = imported_invoice("KSEF-KOR-ZAL-#{rate}-#{suffix}", organization_id)

      assert line_amounts(correction, organization_id) ==
               [{"Zaliczka (stawka #{rate})", "1", "30.00", "30.00", vat_after, gross_after}]

      assert Enum.map(correction.sales_invoice_items, & &1.vat_rate) == [rate]
    end
  end

  # Such a correction, for example of the buyer's data, states neither a rate nor an amount to take its
  # template from.
  test "gives a correction that changes no amount the template of the invoice it corrects", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])

    cases = [
      {"TAXED", "<P_13_1>100.00</P_13_1><P_14_1>23.00</P_14_1>", "23", "123.00", [buyer: @foreign_buyer_xml], :poland},
      # The buyer's country, which the parser would choose by, changes to Poland.
      {"UNTAXED", "<P_13_8>100.00</P_13_8>", "np I", "100.00", [], :foreign}
    ]

    assert :ok =
             cases
             |> Enum.flat_map(fn {name, groups, rate, gross, buyer, _type} ->
               ksef_number = "KSEF-DATA-#{name}-#{suffix}"

               [
                 %{
                   ksef_number: ksef_number,
                   xml:
                     sales_invoice_xml("FV-DATA-#{name}/#{suffix}",
                       buyer: @foreign_buyer_xml,
                       rows:
                         "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>Usługa</P_7><P_8A>szt.</P_8A><P_8B>1</P_8B>" <>
                           "<P_9A>100.00</P_9A><P_11>100.00</P_11><P_12>#{rate}</P_12></FaWiersz>",
                       groups_xml: groups,
                       gross_total: gross
                     ),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 },
                 %{
                   ksef_number: "KSEF-KOR-DATA-#{name}-#{suffix}",
                   xml:
                     sales_invoice_xml(
                       "KOR-DATA-#{name}/#{suffix}",
                       [
                         kind: "KOR",
                         corrects: ksef_number,
                         rows: "",
                         groups_xml: "",
                         gross_total: "0"
                       ] ++ buyer
                     ),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ]
             end)
             |> import_sales_package!(organization_id)

    for {name, _groups, _rate, _gross, _buyer, type} <- cases do
      invoice = imported_invoice("KSEF-DATA-#{name}-#{suffix}", organization_id)
      correction = imported_invoice("KSEF-KOR-DATA-#{name}-#{suffix}", organization_id)

      assert {name, invoice.invoice_type, correction.invoice_type} == {name, type, type}
    end
  end

  # The document names only the exempt line, while the invoice keeps its line with VAT, which the
  # foreign template would state as not applicable.
  test "gives a correction of a mixed invoice's exempt line the template that shows VAT", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])

    row = fn name, net, rate, before ->
      "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>#{name}</P_7><P_8A>szt.</P_8A><P_8B>1</P_8B>" <>
        "<P_9A>#{net}</P_9A><P_11>#{net}</P_11><P_12>#{rate}</P_12>#{before}</FaWiersz>"
    end

    exempt_before = row.("Szkolenie", "50.00", "zw", "<StanPrzed>1</StanPrzed>")

    corrections = [
      {"STATE", exempt_before <> row.("Szkolenie", "40.00", "zw", "")},
      {"DIFFERENCE", row.("Szkolenie", "-10.00", "zw", "")}
    ]

    assert :ok =
             corrections
             |> Enum.flat_map(fn {name, rows} ->
               ksef_number = "KSEF-MIXED-#{name}-#{suffix}"

               [
                 %{
                   ksef_number: ksef_number,
                   xml:
                     sales_invoice_xml("FV-MIXED-#{name}/#{suffix}",
                       buyer: @foreign_buyer_xml,
                       rows:
                         row.("Usługa", "100.00", "23", "") <>
                           row.("Szkolenie", "50.00", "zw", ""),
                       groups_xml: "<P_13_1>100.00</P_13_1><P_14_1>23.00</P_14_1><P_13_7>50.00</P_13_7>",
                       gross_total: "173.00"
                     ),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 },
                 %{
                   ksef_number: "KSEF-KOR-MIXED-#{name}-#{suffix}",
                   xml:
                     sales_invoice_xml("KOR-MIXED-#{name}/#{suffix}",
                       kind: "KOR",
                       buyer: @foreign_buyer_xml,
                       corrects: ksef_number,
                       rows: rows,
                       groups_xml: "<P_13_7>-10.00</P_13_7>",
                       gross_total: "-10.00"
                     ),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ]
             end)
             |> import_sales_package!(organization_id)

    for {name, _rows} <- corrections do
      correction = imported_invoice("KSEF-KOR-MIXED-#{name}-#{suffix}", organization_id)

      assert {name, correction.invoice_type, lines(correction)} ==
               {name, :poland, [{"Usługa", "100.00"}, {"Szkolenie", "40.00"}]}
    end
  end

  # The foreign template states VAT as not applicable, so a correction that states no line takes its
  # template from the rate groups it changes.
  test "imports a lineless correction of a foreign buyer's advance by the rates it changes", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    taxed = "<P_13_1>30.00</P_13_1><P_14_1>6.90</P_14_1>"
    untaxed = "<P_13_7>100.00</P_13_7><P_13_8>100.00</P_13_8>"

    cases = [
      {"TAXED", taxed, "36.90", "<P_13_1>-10.00</P_13_1><P_14_1>-2.30</P_14_1>", "-12.30", :poland},
      {"MIXED", taxed <> untaxed, "236.90", "<P_13_1>-10.00</P_13_1><P_14_1>-2.30</P_14_1><P_13_8>-50.00</P_13_8>",
       "-62.30", :poland},
      {"VAT", taxed, "36.90", "<P_14_1>-0.90</P_14_1>", "-0.90", :poland},
      {"UNTAXED", untaxed, "200.00",
       "<P_13_1>0.00</P_13_1><P_14_1>0.00</P_14_1><P_13_7>-20.00</P_13_7><P_13_8>-50.00</P_13_8>", "-70.00", :foreign}
    ]

    assert :ok =
             cases
             |> Enum.flat_map(fn {name, advance, advance_gross, correction, correction_gross, _type} ->
               advance_ksef_number = "KSEF-ZAL-#{name}-#{suffix}"

               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml:
                     sales_invoice_xml("ZAL-#{name}/#{suffix}",
                       kind: "ZAL",
                       buyer: @foreign_buyer_xml,
                       rows: "",
                       groups_xml: advance,
                       gross_total: advance_gross
                     ),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 },
                 %{
                   ksef_number: "KSEF-KOR-ZAL-#{name}-#{suffix}",
                   xml:
                     sales_invoice_xml("KOR-ZAL-#{name}/#{suffix}",
                       kind: "KOR_ZAL",
                       buyer: @foreign_buyer_xml,
                       corrects: advance_ksef_number,
                       rows: "",
                       groups_xml: correction,
                       gross_total: correction_gross,
                       amount_before: advance_gross
                     ),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ]
             end)
             |> import_sales_package!(organization_id)

    for {name, _advance, _advance_gross, _correction, _correction_gross, type} <- cases do
      advance = imported_invoice("KSEF-ZAL-#{name}-#{suffix}", organization_id)
      correction = imported_invoice("KSEF-KOR-ZAL-#{name}-#{suffix}", organization_id)

      assert {name, advance.invoice_type, correction.invoice_type} == {name, type, type}
    end
  end

  # A correction of a settlement invoice (KOR_ROZ) states the order it corrects, and the settlement
  # keeps the advances it settled.
  test "imports a correction of a settlement invoice", %{organization_id: organization_id} do
    suffix = System.unique_integer([:positive])
    advance_ksef_number = "KSEF-ZAL-ROZ-KOR-#{suffix}"
    settlement_ksef_number = "KSEF-ROZ-KOR-#{suffix}"
    correction_ksef_number = "KSEF-KOR-ROZ-#{suffix}"

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml: settlement_advance_xml("ZAL-ROZ-KOR/#{suffix}"),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 },
                 %{
                   ksef_number: settlement_ksef_number,
                   xml: settlement_xml("ROZ-KOR/#{suffix}", advance_ksef_number),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    settlement = imported_invoice(settlement_ksef_number, organization_id)

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: correction_ksef_number,
                   xml:
                     sales_invoice_xml("KOR-ROZ/#{suffix}",
                       kind: "KOR_ROZ",
                       corrects: settlement_ksef_number,
                       lines: [{"Usługa", "100.00", true}, {"Usługa", "90.00", false}],
                       totals: {Decimal.new("-10.00"), Decimal.new("-2.30")},
                       gross_total: Decimal.new("-12.30"),
                       amount_before: "43.00"
                     ),
                   permanent_storage_date: "2026-03-09T09:00:00Z"
                 }
               ],
               organization_id
             )

    scope = sales_invoice_scope(organization_id)

    correction =
      correction_ksef_number
      |> imported_invoice(organization_id)
      |> Ash.load!([:gross_value], scope: scope)

    settlement =
      Ash.load!(settlement, [:amount_due, :effective_amount_due], scope: scope)

    assert correction.ksef_invoice_kind == :kor_settlement
    assert correction.corrected_invoice_id == settlement.id
    assert Decimal.equal?(correction.gross_value, Decimal.new("110.70"))
    assert Decimal.equal?(Money.to_decimal(settlement.amount_due), Decimal.new("43.00"))
    # What is left after the advance, at the order the correction states.
    assert Decimal.equal?(Money.to_decimal(settlement.effective_amount_due), Decimal.new("30.70"))

    assert Invoicing.list_skipped_ksef_sales_invoices!(scope: scope) == []
  end

  # A correction that changes nothing states no lines, so it leaves the settlement as it is.
  test "imports a zero-value correction of a settlement invoice", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    advance_ksef_number = "KSEF-ZAL-ROZ-ZERO-#{suffix}"
    settlement_ksef_number = "KSEF-ROZ-ZERO-#{suffix}"
    correction_ksef_number = "KSEF-KOR-ROZ-ZERO-#{suffix}"

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml: settlement_advance_xml("ZAL-ROZ-ZERO/#{suffix}"),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 },
                 %{
                   ksef_number: settlement_ksef_number,
                   xml: settlement_xml("ROZ-ZERO/#{suffix}", advance_ksef_number),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 },
                 %{
                   ksef_number: correction_ksef_number,
                   xml:
                     sales_invoice_xml("KOR-ROZ-ZERO/#{suffix}",
                       kind: "KOR_ROZ",
                       corrects: settlement_ksef_number,
                       rows: "",
                       totals: {Decimal.new("0"), Decimal.new("0")},
                       gross_total: Decimal.new("0"),
                       amount_before: "43.00"
                     ),
                   permanent_storage_date: "2026-03-09T09:00:00Z"
                 }
               ],
               organization_id
             )

    scope = sales_invoice_scope(organization_id)

    correction = imported_invoice(correction_ksef_number, organization_id)

    settlement =
      settlement_ksef_number
      |> imported_invoice(organization_id)
      |> Ash.load!([:amount_due, :effective_amount_due], scope: scope)

    assert correction.ksef_invoice_kind == :kor_settlement
    assert correction.corrected_invoice_id == settlement.id
    assert Decimal.equal?(Money.to_decimal(settlement.amount_due), Decimal.new("43.00"))
    assert Decimal.equal?(Money.to_decimal(settlement.effective_amount_due), Decimal.new("43.00"))
    assert Invoicing.list_skipped_ksef_sales_invoices!(scope: scope) == []
  end

  # The amount a correction states before it (P_15ZK) must be the one the document it corrects
  # states, or the correction corrects another document than Firmowid holds.
  test "leaves a correction whose amount before it differs for a later import", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    advance_ksef_number = "KSEF-ZAL-ROZ-BEFORE-#{suffix}"
    settlement_ksef_number = "KSEF-ROZ-BEFORE-#{suffix}"
    correction_ksef_number = "KSEF-KOR-ROZ-BEFORE-#{suffix}"

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml: settlement_advance_xml("ZAL-ROZ-BEFORE/#{suffix}"),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 },
                 %{
                   ksef_number: settlement_ksef_number,
                   xml: settlement_xml("ROZ-BEFORE/#{suffix}", advance_ksef_number),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    assert {:error, error} =
             import_sales_package!(
               [
                 %{
                   ksef_number: correction_ksef_number,
                   xml:
                     sales_invoice_xml("KOR-ROZ-BEFORE/#{suffix}",
                       kind: "KOR_ROZ",
                       corrects: settlement_ksef_number,
                       rows: "",
                       totals: {Decimal.new("0"), Decimal.new("0")},
                       gross_total: Decimal.new("0"),
                       amount_before: "123.00"
                     ),
                   permanent_storage_date: "2026-03-09T09:00:00Z"
                 }
               ],
               organization_id
             )

    assert skipped_ksef_numbers({:error, error}) == [correction_ksef_number]

    assert [%{reason: "ksef_amount_before: " <> _}] =
             Invoicing.list_skipped_ksef_sales_invoices!(scope: sales_invoice_scope(organization_id))
  end

  # KSeF rejects a repeated number only when the document kind repeats too, so an issuer may number
  # a correction as the advance invoice it names, whose number Firmowid already holds.
  test "imports a correction numbered like the advance invoice it names", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    advance_number = "ZAL-SAME-NUMBER/#{suffix}"
    advance_ksef_number = "KSEF-ZAL-SAME-#{suffix}"
    correction_ksef_number = "KSEF-KOR-ROZ-SAME-#{suffix}"

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: advance_ksef_number,
                   xml: settlement_advance_xml(advance_number),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 }
               ],
               organization_id
             )

    advance = imported_invoice(advance_ksef_number, organization_id)

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: correction_ksef_number,
                   xml:
                     sales_invoice_xml(advance_number,
                       kind: "KOR_ROZ",
                       corrects: advance_ksef_number,
                       rows: "",
                       totals: {Decimal.new("0"), Decimal.new("0")},
                       gross_total: Decimal.new("0"),
                       amount_before: "80.00"
                     ),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    scope = sales_invoice_scope(organization_id)
    correction = imported_invoice(correction_ksef_number, organization_id)

    assert correction.ksef_invoice_kind == :kor_settlement
    assert correction.invoice_number == advance_number
    assert correction.corrected_invoice_id == advance.id

    # The correction changes nothing, so the advance keeps the amount it states.
    advance = Ash.load!(advance, [:effective_amount], scope: scope)
    assert Decimal.equal?(Money.to_decimal(advance.effective_amount), Decimal.new("80.00"))

    assert Invoicing.list_skipped_ksef_sales_invoices!(scope: scope) == []
  end

  # Within one kind KSeF still rejects a repeated number, so a second document of that kind and
  # number stays for a later import.
  test "leaves a second document of the same kind and number for a later import", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    number = "ZAL-SAME-KIND/#{suffix}"
    second_ksef_number = "KSEF-ZAL-SAME-KIND-#{suffix}"

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: "KSEF-ZAL-SAME-KIND-FIRST-#{suffix}",
                   xml: settlement_advance_xml(number),
                   permanent_storage_date: "2026-03-07T09:00:00Z"
                 }
               ],
               organization_id
             )

    assert {:error, error} =
             import_sales_package!(
               [
                 %{
                   ksef_number: second_ksef_number,
                   xml: settlement_advance_xml(number),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    assert skipped_ksef_numbers({:error, error}) == [second_ksef_number]

    assert [%{reason: "invoice number already used in Firmowid"}] =
             Invoicing.list_skipped_ksef_sales_invoices!(scope: sales_invoice_scope(organization_id))
  end

  # Oban runs inline in tests, so the reconciliation queued by the import settles at once: without
  # bank transactions, it skips the invoices issued more than two months before.
  test "settles invoices issued more than two months before their import", %{
    organization_id: organization_id,
    scope: scope
  } do
    suffix = System.unique_integer([:positive])
    today = Firmowid.LocalDate.today()
    recent = today |> Date.shift(month: -1) |> Date.to_iso8601()
    old = today |> Date.shift(month: -2) |> Date.add(-1) |> Date.to_iso8601()
    {old_number, recent_number} = {"OLD/#{suffix}", "RECENT/#{suffix}"}

    assert :ok =
             import_sales_package!(
               for {number, issue_date} <- [{old_number, old}, {recent_number, recent}] do
                 %{
                   ksef_number: "KSEF-#{number}",
                   xml: sales_invoice_xml(number, issue_date: issue_date),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               end,
               organization_id
             )

    assert %{^old_number => true, ^recent_number => false} =
             %{documents: true}
             |> SalesInvoice.list!(scope: sales_invoice_scope(organization_id))
             |> Map.new(&{&1.invoice_number, &1.skip_invoicing})

    encryption_data = Encryption.generate_encryption_data()

    for_result =
      for {identifier, issue_date} <- [{"OLD", old}, {"RECENT", recent}] do
        %{
          ksef_number: "KSEF-COST-#{identifier}-#{suffix}",
          xml:
            invoice_xml(
              invoice_identifier: identifier,
              total_amount: "10.00",
              issue_date: issue_date
            ),
          permanent_storage_date: "2026-03-08T09:00:00Z"
        }
      end

    {zip_binary, encrypted_package} = build_encrypted_package(for_result, encryption_data)

    part = package_part(zip_binary, encrypted_package, "https://ksef.example/downloads/package-1")

    Req.Test.stub(:ksef_api, fn conn ->
      case conn.request_path do
        "/invoices/exports/export-ref-1" ->
          Req.Test.json(conn, %{
            "status" => %{"code" => 200},
            "package" => %{"parts" => [part], "isTruncated" => false}
          })

        "/downloads/package-1" ->
          Plug.Conn.send_resp(conn, 200, encrypted_package)
      end
    end)

    assert :ok =
             perform_job(
               FetchWorker,
               poll_export_args(organization_id, encryption_data, "export-ref-1")
             )

    assert %{"OLD" => true, "RECENT" => false} =
             ["KSEF-COST-OLD-#{suffix}", "KSEF-COST-RECENT-#{suffix}"]
             |> cost_invoices_by_ksef_number(scope)
             |> Map.new(&{&1.invoice_identifier, &1.skip_invoicing})
  end

  test "recognizes its own invoice awaiting KSeF's confirmation when it cannot import that kind",
       %{
         organization_id: organization_id
       } do
    suffix = System.unique_integer([:positive])

    pending =
      seed_sales_invoice!(organization_id, "FZ/PENDING/#{suffix}",
        ksef_invoice_kind: :advance,
        locked_at: DateTime.utc_now()
      )

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: "KSEF-PENDING-#{suffix}",
                   xml: sales_invoice_xml(pending.invoice_number, kind: "UPR"),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    assert [] =
             Invoicing.list_skipped_ksef_sales_invoices!(scope: sales_invoice_scope(organization_id))
  end

  test "imports corrections into the chain of the VAT invoice they correct", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    original = "KSEF-VAT-#{suffix}"
    correction = "KSEF-KOR1-#{suffix}"
    both_lines = [{"A", "100.00", false}, {"B", "100.00", false}]

    [
      {original, sales_invoice_xml("FV/#{suffix}", lines: both_lines)},
      # A discount (P_10) leaves the unit price (P_9A) above the line's net value (P_11).
      {"KSEF-DISCOUNT-#{suffix}", sales_invoice_xml("RAB/#{suffix}", lines: [{"A", "100.00", "90.00", "10.00", false}])},
      {"KSEF-SUBGROSZ-#{suffix}", sales_invoice_xml("SUB/#{suffix}", lines: [{"A", "0.3333", "0.33", false}])},
      {correction,
       sales_invoice_xml("KOR1/#{suffix}",
         kind: "KOR",
         corrects: original,
         correction_effect_xml: "<TypKorekty>1</TypKorekty>",
         lines: [
           {"A", "100.00", true},
           {"B", "100.00", true},
           {"A", "50.00", false},
           {"B", "100.00", false}
         ]
       )},
      {"KSEF-KOR2-#{suffix}",
       sales_invoice_xml("KOR2/#{suffix}",
         kind: "KOR",
         corrects: correction,
         lines: [
           {"A", "50.00", true},
           {"B", "100.00", true},
           {"A", "40.00", false},
           {"B", "100.00", false}
         ]
       )},
      # Rounding VAT per line (0.01 each) gives 0.08, while Firmowid's unrounded VAT gives 0.07.
      {"KSEF-ROUNDING-#{suffix}",
       sales_invoice_xml("ROUND/#{suffix}",
         lines: [{"A", "0.03", false}, {"B", "0.03", false}],
         gross_total: "0.08"
       )},
      # Rounding the net of each gross-priced line splits the same gross into a group's net and
      # VAT a grosz apart from Firmowid's: 0.06 and 0.02 here, 0.07 and 0.01 in Firmowid.
      {"KSEF-SPLIT-#{suffix}",
       sales_invoice_xml("SPLIT/#{suffix}",
         rows:
           "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>A</P_7><P_8A>szt.</P_8A><P_8B>1</P_8B>" <>
             "<P_9B>0.04</P_9B><P_11A>0.04</P_11A><P_12>23</P_12></FaWiersz>" <>
             "<FaWiersz><NrWierszaFa>2</NrWierszaFa><P_7>B</P_7><P_8A>szt.</P_8A><P_8B>1</P_8B>" <>
             "<P_9B>0.04</P_9B><P_11A>0.04</P_11A><P_12>23</P_12></FaWiersz>",
         totals: {"0.06", "0.02"},
         gross_total: "0.08"
       )},
      # A correction of an invoice issued outside KSeF has no invoice in Firmowid to point at, so
      # it is imported on its own with the differences its document states per rate group.
      {"KSEF-NOKSEF-#{suffix}",
       sales_invoice_xml("NOKSEF/#{suffix}",
         kind: "KOR",
         lines: [{"A", "100.00", true}, {"A", "10.00", false}]
       )},
      # A charge (Rozliczenie) makes the amount due differ from P_15; it must add up to DoZaplaty.
      {"KSEF-SETTLEMENT-#{suffix}", sales_invoice_xml("ROZL/#{suffix}", settlement: "143.00")},
      {"KSEF-SETTLEMENT-OFF-#{suffix}", sales_invoice_xml("ROZLOFF/#{suffix}", settlement: "150.00")},
      # A correction carries no charges: the buyer still pays the original's charge on top.
      {"KSEF-ROZLKOR-#{suffix}",
       sales_invoice_xml("ROZLKOR/#{suffix}",
         kind: "KOR",
         corrects: "KSEF-SETTLEMENT-#{suffix}",
         lines: [{"Usługa", "100.00", true}, {"Usługa", "50.00", false}]
       )},
      # A correction's Rozliczenie may only state the amount to refund, which adds nothing; a
      # charge on a correction still leaves unclear what it applies to.
      {"KSEF-REFUNDED-#{suffix}", sales_invoice_xml("ZWROT/#{suffix}", [])},
      {"KSEF-ROZLKORDUE-#{suffix}",
       sales_invoice_xml("ROZLKORDUE/#{suffix}",
         kind: "KOR",
         corrects: "KSEF-REFUNDED-#{suffix}",
         lines: [{"Usługa", "100.00", true}, {"Usługa", "50.00", false}],
         settlement_xml: "<Rozliczenie><DoRozliczenia>61.50</DoRozliczenia></Rozliczenie>"
       )},
      {"KSEF-ROZLKORFEE-#{suffix}",
       sales_invoice_xml("ROZLKORFEE/#{suffix}",
         kind: "KOR",
         corrects: "KSEF-SETTLEMENT-#{suffix}",
         lines: [{"Usługa", "100.00", true}, {"Usługa", "50.00", false}],
         settlement: "-41.50"
       )},
      {"KSEF-PARTPAID-#{suffix}", sales_invoice_xml("PAID/#{suffix}", partially_paid: true)},
      # Priced in gross (P_9B, P_11A without net amounts), with the VAT taken out of the gross
      # total, and a payment term of 14 days described instead of dated.
      # Working days cannot be counted without a calendar, so such a term stays unsupported.
      {"KSEF-WORKDAYS-#{suffix}",
       sales_invoice_xml("ROBOCZE/#{suffix}",
         term: "<TerminOpis><Ilosc>14</Ilosc><Jednostka>dni roboczych</Jednostka></TerminOpis>"
       )},
      {"KSEF-GROSS-#{suffix}",
       sales_invoice_xml("BRUTTO/#{suffix}",
         rows:
           "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>Usługa</P_7><P_8A>szt.</P_8A><P_8B>2</P_8B>" <>
             "<P_9B>100.00</P_9B><P_11A>200.00</P_11A><P_12>23</P_12></FaWiersz>",
         totals: {"162.60", "37.40"},
         gross_total: "200.00",
         term:
           "<TerminOpis><Ilosc>14</Ilosc><Jednostka>dni</Jednostka>" <>
             "<ZdarzeniePoczatkowe>wystawienie faktury</ZdarzeniePoczatkowe></TerminOpis>"
       )},
      {"KSEF-TIE-#{suffix}",
       sales_invoice_xml("TIE/#{suffix}",
         kind: "KOR",
         corrects: original,
         lines: [
           {"A", "40.00", true},
           {"B", "100.00", true},
           {"A", "30.00", false},
           {"B", "100.00", false}
         ]
       )},
      # A correction of the buyer's name changes no line, so it lists none, as Firmowid's own.
      {"KSEF-KOR3-#{suffix}",
       sales_invoice_xml("KOR3/#{suffix}",
         kind: "KOR",
         corrects: "KSEF-KOR2-#{suffix}",
         lines: [],
         buyer:
           "<DaneIdentyfikacyjne><NIP>5260250274</NIP><Nazwa>Kupiec Nowy Sp. z o.o.</Nazwa></DaneIdentyfikacyjne>" <>
             "<Adres><KodKraju>PL</KodKraju><AdresL1>ul. Kupiecka 2, 00-002 Kraków</AdresL1></Adres>"
       )},
      # Another software lists only the line it changes, here A as KOR2 left it.
      {"KSEF-PARTIAL-#{suffix}",
       sales_invoice_xml("PART/#{suffix}",
         kind: "KOR",
         corrects: original,
         lines: [{"A", "40.00", true}, {"A", "10.00", false}]
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, index} ->
      # KSEF-TIE is stored in the same second as KOR2, so their order is undetermined.
      second = if ksef_number == "KSEF-TIE-#{suffix}", do: 3, else: index

      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:#{String.pad_leading("#{second}", 2, "0")}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> skipped_ksef_numbers()
    |> then(
      &assert &1 ==
                Enum.sort([
                  "KSEF-PARTPAID-#{suffix}",
                  "KSEF-SETTLEMENT-OFF-#{suffix}",
                  "KSEF-WORKDAYS-#{suffix}",
                  "KSEF-TIE-#{suffix}",
                  "KSEF-ROUNDING-#{suffix}",
                  "KSEF-ROZLKORFEE-#{suffix}"
                ])
    )

    scope = sales_invoice_scope(organization_id)

    invoices =
      SalesInvoice
      |> Ash.Query.load([
        :gross_value,
        :due_date,
        :issue_date,
        :amount_due,
        :effective_amount_due,
        :corrected_invoice_id,
        :settlement_entries,
        latest_correction: :invoice_number,
        sales_invoice_items: [:net_value, :gross_value]
      ])
      |> then(&SalesInvoice.list!(%{documents: true}, scope: scope, query: &1))
      |> Map.new(&{&1.invoice_number, &1})

    assert invoices |> Map.keys() |> Enum.sort() ==
             Enum.sort([
               "FV/#{suffix}",
               "RAB/#{suffix}",
               "SUB/#{suffix}",
               "KOR1/#{suffix}",
               "KOR2/#{suffix}",
               "KOR3/#{suffix}",
               "PART/#{suffix}",
               "SPLIT/#{suffix}",
               "ROZL/#{suffix}",
               "BRUTTO/#{suffix}",
               "ROZLKOR/#{suffix}",
               "ZWROT/#{suffix}",
               "ROZLKORDUE/#{suffix}",
               "NOKSEF/#{suffix}"
             ])

    gross_priced = invoices["BRUTTO/#{suffix}"]
    assert Decimal.equal?(Decimal.round(gross_priced.gross_value, 2), Decimal.new("200.00"))
    assert gross_priced.due_date == Date.add(gross_priced.issue_date, 14)

    settled = invoices["ROZL/#{suffix}"]
    assert Decimal.equal?(settled.gross_value, Decimal.new("123.00"))
    assert Money.equal?(settled.amount_due, Money.new(:PLN, "143.00"))
    # 61.50 after the correction, plus the original's charge of 20.00.
    assert Money.equal?(settled.effective_amount_due, Money.new(:PLN, "81.50"))
    assert [%{kind: :charge, reason: "Opłata"} = charge] = settled.settlement_entries
    assert Decimal.equal?(charge.amount, Decimal.new("20.00"))

    assert Decimal.equal?(invoices["RAB/#{suffix}"].gross_value, Decimal.new("110.70"))

    assert [%{unit_price: discount_price, discount: discount, net_value: discounted_net}] =
             invoices["RAB/#{suffix}"].sales_invoice_items

    assert Decimal.equal?(discount_price, Decimal.new("100.00"))
    assert Decimal.equal?(discount, Decimal.new("10.00"))
    assert Decimal.equal?(discounted_net, Decimal.new("90.00"))

    assert [%{unit_price: subgrosz_price, discount: subgrosz_discount, net_value: subgrosz_net}] =
             invoices["SUB/#{suffix}"].sales_invoice_items

    assert Decimal.equal?(subgrosz_price, Decimal.new("0.3333"))
    assert is_nil(subgrosz_discount)
    # The document states the net its issuer rounded to the grosz, and the VAT and gross of the
    # invoice are the ones of that net, not of the price: 0.33 and its VAT of 0.0759 in grosz.
    assert Decimal.equal?(subgrosz_net, Decimal.new("0.33"))
    assert Decimal.equal?(invoices["SUB/#{suffix}"].gross_value, Decimal.new("0.41"))

    refund = invoices["ROZLKORDUE/#{suffix}"]
    assert refund.corrected_invoice_id == invoices["ZWROT/#{suffix}"].id
    assert refund.settlement_entries == []

    vat = invoices["FV/#{suffix}"]
    assert invoices["KOR1/#{suffix}"].corrected_invoice_id == vat.id
    assert invoices["KOR2/#{suffix}"].corrected_invoice_id == vat.id
    # TypKorekty 1 is kept for the tax forecast; a correction without it states nothing.
    assert invoices["KOR1/#{suffix}"].correction_effect == :original_date
    assert is_nil(invoices["KOR2/#{suffix}"].correction_effect)
    assert vat.latest_correction.invoice_number == "PART/#{suffix}"

    buyer_correction = invoices["KOR3/#{suffix}"]
    assert buyer_correction.corrected_invoice_id == vat.id
    assert buyer_correction.buyer_full_name == "Kupiec Nowy Sp. z o.o."
    assert lines(buyer_correction) == lines(invoices["KOR2/#{suffix}"])
    assert buyer_correction.item_names == "A B"

    # The document lists only the line it changes; the correction keeps the other one as it was.
    partial = invoices["PART/#{suffix}"]
    assert partial.corrected_invoice_id == vat.id
    assert lines(partial) == [{"A", "10.00"}, {"B", "100.00"}]
    assert Decimal.equal?(partial.gross_value, Decimal.new("135.30"))

    # None of the invoices it corrects can be in KSeF, so it stays unlinked and keeps the
    # differences its document states: 10.00 less net, 2.30 less VAT and 12.30 less gross.
    outside = invoices["NOKSEF/#{suffix}"]
    assert is_nil(outside.corrected_invoice_id)

    assert [%{name: "Korekta (stawka 23)", net_value: net, gross_value: gross}] =
             outside.sales_invoice_items

    assert Decimal.equal?(net, Decimal.new("-90.00"))
    assert Decimal.equal?(gross, Decimal.new("-110.70"))
  end

  test "imports a line at the amounts its document states, which Firmowid would compute otherwise",
       %{organization_id: organization_id} do
    suffix = System.unique_integer([:positive])
    ksef_number = "KSEF-STATED-#{suffix}"

    # 1.5 × 1.23 is 1.845, so Firmowid computes a VAT of 0.42435 and a gross of 2.27, while the
    # document states the net rounded to the grosz and their VAT and gross: 0.43 and 2.28.
    xml =
      sales_invoice_xml("STATED/#{suffix}",
        rows:
          "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>Usługa</P_7><P_8A>szt.</P_8A><P_8B>1.5</P_8B>" <>
            "<P_9A>1.23</P_9A><P_11>1.85</P_11><P_11A>2.28</P_11A><P_11Vat>0.43</P_11Vat>" <>
            "<P_12>23</P_12></FaWiersz>",
        totals: {"1.85", "0.43"},
        gross_total: "2.28"
      )

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: ksef_number,
                   xml: xml,
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    [invoice] =
      SalesInvoice
      |> Ash.Query.filter(ksef_number == ^ksef_number)
      |> Ash.Query.load([
        :gross_value,
        sales_invoice_items: [:net_value, :vat_value, :gross_value]
      ])
      |> then(
        &SalesInvoice.list!(%{documents: true},
          scope: sales_invoice_scope(organization_id),
          query: &1
        )
      )

    assert Decimal.equal?(invoice.gross_value, Decimal.new("2.28"))
    assert [item] = invoice.sales_invoice_items
    assert Decimal.equal?(item.net_value, Decimal.new("1.85"))
    assert Decimal.equal?(item.vat_value, Decimal.new("0.43"))
    assert Decimal.equal?(item.gross_value, Decimal.new("2.28"))
  end

  test "imports a line that states its net and VAT without its gross", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    ksef_number = "KSEF-NET-VAT-#{suffix}"

    xml =
      sales_invoice_xml("NETVAT/#{suffix}",
        rows:
          "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>Usługa</P_7><P_8A>szt.</P_8A><P_8B>1</P_8B>" <>
            "<P_9A>0.50</P_9A><P_11>0.50</P_11><P_11Vat>0.12</P_11Vat><P_12>23</P_12></FaWiersz>",
        totals: {"0.50", "0.12"},
        gross_total: "0.62"
      )

    assert :ok =
             import_sales_package!(
               [
                 %{
                   ksef_number: ksef_number,
                   xml: xml,
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    [invoice] =
      SalesInvoice
      |> Ash.Query.filter(ksef_number == ^ksef_number)
      |> Ash.Query.load(sales_invoice_items: [:stated_net_value, :stated_vat_value, :stated_gross_value])
      |> then(
        &SalesInvoice.list!(%{documents: true},
          scope: sales_invoice_scope(organization_id),
          query: &1
        )
      )

    assert [item] = invoice.sales_invoice_items
    assert Decimal.equal?(item.stated_net_value, Decimal.new("0.50"))
    assert Decimal.equal?(item.stated_vat_value, Decimal.new("0.12"))
    assert is_nil(item.stated_gross_value)
  end

  test "imports a correction that rounds each state's gross before comparing it", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    original = "KSEF-NET-#{suffix}"

    # The invoice states only its net, 0.50, whose VAT of 0.115 rounds to the 0.12 of P_14_1 and
    # whose gross of 0.615 rounds to the 0.62 of P_15. The correction repeats the line with the
    # amounts of that net rounded, so the change it makes is no grosz at all.
    [
      {original, sales_invoice_xml("FV-NET/#{suffix}", lines: [{"A", "0.50", false}])},
      {"KSEF-KOR-NET-#{suffix}",
       sales_invoice_xml("KOR-NET/#{suffix}",
         kind: "KOR",
         corrects: original,
         rows:
           "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>A</P_7><P_8A>szt.</P_8A><P_8B>1</P_8B>" <>
             "<P_9A>0.50</P_9A><P_11>0.50</P_11><P_11A>0.62</P_11A><P_11Vat>0.12</P_11Vat>" <>
             "<P_12>23</P_12></FaWiersz>",
         totals: {"0.00", "0.00"},
         gross_total: "0.00"
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, second} ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:0#{second}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    [correction] =
      SalesInvoice
      |> Ash.Query.filter(invoice_number == ^"KOR-NET/#{suffix}")
      |> Ash.Query.load([:gross_value, sales_invoice_items: [:gross_value]])
      |> then(
        &SalesInvoice.list!(%{documents: true},
          scope: sales_invoice_scope(organization_id),
          query: &1
        )
      )

    assert Decimal.equal?(correction.gross_value, Decimal.new("0.62"))
    assert [item] = correction.sales_invoice_items
    assert Decimal.equal?(item.gross_value, Decimal.new("0.62"))
  end

  test "imports a correction that lists only the line it changes", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    original = "KSEF-VAT-#{suffix}"

    [
      {original,
       sales_invoice_xml("FV/#{suffix}",
         lines: [{"A", "100.00", false}, {"B", "50.00", false}, {"C", "30.00", false}]
       )},
      # Another software lists only the second line before and after the correction it makes.
      {"KSEF-KOR-#{suffix}",
       sales_invoice_xml("KOR/#{suffix}",
         kind: "KOR",
         corrects: original,
         lines: [{"B", "50.00", true}, {"B", "60.00", false}]
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, second} ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:0#{second}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    scope = sales_invoice_scope(organization_id)

    invoices =
      SalesInvoice
      |> Ash.Query.load([:gross_value, :corrected_invoice_id, sales_invoice_items: [:net_value]])
      |> then(&SalesInvoice.list!(%{documents: true}, scope: scope, query: &1))
      |> Map.new(&{&1.invoice_number, &1})

    correction = invoices["KOR/#{suffix}"]
    assert correction.corrected_invoice_id == invoices["FV/#{suffix}"].id

    # The line the document changes keeps its place, and the two it leaves alone stay as they were.
    assert lines(correction) == [{"A", "100.00"}, {"B", "60.00"}, {"C", "30.00"}]
    assert Decimal.equal?(correction.gross_value, Decimal.new("233.70"))
  end

  test "imports a correction that rounds the VAT of only the line it removes", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    original = "KSEF-VAT-#{suffix}"

    # The invoice's 23% group of 30.06 has VAT of 6.91 and a gross of 36.97. Removing its line of
    # 10.03 leaves 20.03, VAT of 4.61 and a gross of 24.64, a change of -12.33, while the issuer
    # states the VAT of the removed line alone, -2.31, and a gross change of -12.34.
    [
      {original, sales_invoice_xml("FV/#{suffix}", lines: [{"A", "10.03", false}, {"B", "20.03", false}])},
      {"KSEF-KOR-#{suffix}",
       sales_invoice_xml("KOR/#{suffix}",
         kind: "KOR",
         corrects: original,
         rows:
           "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>A</P_7><P_8A>szt.</P_8A><P_8B>1.00</P_8B>" <>
             "<P_9A>10.03</P_9A><P_11>10.03</P_11><P_12>23</P_12><StanPrzed>1</StanPrzed></FaWiersz>" <>
             "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>A</P_7><P_8A>szt.</P_8A><P_8B>0.00</P_8B>" <>
             "<P_9A>10.03</P_9A><P_11>0.00</P_11><P_12>23</P_12></FaWiersz>",
         totals: {"-10.03", "-2.31"},
         gross_total: "-12.34"
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, second} ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:0#{second}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    [correction] =
      SalesInvoice
      |> Ash.Query.filter(invoice_number == ^"KOR/#{suffix}")
      |> Ash.Query.load([:gross_value, sales_invoice_items: [:net_value]])
      |> then(
        &SalesInvoice.list!(%{documents: true},
          scope: sales_invoice_scope(organization_id),
          query: &1
        )
      )

    assert lines(correction) == [{"A", "0.00"}, {"B", "20.03"}]
    assert Decimal.equal?(Decimal.round(correction.gross_value, 2), Decimal.new("24.64"))
  end

  test "imports a correction that lists only its differences, and one that restates its lines", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    reduced = "KSEF-VAT-REDUCED-#{suffix}"
    net_reduced = "KSEF-VAT-NET-#{suffix}"
    stated = "KSEF-VAT-STATED-#{suffix}"
    cancelled = "KSEF-VAT-CANCELLED-#{suffix}"
    restated = "KSEF-VAT-RESTATED-#{suffix}"
    cancelled_only = "KSEF-VAT-ONE-#{suffix}"

    # A difference states how much a line changes: its quantity (P_8B) and its net value (P_11).
    row = fn index, name, quantity, net ->
      "<FaWiersz><NrWierszaFa>#{index}</NrWierszaFa><P_7>#{name}</P_7><P_8A>szt.</P_8A>" <>
        "<P_8B>#{quantity}</P_8B><P_9A>#{net}</P_9A><P_11>#{net}</P_11><P_12>23</P_12></FaWiersz>"
    end

    # A's document states a VAT and a gross a grosz below the ones of its own net at 23%.
    reduced_rows =
      "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>A</P_7><P_8A>szt.</P_8A><P_8B>1</P_8B>" <>
        "<P_9A>100.00</P_9A><P_11>100.00</P_11><P_11A>122.99</P_11A><P_11Vat>22.99</P_11Vat>" <>
        "<P_12>23</P_12></FaWiersz>" <>
        "<FaWiersz><NrWierszaFa>2</NrWierszaFa><P_7>B</P_7><P_8A>szt.</P_8A><P_8B>1</P_8B>" <>
        "<P_9A>100.00</P_9A><P_11>100.00</P_11><P_12>23</P_12></FaWiersz>"

    [
      {reduced,
       sales_invoice_xml("FV-RED/#{suffix}",
         rows: reduced_rows,
         totals: {"200.00", "45.99"},
         gross_total: "245.99"
       )},
      {net_reduced,
       sales_invoice_xml("FV-NET/#{suffix}",
         rows: reduced_rows,
         totals: {"200.00", "45.99"},
         gross_total: "245.99"
       )},
      {stated,
       sales_invoice_xml("FV-STATED/#{suffix}",
         rows:
           "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>A</P_7><P_8A>szt.</P_8A><P_8B>1</P_8B>" <>
             "<P_9A>100.00</P_9A><P_11>100.00</P_11><P_11A>123.00</P_11A><P_11Vat>23.00</P_11Vat>" <>
             "<P_12>23</P_12></FaWiersz>",
         totals: {"100.00", "23.00"},
         gross_total: "123.00"
       )},
      {cancelled,
       sales_invoice_xml("FV-CAN/#{suffix}",
         lines: [{"A", "100.00", false}, {"B", "50.00", false}]
       )},
      {restated,
       sales_invoice_xml("FV-RES/#{suffix}",
         lines: [{"A", "100.00", false}, {"B", "100.00", false}]
       )},
      {cancelled_only, sales_invoice_xml("FV-ONE/#{suffix}", lines: [{"C", "100.00", false}])},
      # A's price falls by 20.00, and B's line goes away with its whole quantity and value.
      {"KSEF-KOR-RED-#{suffix}",
       sales_invoice_xml("KOR-RED/#{suffix}",
         kind: "KOR",
         corrects: reduced,
         rows:
           "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>A</P_7><P_8A>szt.</P_8A><P_8B>0</P_8B>" <>
             "<P_9A>20.00</P_9A><P_11>-20.00</P_11><P_11A>-24.60</P_11A><P_11Vat>-4.60</P_11Vat>" <>
             "<P_12>23</P_12></FaWiersz>",
         totals: {"-20.00", "-4.60"},
         gross_total: "-24.60"
       )},
      # A difference that states only its net value, its P_14_1 and P_15 stating the VAT and gross
      # it changes the line by.
      {"KSEF-KOR-NET-#{suffix}",
       sales_invoice_xml("KOR-NET/#{suffix}",
         kind: "KOR",
         corrects: net_reduced,
         rows:
           "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>A</P_7><P_8A>szt.</P_8A><P_8B>0</P_8B>" <>
             "<P_9A>20.00</P_9A><P_11>-20.00</P_11><P_12>23</P_12></FaWiersz>",
         totals: {"-20.00", "-4.60"},
         gross_total: "-24.60"
       )},
      # A difference that states its net and gross without a VAT changes the line by the
      # difference between them.
      {"KSEF-KOR-PLUS-#{suffix}",
       sales_invoice_xml("KOR-PLUS/#{suffix}",
         kind: "KOR",
         corrects: stated,
         rows:
           "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>A</P_7><P_8A>szt.</P_8A><P_8B>0</P_8B>" <>
             "<P_9A>0.85</P_9A><P_11>0.85</P_11><P_11A>1.04</P_11A><P_12>23</P_12></FaWiersz>",
         totals: {"0.85", "0.19"},
         gross_total: "1.04"
       )},
      {"KSEF-KOR-CAN-#{suffix}",
       sales_invoice_xml("KOR-CAN/#{suffix}",
         kind: "KOR",
         corrects: cancelled,
         rows: row.(1, "B", "-1", "-50.00"),
         totals: {"-50.00", "-11.50"},
         gross_total: "-61.50"
       )},
      # Every line of the state after it, while P_13_1 and P_15 state the change it makes.
      {"KSEF-KOR-RES-#{suffix}",
       sales_invoice_xml("KOR-RES/#{suffix}",
         kind: "KOR",
         corrects: restated,
         rows: row.(1, "A", "1", "100.00") <> row.(2, "B", "1", "60.00"),
         totals: {"-40.00", "-9.20"},
         gross_total: "-49.20"
       )},
      {"KSEF-KOR-ONE-#{suffix}",
       sales_invoice_xml("KOR-ONE/#{suffix}",
         kind: "KOR",
         corrects: cancelled_only,
         rows: row.(1, "C", "-1", "-100.00"),
         totals: {"-100.00", "-23.00"},
         gross_total: "-123.00"
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, index} ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:#{String.pad_leading(Integer.to_string(index), 2, "0")}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    invoices =
      SalesInvoice
      |> Ash.Query.load([
        :gross_value,
        :corrected_invoice_id,
        sales_invoice_items: [:net_value, :vat_value, :gross_value]
      ])
      |> then(
        &SalesInvoice.list!(%{documents: true},
          scope: sales_invoice_scope(organization_id),
          query: &1
        )
      )
      |> Map.new(&{&1.invoice_number, &1})

    reduced_correction = invoices["KOR-RED/#{suffix}"]
    assert reduced_correction.corrected_invoice_id == invoices["FV-RED/#{suffix}"].id
    assert lines(reduced_correction) == [{"A", "80.00"}, {"B", "100.00"}]

    # The difference adds its stated amounts to the ones the line showed, so the correction keeps
    # the exact amounts of both documents instead of computing its own.
    [reduced_a, _b] = Enum.sort_by(reduced_correction.sales_invoice_items, & &1.index)
    assert Decimal.equal?(reduced_a.vat_value, Decimal.new("18.39"))
    assert Decimal.equal?(reduced_a.gross_value, Decimal.new("98.39"))
    assert Decimal.equal?(reduced_correction.gross_value, Decimal.new("221.39"))

    # A difference that states only its net value takes the VAT of that net, so the line keeps the
    # exact amounts of both documents too.
    net_correction = invoices["KOR-NET/#{suffix}"]
    [net_a, _b] = Enum.sort_by(net_correction.sales_invoice_items, & &1.index)
    assert Decimal.equal?(net_a.vat_value, Decimal.new("18.39"))
    assert Decimal.equal?(net_a.gross_value, Decimal.new("98.39"))

    # A difference that states only its net and gross changes the line by their difference.
    plus_correction = invoices["KOR-PLUS/#{suffix}"]
    [plus_a] = plus_correction.sales_invoice_items
    assert Decimal.equal?(plus_a.vat_value, Decimal.new("23.19"))
    assert Decimal.equal?(plus_a.gross_value, Decimal.add(plus_a.net_value, plus_a.vat_value))

    # A line the differences cancel keeps its place as a zero line, as Firmowid records one.
    cancelled_correction = invoices["KOR-CAN/#{suffix}"]
    assert lines(cancelled_correction) == [{"A", "100.00"}, {"B", "0.00"}]
    assert Decimal.equal?(cancelled_correction.gross_value, Decimal.new("123.00"))

    only_correction = invoices["KOR-ONE/#{suffix}"]
    assert lines(only_correction) == [{"C", "0.00"}]
    assert Decimal.equal?(only_correction.gross_value, Decimal.new("0.00"))

    restated_correction = invoices["KOR-RES/#{suffix}"]
    assert lines(restated_correction) == [{"A", "100.00"}, {"B", "60.00"}]
    assert Decimal.equal?(restated_correction.gross_value, Decimal.new("196.80"))
  end

  test "drops a line a correction lists before it but not after it", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    original = "KSEF-VAT-#{suffix}"

    [
      {original, sales_invoice_xml("FV/#{suffix}", lines: [{"A", "100.00", false}, {"B", "50.00", false}])},
      # A line listed before the correction without one after it no longer belongs to the invoice.
      {"KSEF-KOR-#{suffix}",
       sales_invoice_xml("KOR/#{suffix}",
         kind: "KOR",
         corrects: original,
         lines: [{"A", "100.00", true}, {"B", "50.00", true}, {"A", "100.00", false}]
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, second} ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:0#{second}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    [correction] =
      SalesInvoice
      |> Ash.Query.filter(invoice_number == ^"KOR/#{suffix}")
      |> Ash.Query.load([:gross_value, sales_invoice_items: [:net_value]])
      |> then(
        &SalesInvoice.list!(%{documents: true},
          scope: sales_invoice_scope(organization_id),
          query: &1
        )
      )

    assert lines(correction) == [{"A", "100.00"}]
    assert Decimal.equal?(correction.gross_value, Decimal.new("123.00"))
  end

  test "skips a correction listing a line the invoice being corrected does not have", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    original = "KSEF-VAT-#{suffix}"
    correction = "KSEF-KOR-#{suffix}"

    [
      {original, sales_invoice_xml("FV/#{suffix}", lines: [{"A", "100.00", false}])},
      # Not a grosz of the invoice's line, so the document corrects another state than Firmowid's.
      {correction,
       sales_invoice_xml("KOR/#{suffix}",
         kind: "KOR",
         corrects: original,
         lines: [{"A", "100.01", true}, {"A", "10.00", false}]
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, second} ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:0#{second}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> skipped_ksef_numbers()
    |> then(&assert &1 == [correction])

    assert [%{ksef_number: ^correction, reason: reason}] =
             Invoicing.list_skipped_ksef_sales_invoices!(scope: sales_invoice_scope(organization_id))

    assert reason =~ "corrected_lines"
  end

  test "imports a collective correction as one KOR split across the invoices it corrects", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    first = "KSEF-VAT1-#{suffix}"
    second = "KSEF-VAT2-#{suffix}"
    third = "KSEF-VAT3-#{suffix}"

    [
      {first, sales_invoice_xml("FV1/#{suffix}", lines: [{"A", "100.00", false}])},
      {second, sales_invoice_xml("FV2/#{suffix}", lines: [{"A", "200.00", false}])},
      {third, sales_invoice_xml("FV3/#{suffix}", lines: [{"A", "300.00", false}])},
      # A collective correction names its invoices but states only the differences per rate group.
      {"KSEF-COLLECTIVE-#{suffix}",
       sales_invoice_xml("KOR-COL/#{suffix}",
         kind: "KOR",
         corrects: [first, second, third],
         rows: "",
         totals: {"-60.00", "-13.80"},
         gross_total: "-73.80"
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, index} ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:0#{index}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    scope = sales_invoice_scope(organization_id)

    invoices =
      SalesInvoice
      |> Ash.Query.load([
        :effective_amount,
        :gross_value,
        collective_correction_shares: [:net, :vat, :gross],
        given_correction_shares: [:net, :vat, :gross, :sales_invoice_id]
      ])
      |> then(&SalesInvoice.list!(%{documents: true}, scope: scope, query: &1))
      |> Map.new(&{&1.invoice_number, &1})

    correction = invoices["KOR-COL/#{suffix}"]
    assert is_nil(correction.corrected_invoice_id)
    assert length(correction.given_correction_shares) == 3

    shares = Map.new(correction.given_correction_shares, &{&1.sales_invoice_id, &1})

    assert correction.given_correction_shares
           |> Enum.map(& &1.gross)
           |> Enum.reduce(&Decimal.add/2)
           |> Decimal.equal?(Decimal.new("-73.80"))

    for {number, share_gross} <- [
          {"FV1/#{suffix}", "-12.30"},
          {"FV2/#{suffix}", "-24.60"},
          {"FV3/#{suffix}", "-36.90"}
        ] do
      invoice = invoices[number]
      assert Decimal.equal?(shares[invoice.id].gross, Decimal.new(share_gross))
      assert invoice.collective_correction_shares == [shares[invoice.id]]
      # The share is the difference, so a reduction of the invoice is a negative share.
      assert Decimal.equal?(
               invoice.effective_amount.amount,
               Decimal.add(invoice.gross_value, Decimal.new(share_gross))
             )
    end

    # The correction is the invoices' state, so the default chain listing hides it; documents show it.
    numbers = %{} |> SalesInvoice.list!(scope: scope) |> Enum.map(& &1.invoice_number)
    refute "KOR-COL/#{suffix}" in numbers
    assert "FV1/#{suffix}" in numbers

    documents =
      %{documents: true} |> SalesInvoice.list!(scope: scope) |> Enum.map(& &1.invoice_number)

    assert "KOR-COL/#{suffix}" in documents
  end

  test "imports a collective correction that changes only the VAT", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    numbers = ["KSEF-VAT-ONLY-1-#{suffix}", "KSEF-VAT-ONLY-2-#{suffix}"]
    correction_ksef_number = "KSEF-COLLECTIVE-VAT-#{suffix}"

    invoices =
      for {ksef_number, index} <- Enum.with_index(numbers, 1) do
        %{
          ksef_number: ksef_number,
          xml:
            sales_invoice_xml("FV-VAT-ONLY-#{index}/#{suffix}",
              lines: [{"A", "#{index}00.00", false}]
            ),
          permanent_storage_date: "2026-03-07T09:00:0#{index}Z"
        }
      end

    correction = %{
      ksef_number: correction_ksef_number,
      xml:
        sales_invoice_xml("KOR-COL-VAT/#{suffix}",
          kind: "KOR",
          corrects: numbers,
          rows: "",
          groups_xml: "<P_13_1>0.00</P_13_1><P_14_1>-0.90</P_14_1>",
          gross_total: "-0.90"
        ),
      permanent_storage_date: "2026-03-08T09:00:00Z"
    }

    assert :ok = import_sales_package!(invoices ++ [correction], organization_id)

    correction =
      correction_ksef_number
      |> imported_invoice(organization_id)
      |> Ash.load!([:net_value, :vat_value, :gross_value, :given_correction_shares],
        scope: sales_invoice_scope(organization_id)
      )

    assert line_amounts(correction, organization_id) ==
             [{"Korekta (stawka 23)", "1", "0.00", "0.00", "-0.90", "-0.90"}]

    assert Decimal.equal?(correction.net_value, "0")
    assert Decimal.equal?(correction.vat_value, "-0.90")
    assert Decimal.equal?(correction.gross_value, "-0.90")

    # In proportion to the invoices' net of 100.00 and 200.00.
    assert correction.given_correction_shares
           |> Enum.map(&Decimal.to_string(&1.gross, :normal))
           |> Enum.sort() == ["-0.30", "-0.60"]
  end

  # A collective correction has no one invoice to take lines or exchange rates from, so its amounts
  # and its rate are the document's. NBP's rate is the test stub's 4.00.
  test "imports a collective correction that lists lines or is in a foreign currency as it states",
       %{
         organization_id: organization_id
       } do
    suffix = System.unique_integer([:positive])

    lines = [
      {"A", "100.00", true},
      {"A", "90.00", false},
      {"B", "200.00", true},
      {"B", "180.00", false}
    ]

    renamed = [{"A", "100.00", true}, {"A, poprawna nazwa", "100.00", false}]
    reduced = [{"Korekta (stawka 23)", "1", "-30.00", "-30.00", "-6.90", "-36.90"}]
    unchanged = [{"Korekta (stawka 23)", "1", "0.00", "0.00", "0.00", "0.00"}]

    cases = [
      {"LINES", "PLN", [lines: lines], nil, reduced},
      {"NAMES", "PLN", [lines: renamed, groups_xml: "", gross_total: "0"], nil, unchanged},
      # 6.90 EUR of VAT stated as 29.67 PLN converts at 4.30.
      {"EUR", "EUR", [rows: "", vat_pln: "-29.67"], "4.3", reduced},
      {"EUR-RATE", "EUR", [lines: lines, currency_rates: List.duplicate("4.25", 4)], "4.25", reduced},
      # The lines of each invoice state its own rate, so 2.30 EUR at 4.25 and 4.60 EUR at 4.30.
      {"EUR-RATES", "EUR", [lines: lines, currency_rates: ["4.25", "4.25", "4.30", "4.30"], vat_pln: "-29.56"], "4.2841",
       reduced},
      # So do they when one of them is listed only before the correction, which removes it.
      {"EUR-REMOVED", "EUR",
       [
         lines: [{"A", "10.00", true}, {"B", "200.00", true}, {"B", "180.00", false}],
         currency_rates: ["4.25", "4.30", "4.30"],
         vat_pln: "-29.56"
       ], "4.2841", reduced},
      {"EUR-PARTIAL", "EUR", [lines: lines, currency_rates: ["4.25", "4.25", nil, nil]], "4.25", reduced},
      # 6.90 EUR at the 4.25 the lines state is 29.33 PLN, which divided by 6.90 gives 4.2507.
      {"EUR-AFTER", "EUR", [lines: lines, currency_rates: [nil, "4.25", nil, "4.25"], vat_pln: "-29.33"], "4.25",
       reduced},
      # The VAT of the net in PLN, 42.63, is 9.80, while 2.31 EUR at 4.25 is 9.82.
      {"EUR-NET", "EUR",
       [
         lines: [{"A", "-10.03", false}],
         currency_rates: ["4.25"],
         totals: {"-10.03", "-2.31"},
         vat_pln: "-9.80",
         gross_total: "-12.34"
       ], "4.25", [{"Korekta (stawka 23)", "1", "-10.03", "-10.03", "-2.31", "-12.34"}]},
      {"EUR-BEFORE", "EUR", [lines: renamed, groups_xml: "", gross_total: "0", currency_rates: ["4.25", nil]], "4.25",
       unchanged}
    ]

    assert :ok =
             cases
             |> Enum.flat_map(fn {name, currency, correction, _rate, _amounts} ->
               first = "KSEF-COL-#{name}-1-#{suffix}"
               second = "KSEF-COL-#{name}-2-#{suffix}"

               [
                 {first, sales_invoice_xml("FV-COL-#{name}-1/#{suffix}", currency: currency)},
                 {second,
                  sales_invoice_xml("FV-COL-#{name}-2/#{suffix}",
                    currency: currency,
                    lines: [{"B", "200.00", false}]
                  )},
                 {"KSEF-KOR-COL-#{name}-#{suffix}",
                  sales_invoice_xml(
                    "KOR-COL-#{name}/#{suffix}",
                    Keyword.merge(
                      [
                        kind: "KOR",
                        corrects: [first, second],
                        currency: currency,
                        totals: {"-30.00", "-6.90"},
                        gross_total: "-36.90"
                      ],
                      correction
                    )
                  )}
               ]
             end)
             |> Enum.with_index(10)
             |> Enum.map(fn {{ksef_number, xml}, second} ->
               %{
                 ksef_number: ksef_number,
                 xml: xml,
                 permanent_storage_date: "2026-03-08T09:00:#{second}Z"
               }
             end)
             |> import_sales_package!(organization_id)

    for {name, _currency, _correction, rate, [{_, _, _, _, _, gross}] = amounts} <- cases do
      correction =
        "KSEF-KOR-COL-#{name}-#{suffix}"
        |> imported_invoice(organization_id)
        |> Ash.load!([:gross_value, :given_correction_shares],
          scope: sales_invoice_scope(organization_id)
        )

      assert {name, line_amounts(correction, organization_id)} == {name, amounts}
      assert Decimal.equal?(correction.gross_value, gross)
      assert [%{currency_rate: currency_rate}] = correction.sales_invoice_items
      assert {name, currency_rate && Decimal.to_string(currency_rate, :normal)} == {name, rate}

      # The shares of both invoices add up to the correction.
      assert [first, second] = correction.given_correction_shares
      assert Decimal.equal?(Decimal.add(first.gross, second.gross), gross)
    end
  end

  # Such a correction usually changes no amount and lists no line.
  test "imports a correction of the invoice number or the seller's data, whose note states them",
       %{
         organization_id: organization_id
       } do
    suffix = System.unique_integer([:positive])
    scope = sales_invoice_scope(organization_id)

    number_xml = "<NrFaKorygowany>FV/2/2026</NrFaKorygowany>"

    seller_xml =
      "<Podmiot1K><PrefiksPodatnika>PL</PrefiksPodatnika>" <>
        "<DaneIdentyfikacyjne><NIP>7191575524</NIP><Nazwa>Acme Jan Kowalski</Nazwa></DaneIdentyfikacyjne>" <>
        "<Adres><KodKraju>PL</KodKraju><AdresL1>ul. Dawna 1</AdresL1><AdresL2>00-001 Warszawa</AdresL2></Adres></Podmiot1K>"

    number_note = "Korekta numeru faktury korygowanej: było X, powinno być FV/2/2026."

    seller_note =
      "Dane sprzedawcy przed korektą: Acme Jan Kowalski, NIP PL7191575524, ul. Dawna 1, 00-001 Warszawa."

    advance = [kind: "ZAL", lines: [{"Zaliczka", "100.00", false}]]

    cases = [
      {"NR", [], "KOR", number_xml, number_note},
      {"SELLER", [], "KOR", seller_xml, seller_note},
      {"ADVANCE", advance, "KOR_ZAL", number_xml <> seller_xml, number_note <> "\n" <> seller_note},
      {"NR-OUTSIDE", nil, "KOR", number_xml, number_note},
      {"SELLER-OUTSIDE", nil, "KOR", seller_xml, seller_note},
      {"ADVANCE-OUTSIDE", nil, "KOR_ZAL", number_xml <> seller_xml, number_note <> "\n" <> seller_note}
    ]

    for {name, corrected, kind, data_xml, note} <- cases do
      original_number = "KSEF-DATA-#{name}-#{suffix}"
      correction_number = "KSEF-KOR-DATA-#{name}-#{suffix}"

      original =
        if corrected do
          %{
            ksef_number: original_number,
            xml: sales_invoice_xml("FV-DATA-#{name}/#{suffix}", corrected),
            permanent_storage_date: "2026-03-07T09:00:00Z"
          }
        end

      if original, do: assert(:ok = import_sales_package!([original], organization_id))
      before = imported_invoice(original_number, organization_id)

      correction = %{
        ksef_number: correction_number,
        xml:
          sales_invoice_xml("KOR-DATA-#{name}/#{suffix}",
            kind: kind,
            corrects: original && original_number,
            corrected_data_xml: data_xml,
            groups_xml: "",
            rows: "",
            gross_total: "0"
          ),
        permanent_storage_date: "2026-03-08T09:00:00Z"
      }

      assert {name, :ok} == {name, import_sales_package!([correction], organization_id)}

      imported =
        correction_number
        |> imported_invoice(organization_id)
        |> Ash.load!([:gross_value], scope: scope)

      assert {name, imported.invoice_note} == {name, note}
      assert imported.seller_display_name == "Other Software Seller"

      if original do
        # It repeats the state it leaves unchanged, and the corrected invoice stays as it was.
        assert imported.corrected_invoice_id == before.id
        assert is_nil(imported.corrected_invoice_number)
        assert Decimal.equal?(imported.gross_value, "123.00")

        unchanged = [
          :invoice_number,
          :seller_display_name,
          :seller_address,
          :invoice_note,
          :updated_at
        ]

        assert original_number |> imported_invoice(organization_id) |> Map.take(unchanged) ==
                 Map.take(before, unchanged)
      else
        assert is_nil(imported.corrected_invoice_id)
        right_number = if data_xml =~ "NrFaKorygowany", do: "FV/2/2026", else: "X"
        assert {name, imported.corrected_invoice_number} == {name, right_number}
        assert Decimal.equal?(imported.gross_value, 0)
      end
    end

    assert Invoicing.list_skipped_ksef_sales_invoices!(scope: scope) == []
  end

  test "imports a correction of an invoice issued outside KSeF on its own", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    number = "KOR-OUTSIDE/#{suffix}"

    [
      {"KSEF-KOR-OUTSIDE-#{suffix}",
       sales_invoice_xml(number,
         kind: "KOR",
         corrects: nil,
         rows: "",
         totals: {"-60.00", "-13.80"},
         gross_total: "-73.80"
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, index} ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:0#{index}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    scope = sales_invoice_scope(organization_id)

    [correction] =
      SalesInvoice
      |> Ash.Query.filter(invoice_number == ^number)
      |> Ash.Query.load([
        :net_value,
        :vat_value,
        :gross_value,
        :corrected_invoice_number,
        :corrected_invoice_date,
        sales_invoice_items: [:net_value, :vat_value]
      ])
      |> then(&SalesInvoice.list!(%{documents: true}, scope: scope, query: &1))

    assert is_nil(correction.corrected_invoice_id)
    assert correction.ksef_invoice_kind == :kor
    # With no invoice to link it to, the correction keeps the corrected invoice's number and date.
    assert correction.corrected_invoice_number == "X"
    assert correction.corrected_invoice_date == ~D[2026-03-06]

    # The document's differences per VAT rate group are its lines, as for a collective correction.
    assert [item] = correction.sales_invoice_items
    assert item.name == "Korekta (stawka 23)"
    assert Decimal.equal?(item.net_value, Decimal.new("-60.00"))
    assert Decimal.equal?(item.vat_value, Decimal.new("-13.80"))
    assert Decimal.equal?(correction.gross_value, Decimal.new("-73.80"))

    # It has no invoice to be folded into, so it is a document of its own.
    numbers = %{} |> SalesInvoice.list!(scope: scope) |> Enum.map(& &1.invoice_number)
    assert number in numbers

    assert Invoicing.list_skipped_ksef_sales_invoices!(scope: scope) == []
  end

  test "imports a correction of an invoice issued outside KSeF that corrects no amount", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    number = "KOR-OUTSIDE-ZERO/#{suffix}"

    [
      {"KSEF-KOR-OUTSIDE-ZERO-#{suffix}",
       sales_invoice_xml(number,
         kind: "KOR",
         corrects: nil,
         rows: "",
         totals: {"0.00", "0.00"},
         gross_total: "0.00"
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, index} ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:0#{index}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    scope = sales_invoice_scope(organization_id)

    [correction] =
      SalesInvoice
      |> Ash.Query.filter(invoice_number == ^number)
      |> Ash.Query.load([
        :net_value,
        :vat_value,
        :gross_value,
        sales_invoice_items: [:net_value, :vat_value]
      ])
      |> then(&SalesInvoice.list!(%{documents: true}, scope: scope, query: &1))

    assert is_nil(correction.corrected_invoice_id)
    assert correction.ksef_invoice_kind == :kor

    # The document states no amount, so its single line states nothing in its one rate group.
    assert [item] = correction.sales_invoice_items
    assert item.name == "Korekta (stawka 23)"
    assert Decimal.equal?(item.net_value, 0)
    assert Decimal.equal?(item.vat_value, 0)
    assert Decimal.equal?(correction.gross_value, 0)
  end

  # An advance invoice is paid on issue, so a correction of one awaits no payment: its past payment
  # term does not make it overdue.
  test "does not list a correction of an advance invoice issued outside KSeF as overdue", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    number = "KOR-ZAL-OUTSIDE/#{suffix}"
    ksef_number = "KSEF-KOR-ZAL-OUTSIDE-#{suffix}"
    term = Date.utc_today() |> Date.add(-30) |> Date.to_iso8601()

    [
      %{
        ksef_number: ksef_number,
        xml:
          sales_invoice_xml(number,
            kind: "KOR_ZAL",
            corrects: nil,
            rows: "",
            totals: {"100.00", "23.00"},
            gross_total: "123.00",
            term: "<Termin>#{term}</Termin>"
          ),
        permanent_storage_date: "2026-03-08T09:00:00Z"
      }
    ]
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    scope = sales_invoice_scope(organization_id)
    correction = imported_invoice(ksef_number, organization_id)

    assert correction.ksef_invoice_kind == :kor_advance
    assert is_nil(correction.corrected_invoice_id)
    assert Date.before?(correction.due_date, Date.utc_today())

    overdue = Invoicing.list_sales_invoices!(%{overdue_on: Date.utc_today()}, scope: scope)
    refute number in Enum.map(overdue, & &1.invoice_number)
  end

  test "imports a correction of an invoice issued outside KSeF in a foreign currency", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    number = "KOR-OUTSIDE-EUR/#{suffix}"

    [
      {"KSEF-KOR-OUTSIDE-EUR-#{suffix}",
       sales_invoice_xml(number,
         kind: "KOR",
         corrects: nil,
         rows: "",
         currency: "EUR",
         totals: {"-20.00", "-4.60"},
         gross_total: "-24.60",
         # The change of -4.60 EUR at the rate of 4.30 the document states in PLN.
         vat_pln: "-19.78"
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, index} ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:0#{index}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    scope = sales_invoice_scope(organization_id)

    [correction] =
      SalesInvoice
      |> Ash.Query.filter(invoice_number == ^number)
      |> Ash.Query.load([
        :net_value,
        :vat_value,
        :gross_value,
        :stated_vat_pln,
        :currency_rate_source,
        sales_invoice_items: [:net_value, :vat_value, :currency_rate]
      ])
      |> then(&SalesInvoice.list!(%{documents: true}, scope: scope, query: &1))

    assert correction.currency == "EUR"
    assert correction.currency_rate_source == :document
    assert correction.stated_vat_pln == %{P_14_1: Decimal.new("-19.78")}

    assert [item] = correction.sales_invoice_items
    assert Decimal.equal?(item.net_value, Decimal.new("-20.00"))
    assert Decimal.equal?(item.vat_value, Decimal.new("-4.60"))
    assert Decimal.equal?(item.currency_rate, Decimal.new("4.3"))
    assert Decimal.equal?(correction.gross_value, Decimal.new("-24.60"))
  end

  test "leaves a correction of an invoice in KSeF that Firmowid does not have", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    number = "KOR-MISSING/#{suffix}"
    ksef_number = "KSEF-KOR-MISSING-#{suffix}"

    [
      {ksef_number,
       sales_invoice_xml(number,
         kind: "KOR",
         corrects: "KSEF-MISSING-#{suffix}",
         lines: [{"A", "100.00", true}, {"A", "80.00", false}]
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, index} ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:0#{index}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> skipped_ksef_numbers()
    |> then(&assert &1 == [ksef_number])

    scope = sales_invoice_scope(organization_id)

    assert [%{reason: reason}] =
             Invoicing.list_skipped_ksef_sales_invoices!(scope: scope)

    assert reason ==
             "corrected_invoice_ksef_number: " <>
               Gettext.gettext(
                 Firmowid.Gettext,
                 "the invoice being corrected is not saved in Firmowid"
               )

    assert SalesInvoice.list!(%{documents: true}, scope: scope) == []
  end

  test "leaves a collective correction of invoices Firmowid cannot point at for a later import",
       %{
         organization_id: organization_id
       } do
    suffix = System.unique_integer([:positive])
    known = "KSEF-VAT-#{suffix}"
    unknown = "KSEF-UNKNOWN-#{suffix}"

    skipped = [
      "KSEF-COLLECTIVE-#{suffix}",
      "KSEF-COLLECTIVE-#{suffix}-NO-NUMBER",
      "KSEF-COLLECTIVE-#{suffix}-TWICE"
    ]

    [
      {known, sales_invoice_xml("FV/#{suffix}", lines: [{"A", "200.00", false}])},
      # Its second invoice is in neither this package nor Firmowid.
      {"KSEF-COLLECTIVE-#{suffix}",
       sales_invoice_xml("KOR-UNKNOWN/#{suffix}",
         kind: "KOR",
         corrects: [known, unknown],
         rows: "",
         totals: {"-20.00", "-4.60"},
         gross_total: "-24.60"
       )},
      # This one names an invoice issued outside KSeF, so it has no number to link it by.
      {"KSEF-COLLECTIVE-#{suffix}-NO-NUMBER",
       sales_invoice_xml("KOR-NO-NUMBER/#{suffix}",
         kind: "KOR",
         corrects: [known, nil],
         rows: "",
         totals: {"-20.00", "-4.60"},
         gross_total: "-24.60"
       )},
      # And this one names the same invoice twice, so its differences cannot be divided.
      {"KSEF-COLLECTIVE-#{suffix}-TWICE",
       sales_invoice_xml("KOR-TWICE/#{suffix}",
         kind: "KOR",
         corrects: [known, known],
         rows: "",
         totals: {"-20.00", "-4.60"},
         gross_total: "-24.60"
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, index} ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:0#{index}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> skipped_ksef_numbers()
    |> then(&assert &1 == skipped)

    scope = sales_invoice_scope(organization_id)

    invoices =
      SalesInvoice
      |> Ash.Query.load([:amount, :effective_amount, :collective_correction_shares])
      |> then(&SalesInvoice.list!(%{documents: true}, scope: scope, query: &1))

    # No correction was recorded, so the invoice it names stays at its full amount.
    assert [invoice] = invoices
    assert invoice.invoice_number == "FV/#{suffix}"
    assert invoice.collective_correction_shares == []
    assert Decimal.equal?(invoice.effective_amount.amount, invoice.amount.amount)

    # Each one stays listed for the organization until a later import records it.
    listed =
      [scope: scope]
      |> Invoicing.list_skipped_ksef_sales_invoices!()
      |> Enum.map(& &1.ksef_number)
      |> Enum.sort()

    assert listed == skipped
  end

  test "skips a collective correction in another currency than the invoices it corrects", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    euro = "KSEF-EUR-#{suffix}"
    zloty = "KSEF-PLN-#{suffix}"
    correction = "KSEF-MIXED-KOR-#{suffix}"

    [
      {euro, sales_invoice_xml("EUR/#{suffix}", currency: "EUR", currency_rates: ["4.25"])},
      {zloty, sales_invoice_xml("PLN/#{suffix}", lines: [{"A", "200.00", false}])},
      # Its differences are in zloty, so they cannot be divided among invoices in two currencies.
      {correction,
       sales_invoice_xml("KOR-MIXED/#{suffix}",
         kind: "KOR",
         corrects: [euro, zloty],
         rows: "",
         totals: {"-30.00", "-6.90"},
         gross_total: "-36.90"
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, index} ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:0#{index}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> skipped_ksef_numbers()
    |> then(&assert &1 == [correction])

    invoices =
      SalesInvoice
      |> Ash.Query.load([:amount, :effective_amount, :collective_correction_shares])
      |> then(
        &SalesInvoice.list!(%{documents: true},
          scope: sales_invoice_scope(organization_id),
          query: &1
        )
      )

    assert length(invoices) == 2
    assert Enum.all?(invoices, &(&1.collective_correction_shares == []))

    assert Enum.all?(invoices, fn invoice ->
             Decimal.equal?(invoice.effective_amount.amount, invoice.amount.amount)
           end)
  end

  test "leaves a correction of a collective correction for a later import", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    first = "KSEF-VAT1-#{suffix}"
    second = "KSEF-VAT2-#{suffix}"
    collective = "KSEF-COLLECTIVE-#{suffix}"

    [
      {first, sales_invoice_xml("FV1/#{suffix}", lines: [{"A", "100.00", false}])},
      {second, sales_invoice_xml("FV2/#{suffix}", lines: [{"A", "200.00", false}])},
      {collective,
       sales_invoice_xml("KOR-COL/#{suffix}",
         kind: "KOR",
         corrects: [first, second],
         rows: "",
         totals: {"-30.00", "-6.90"},
         gross_total: "-36.90"
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, index} ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:0#{index}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    # A collective correction has no single original invoice, so there is nothing to link it to.
    [
      %{
        ksef_number: "KSEF-KOR-OF-COLLECTIVE-#{suffix}",
        xml:
          sales_invoice_xml("KOR-OF-COL/#{suffix}",
            kind: "KOR",
            corrects: collective,
            rows: "",
            totals: {"0.00", "0.00"},
            gross_total: "0.00"
          ),
        permanent_storage_date: "2026-03-09T09:00:00Z"
      }
    ]
    |> import_sales_package!(organization_id)
    |> skipped_ksef_numbers()
    |> then(&assert &1 == ["KSEF-KOR-OF-COLLECTIVE-#{suffix}"])

    scope = sales_invoice_scope(organization_id)

    invoices =
      SalesInvoice
      |> Ash.Query.load(given_correction_shares: [:gross])
      |> then(&SalesInvoice.list!(%{documents: true}, scope: scope, query: &1))

    assert invoices |> Enum.map(& &1.invoice_number) |> Enum.sort() ==
             Enum.sort(["FV1/#{suffix}", "FV2/#{suffix}", "KOR-COL/#{suffix}"])

    assert length(Enum.find(invoices, &(&1.invoice_number == "KOR-COL/#{suffix}")).given_correction_shares) == 2
  end

  test "gives a correction without lines imported after a later one the lines before it", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    original = "KSEF-VAT-#{suffix}"

    stored = fn {ksef_number, xml}, second ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:0#{second}Z"
      }
    end

    # The correction without lines was skipped at first, so the later one is imported before it.
    [
      stored.({original, sales_invoice_xml("FV/#{suffix}", lines: [{"A", "100.00", false}])}, 0),
      stored.(
        {"KSEF-LATER-#{suffix}",
         sales_invoice_xml("LATER/#{suffix}",
           kind: "KOR",
           corrects: original,
           lines: [{"A", "100.00", true}, {"A", "60.00", false}]
         )},
        2
      )
    ]
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    [
      stored.(
        {"KSEF-NOLINES-#{suffix}", sales_invoice_xml("NOLINES/#{suffix}", kind: "KOR", corrects: original, lines: [])},
        1
      )
    ]
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    invoices =
      SalesInvoice
      |> Ash.Query.load(sales_invoice_items: [:net_value])
      |> then(
        &SalesInvoice.list!(%{documents: true},
          scope: sales_invoice_scope(organization_id),
          query: &1
        )
      )
      |> Map.new(&{&1.invoice_number, &1})

    assert lines(invoices["NOLINES/#{suffix}"]) == [{"A", "100.00"}]
  end

  test "imports a foreign-currency invoice at the exchange rates it states, else at NBP's", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    mixed = "KSEF-MIXED-#{suffix}"
    two_lines = [{"A", "100.00", false}, {"B", "100.00", false}]
    before_correction = [{"A", "100.00", true}, {"B", "100.00", true}]
    eur = &sales_invoice_xml("#{&1}/#{suffix}", [currency: "EUR"] ++ &2)

    [
      # No rate and no VAT in PLN: NBP's (the test stub's 4.00).
      {"KSEF-NBP-#{suffix}", eur.("NBP", [])},
      # 23.00 EUR of VAT stated as 97.75 PLN converts at 4.25.
      {"KSEF-PLNVAT-#{suffix}", eur.("PLNVAT", vat_pln: "97.75")},
      # Rates on the lines and no VAT in PLN, as other software states them.
      {"KSEF-LINES-#{suffix}", eur.("LINES", currency_rates: ["4.25"])},
      {mixed, eur.("MIXED", lines: two_lines, currency_rates: ["4.25", "4.30"], vat_pln: "196.65")},
      # 23.00 EUR at the 4.25 its line states is 97.75 PLN, not 92.00.
      {"KSEF-CONFLICT-#{suffix}", eur.("CONFLICT", currency_rates: ["4.25"], vat_pln: "92.00")},
      # A correction that states no rates keeps each corrected line's rate.
      {"KSEF-KOR-#{suffix}",
       eur.("KOR",
         kind: "KOR",
         corrects: mixed,
         lines: before_correction ++ [{"A", "50.00", false}, {"B", "100.00", false}]
       )},
      # A new line has no rate the corrected invoice states.
      {"KSEF-NEWLINE-#{suffix}",
       eur.("NEWLINE",
         kind: "KOR",
         corrects: mixed,
         lines: before_correction ++ two_lines ++ [{"C", "10.00", false}]
       )},
      # A correction that lists one of its lines keeps the other at the rate of the line it copies,
      # before it here the line the correction above left.
      {"KSEF-KORPART-#{suffix}",
       eur.("KORPART",
         kind: "KOR",
         corrects: mixed,
         lines: [{"A", "50.00", true}, {"A", "20.00", false}]
       )}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{ksef_number, xml}, second} ->
      %{
        ksef_number: ksef_number,
        xml: xml,
        permanent_storage_date: "2026-03-08T09:00:0#{second}Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> skipped_ksef_numbers()
    |> then(&assert &1 == Enum.sort(["KSEF-CONFLICT-#{suffix}", "KSEF-NEWLINE-#{suffix}"]))

    invoices =
      SalesInvoice
      |> Ash.Query.load(:sales_invoice_items)
      |> then(
        &SalesInvoice.list!(%{documents: true},
          scope: sales_invoice_scope(organization_id),
          query: &1
        )
      )
      |> Map.new(&{&1.invoice_number, &1})

    rates = fn number ->
      invoice = invoices["#{number}/#{suffix}"]
      items = Enum.sort_by(invoice.sales_invoice_items, & &1.index)

      {invoice.currency_rate_source, invoice.nbp_table, Enum.map(items, &Decimal.to_string(&1.currency_rate, :normal))}
    end

    assert rates.("NBP") == {:nbp, "001/A/NBP/TEST", ["4.0"]}
    assert rates.("PLNVAT") == {:document, nil, ["4.25"]}
    assert rates.("LINES") == {:document, nil, ["4.25"]}
    assert rates.("MIXED") == {:document, nil, ["4.25", "4.30"]}
    assert rates.("KOR") == {:document, nil, ["4.25", "4.30"]}
    assert rates.("KORPART") == {:document, nil, ["4.25", "4.30"]}
  end

  # The issuer rounds each line's VAT to the grosz: 1.01 x 0.23 and 1.02 x 0.23 are 0.23 each, so
  # P_14_1 is 0.46, while their unrounded sum, 0.4669, rounds to 0.47. The group keeps the VAT the
  # document states, and its 0.46 at the 4.3128 the lines state is the 1.98 of P_14_1W.
  test "keeps the VAT an issuer rounded per line of a net-priced document", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    ksef_number = "KSEF-LINEVAT-#{suffix}"

    [
      %{
        ksef_number: ksef_number,
        xml:
          sales_invoice_xml("LINEVAT/#{suffix}",
            currency: "EUR",
            lines: [{"A", "1.01", "1.01", false}, {"B", "1.02", "1.02", false}],
            totals: {"2.03", "0.46"},
            gross_total: "2.49",
            currency_rates: ["4.3128", "4.3128"],
            vat_pln: "1.98"
          ),
        permanent_storage_date: "2026-03-08T09:00:00Z"
      }
    ]
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    invoice =
      SalesInvoice
      |> Ash.Query.load([:gross_value, sales_invoice_items: [:net_value, :vat_value]])
      |> then(
        &SalesInvoice.list!(%{documents: true},
          scope: sales_invoice_scope(organization_id),
          query: &1
        )
      )
      |> Enum.find(&(&1.ksef_number == ksef_number))

    assert lines(invoice) == [{"A", "1.01"}, {"B", "1.02"}]
    assert invoice.gross_value == Decimal.new("2.49")

    assert invoice.sales_invoice_items
           |> Enum.map(& &1.vat_value)
           |> Enum.reduce(&Decimal.add/2) == Decimal.new("0.46")

    assert CurrencyRates.vat_in_pln(invoice.sales_invoice_items) == Decimal.new("1.98")
  end

  # The same lines with P_15 stating their gross at the unrounded VAT, 2.50, take no rounded line
  # VAT: the gross would then be 2.49 and lose the P_15 the document states, so the invoice stays as
  # it was, skipped for its PLN VAT.
  test "leaves a net-priced document whose P_15 keeps the unrounded VAT alone", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    ksef_number = "KSEF-NETGROSS-#{suffix}"

    assert {:error, %SkippedInvoicesError{skipped: skipped}} =
             import_sales_package!(
               [
                 %{
                   ksef_number: ksef_number,
                   xml:
                     sales_invoice_xml("NETGROSS/#{suffix}",
                       currency: "EUR",
                       lines: [{"A", "1.01", "1.01", false}, {"B", "1.02", "1.02", false}],
                       totals: {"2.03", "0.46"},
                       gross_total: "2.50",
                       currency_rates: ["4.3128", "4.3128"],
                       vat_pln: "1.98"
                     ),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    assert [%{ksef_number: ^ksef_number, reason: "ksef_vat: " <> _}] = skipped
  end

  # A line priced in gross (art. 106e ust. 7) states a gross discount too (P_10): 2 x 123.00 - 24.60
  # is its P_11A. Firmowid keeps a net price and discount, 100.00 and 20.00, beside the stated gross.
  # The second line is discounted whole, at a price and a discount that do not divide by 1.23.
  test "imports a gross-priced line with a discount and its correction", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    original = "KSEF-GROSSDISC-#{suffix}"
    discounted = gross_row_xml("A", "2", "123.00", "24.60", "221.40")
    free = gross_row_xml("B", "3", "33.33", "99.99", "0.00")

    [
      {original,
       sales_invoice_xml("GROSSDISC/#{suffix}",
         rows: discounted <> free,
         totals: {"180.00", "41.40"},
         gross_total: "221.40"
       )},
      {"KSEF-GROSSDISCKOR-#{suffix}",
       sales_invoice_xml("GROSSDISCKOR/#{suffix}",
         kind: "KOR",
         corrects: original,
         rows:
           String.replace(discounted, "</FaWiersz>", "<StanPrzed>1</StanPrzed></FaWiersz>") <>
             gross_row_xml("A", "2", "123.00", "49.20", "196.80"),
         totals: {"-20.00", "-4.60"},
         gross_total: "-24.60"
       )}
    ]
    |> Enum.with_index(fn {ksef_number, xml}, index ->
      %{ksef_number: ksef_number, xml: xml, permanent_storage_date: "2026-03-08T09:0#{index}:00Z"}
    end)
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    amounts =
      SalesInvoice
      |> Ash.Query.load(sales_invoice_items: [:net_value, :gross_value])
      |> then(
        &SalesInvoice.list!(%{documents: true},
          scope: sales_invoice_scope(organization_id),
          query: &1
        )
      )
      |> Map.new(fn invoice ->
        {invoice.invoice_number,
         for item <- Enum.sort_by(invoice.sales_invoice_items, & &1.index) do
           Enum.map(
             [item.unit_price, item.discount, item.net_value, item.gross_value],
             &(&1 |> Decimal.round(2) |> Decimal.to_string())
           )
         end}
      end)

    free = ["27.10", "81.29", "0.00", "0.00"]

    assert amounts["GROSSDISC/#{suffix}"] == [["100.00", "20.00", "180.00", "221.40"], free]
    assert amounts["GROSSDISCKOR/#{suffix}"] == [["100.00", "40.00", "160.00", "196.80"], free]
  end

  # The line each invoice has and the differences its corrections state, each with its document's
  # net and VAT, and the unit price and discount the last correction leaves it.
  test "keeps the price and discount of a line its corrections state differences of", %{
    organization_id: organization_id
  } do
    cases = [
      # A discount of nothing leaves the price rounded as one without a discount: 10.00 / 3.
      {"NONE",
       [
         {"<P_8B>1</P_8B><P_9A>10.00</P_9A><P_11>10.00</P_11>", "10.00", "2.30"},
         {"<P_8B>2</P_8B><P_10>0.00</P_10><P_11>0.00</P_11>", "0.00", "0.00"}
       ], "3.33333333", "0.00"},
      # -20.00 / 3 rounded towards zero would leave a value the discount exceeds.
      {"NEGATIVE",
       [
         {"<P_8B>2</P_8B><P_9A>-10.00</P_9A><P_10>-20.00</P_10><P_11>0.00</P_11>", "0.00", "0.00"},
         {"<P_8B>1</P_8B><P_11>0.00</P_11>", "0.00", "0.00"}
       ], "-6.66666667", "-20.00"},
      {"REMOVED",
       [
         {"<P_8B>1</P_8B><P_9B>123.00</P_9B><P_10>12.30</P_10><P_11A>110.70</P_11A>", "90.00", "20.70"},
         {"<P_8B>0</P_8B><P_10>-12.30</P_10><P_11A>12.30</P_11A>", "10.00", "2.30"}
       ], "100.00000000", "0"},
      # Half of a discount whose net does not divide, which must not show in the price.
      {"PARTIAL",
       [
         {"<P_8B>2</P_8B><P_9B>123.00</P_9B><P_10>21.00</P_10><P_11A>225.00</P_11A>", "182.93", "42.07"},
         {"<P_8B>-1</P_8B><P_9B>123.00</P_9B><P_10>-10.50</P_10><P_11A>-112.50</P_11A>", "-91.46", "-21.04"}
       ], "100.00000000", "8.53658537"},
      # The same line again keeps its price, though both net discounts were rounded down.
      {"SAME-GROSS",
       List.duplicate(
         {"<P_8B>1</P_8B><P_9B>123.00</P_9B><P_10>0.04</P_10><P_11A>122.96</P_11A>", "99.97", "22.99"},
         2
       ), "100.00000000", "0.06504064"},
      # So does one whose price, 10.00 / 3, was rounded up when it was imported.
      {"SAME-NET", List.duplicate({"<P_8B>3</P_8B><P_10>1.00</P_10><P_11>9.00</P_11>", "9.00", "2.07"}, 2), "3.33333334",
       "2.00"},
      # A grosz more moves the price of a million units by the last decimal, which is no rounding.
      {"LARGE",
       [
         {"<P_8B>1000000</P_8B><P_9A>1.00</P_9A><P_11>1000000.00</P_11>", "1000000.00", "230000.00"},
         {"<P_8B>0</P_8B><P_10>0.00</P_10><P_11>0.01</P_11>", "0.01", "0.00"}
       ], "1.00000001", "0.00"},
      # 0.60 + 0.60 - 1.20 gross, each made net on its own.
      {"PARTS",
       [
         {"<P_8B>10</P_8B><P_9B>12.30</P_9B><P_10>0.60</P_10><P_11A>122.40</P_11A>", "99.51", "22.89"},
         {"<P_8B>0</P_8B><P_10>0.60</P_10><P_11A>-0.60</P_11A>", "-0.49", "-0.11"},
         {"<P_8B>0</P_8B><P_10>-1.20</P_10><P_11A>1.20</P_11A>", "0.98", "0.22"}
       ], "10.00000000", "0"},
      # 1.5 x 33.33 is 49.995, stated as 50.00: the same line again states the price it keeps, and
      # one that states a value alone, or another price, moves it.
      {"SAME-PRICE",
       List.duplicate(
         {"<P_8B>1.5</P_8B><P_9A>33.33</P_9A><P_11>50.00</P_11>", "50.00", "11.50"},
         3
       ), "33.33", ""},
      {"VALUE-ALONE",
       [
         {"<P_8B>1.5</P_8B><P_9A>33.33</P_9A><P_11>50.00</P_11>", "50.00", "11.50"},
         {"<P_8B>1.5</P_8B><P_11>50.00</P_11>", "50.00", "11.50"}
       ], "33.33333333", ""},
      # The price it states does not give its value, so the value decides.
      {"OTHER-VALUE",
       [
         {"<P_8B>1.5</P_8B><P_9A>33.33</P_9A><P_11>50.00</P_11>", "50.00", "11.50"},
         {"<P_8B>1.5</P_8B><P_9A>33.33</P_9A><P_11>40.00</P_11>", "40.00", "9.20"}
       ], "30.00000000", ""},
      # A larger discount taken back than the line had leaves a negative one, which 0.001 x 1.00 cannot hold.
      {"SIGN",
       [
         {"<P_8B>1.004</P_8B><P_9A>1.00</P_9A><P_10>0.010</P_10><P_11>0.99</P_11>", "0.99", "0.23"},
         {"<P_8B>-1.003</P_8B><P_9A>1.00</P_9A><P_10>-0.011</P_10><P_11>-0.99</P_11>", "-0.99", "-0.23"}
       ], "-1.00000000", "-0.001"}
    ]

    for {name, documents, _unit_price, _discount} <- cases do
      original = "KSEF-DIFF-#{name}"

      documents
      |> Enum.with_index(fn {amounts, net, vat}, index ->
        opts = [
          rows:
            "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>A</P_7><P_8A>szt.</P_8A>#{amounts}" <>
              "<P_12>23</P_12></FaWiersz>",
          totals: {net, vat},
          gross_total: Decimal.add(net, vat)
        ]

        opts = if index == 0, do: opts, else: [kind: "KOR", corrects: original] ++ opts

        %{
          ksef_number: if(index == 0, do: original, else: "#{original}-#{index}"),
          xml: sales_invoice_xml("#{name}/#{index}", opts),
          permanent_storage_date: "2026-03-08T09:0#{index}:00Z"
        }
      end)
      |> import_sales_package!(organization_id)
    end

    lines =
      SalesInvoice
      |> Ash.Query.load(:sales_invoice_items)
      |> then(
        &SalesInvoice.list!(%{documents: true},
          scope: sales_invoice_scope(organization_id),
          query: &1
        )
      )
      |> Map.new(fn %{sales_invoice_items: [item]} = invoice ->
        {invoice.invoice_number, {to_string(item.unit_price), to_string(item.discount)}}
      end)

    assert Map.new(cases, fn {name, documents, _unit_price, _discount} ->
             {name, lines["#{name}/#{length(documents) - 1}"]}
           end) ==
             Map.new(cases, fn {name, _documents, unit_price, discount} ->
               {name, {unit_price, discount}}
             end)
  end

  # The net discount of a line given away does not divide, so its price must be rounded up.
  test "adds units to a gross-priced line discounted whole", %{organization_id: organization_id} do
    original = "KSEF-GROSSFREE-#{System.unique_integer([:positive])}"

    opts = [
      rows: gross_row_xml("B", "3", "33.33", "99.99", "0.00"),
      totals: {"0.00", "0.00"},
      gross_total: "0.00"
    ]

    [
      {original, sales_invoice_xml("GROSSFREE/1", opts)},
      {original <> "-KOR", sales_invoice_xml("GROSSFREE/KOR/1", [kind: "KOR", corrects: original] ++ opts)}
    ]
    |> Enum.with_index(fn {ksef_number, xml}, index ->
      %{ksef_number: ksef_number, xml: xml, permanent_storage_date: "2026-03-08T09:0#{index}:00Z"}
    end)
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)
  end

  # A gross-priced document rounds each line's VAT from its gross: 1.25 x 23/123 is 0.2337, 0.23 a
  # line, so P_14_1 is 0.46 while the lines' unrounded sum rounds to 0.47; the nets they leave,
  # 1.02 each, sum to P_13_1. Keeping the rounded VAT makes the group and its 1.98 PLN, P_14_1W,
  # exact, and the price of each 0.1 line the 10.20 of its net.
  test "keeps the VAT an issuer rounded per line of a gross-priced document", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    ksef_number = "KSEF-GROSSVAT-#{suffix}"

    [
      %{
        ksef_number: ksef_number,
        xml:
          sales_invoice_xml("GROSSVAT/#{suffix}",
            currency: "EUR",
            rows: gross_rows_xml([{"A", "1.25"}, {"B", "1.25"}], "4.3128", "0.1"),
            totals: {"2.04", "0.46"},
            gross_total: "2.50",
            vat_pln: "1.98"
          ),
        permanent_storage_date: "2026-03-08T09:00:00Z"
      }
    ]
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    invoice =
      SalesInvoice
      |> Ash.Query.load([:gross_value, sales_invoice_items: [:net_value, :vat_value]])
      |> then(
        &SalesInvoice.list!(%{documents: true},
          scope: sales_invoice_scope(organization_id),
          query: &1
        )
      )
      |> Enum.find(&(&1.ksef_number == ksef_number))

    assert lines(invoice) == [{"A", "1.02"}, {"B", "1.02"}]

    assert invoice.sales_invoice_items
           |> Enum.sort_by(& &1.index)
           |> Enum.map(&Decimal.round(&1.unit_price, 2)) == [
             Decimal.new("10.20"),
             Decimal.new("10.20")
           ]

    assert invoice.gross_value == Decimal.new("2.50")

    assert invoice.sales_invoice_items
           |> Enum.map(& &1.vat_value)
           |> Enum.reduce(&Decimal.add/2) == Decimal.new("0.46")

    assert CurrencyRates.vat_in_pln(invoice.sales_invoice_items) == Decimal.new("1.98")
  end

  # The issuer converts each line's VAT to PLN at its rate and rounds it: 465.81 x 4.3128 is
  # 2008.95, and the four siblings add 11829.98, so P_14_1W is 13838.93, while the group's 3208.80
  # at 4.3128 gives 13838.91. The invoice keeps the PLN VAT its document states.
  test "imports a foreign-currency invoice converting VAT per line", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    ksef_number = "KSEF-LINEVATPLN-#{suffix}"

    [
      %{
        ksef_number: ksef_number,
        xml:
          sales_invoice_xml("LINEVATPLN/#{suffix}",
            currency: "EUR",
            rows:
              vat_rows_xml(
                Enum.map(["2025.26", "2463.87", "4610.73", "2776.68", "2074.76"], fn net ->
                  {"Usługa", net, net}
                end),
                "4.3128"
              ),
            totals: {"13951.30", "3208.80"},
            gross_total: "17160.10",
            vat_pln: "13838.93"
          ),
        permanent_storage_date: "2026-03-08T09:00:00Z"
      }
    ]
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    invoice = imported_invoice(ksef_number, organization_id)

    assert invoice.stated_vat_pln == %{:P_14_1 => Decimal.new("13838.93")}
  end

  # The issuer converts each line's net to PLN first and takes 23% of it, rounded: 2040.59 x 4.3128
  # is 8800.66, 2024.15 of VAT, and the siblings add 7574.24, so P_14_1W is 9598.39, while the
  # group's 2225.57 at 4.3128 gives 9598.44. The invoice keeps the PLN VAT its document states.
  test "imports a foreign-currency invoice converting VAT of each line's PLN net", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    ksef_number = "KSEF-NETVATPLN-#{suffix}"

    [
      %{
        ksef_number: ksef_number,
        xml:
          sales_invoice_xml("NETVATPLN/#{suffix}",
            currency: "EUR",
            lines:
              Enum.map(["2040.59", "2597.51", "458.76", "1151.5", "3428.00"], fn net ->
                {"Usługa", net, net, false}
              end),
            totals: {"9676.36", "2225.57"},
            gross_total: "11901.93",
            currency_rates: List.duplicate("4.3128", 5),
            vat_pln: "9598.39"
          ),
        permanent_storage_date: "2026-03-08T09:00:00Z"
      }
    ]
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    invoice = imported_invoice(ksef_number, organization_id)

    assert invoice.stated_vat_pln == %{:P_14_1 => Decimal.new("9598.39")}
  end

  # A P_14_1W that none of the lawful conversions gives is still skipped.
  test "skips a foreign-currency invoice whose PLN VAT matches no conversion", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])
    ksef_number = "KSEF-NOVATPLN-#{suffix}"

    assert {:error, %SkippedInvoicesError{skipped: skipped}} =
             import_sales_package!(
               [
                 %{
                   ksef_number: ksef_number,
                   xml:
                     sales_invoice_xml("NOVATPLN/#{suffix}",
                       currency: "EUR",
                       lines:
                         Enum.map(
                           ["2025.26", "2463.87", "4610.73", "2776.68", "2074.76"],
                           fn net ->
                             {"Usługa", net, net, false}
                           end
                         ),
                       totals: {"13951.30", "3208.80"},
                       gross_total: "17160.10",
                       currency_rates: List.duplicate("4.3128", 5),
                       vat_pln: "13000.00"
                     ),
                   permanent_storage_date: "2026-03-08T09:00:00Z"
                 }
               ],
               organization_id
             )

    assert [%{ksef_number: ^ksef_number, reason: "ksef_vat: " <> _}] = skipped
  end

  defp imported_invoice(ksef_number, organization_id) do
    SalesInvoice
    |> Ash.Query.load([:stated_vat_pln, sales_invoice_items: [:net_value, :vat_value]])
    |> then(
      &SalesInvoice.list!(%{documents: true},
        scope: sales_invoice_scope(organization_id),
        query: &1
      )
    )
    |> Enum.find(&(&1.ksef_number == ksef_number))
  end

  # The one advance a settlement invoice deducts, and what it leaves to pay.
  defp assert_settles(ksef_number, organization_id, deducted: deducted, due: due) do
    settlement =
      ksef_number
      |> imported_invoice(organization_id)
      |> Ash.load!([:amount_due, :settlement_entries],
        scope: sales_invoice_scope(organization_id)
      )

    assert [%{kind: :deduction, amount: amount}] = settlement.settlement_entries
    assert Decimal.equal?(amount, deducted)
    assert Decimal.equal?(Money.to_decimal(settlement.amount_due), due)
  end

  # The revenue and VAT the tax forecast counts for a settlement invoice.
  defp assert_forecast(ksef_number, organization_id, net: net, vat: vat) do
    actor = %SystemActor{org_id: organization_id, role: :tax_forecaster}
    documents = Documents.read(2026, actor: actor, tenant: organization_id)
    settlements = Enum.filter(documents.sales_invoices, &(&1.ksef_number == ksef_number))

    assert [%{side: :output, amount: output_vat}] = VatEntries.build(settlements, [], false)
    assert Decimal.equal?(output_vat, vat)

    assert [%{side: :revenue, amount: revenue}] =
             documents
             |> Map.merge(%{sales_invoices: settlements, categories: %{}})
             |> IncomeEntries.build(%{is_vat_payer: true, legal_form: nil}, nil)

    assert Decimal.equal?(revenue, net)
  end

  defp lines(invoice) do
    invoice.sales_invoice_items
    |> Enum.sort_by(& &1.index)
    |> Enum.map(&{&1.name, Decimal.to_string(&1.net_value, :normal)})
  end

  defp quantities(invoice) do
    invoice.sales_invoice_items
    |> Enum.sort_by(& &1.index)
    |> Enum.map(&Decimal.to_string(&1.quantity, :normal))
  end

  # Each line's name, quantity, unit price, net, VAT and gross.
  defp line_amounts(invoice, organization_id) do
    invoice
    |> Ash.load!([sales_invoice_items: [:net_value, :vat_value, :gross_value]],
      scope: sales_invoice_scope(organization_id)
    )
    |> Map.fetch!(:sales_invoice_items)
    |> Enum.sort_by(& &1.index)
    |> Enum.map(fn line ->
      [unit_price, net, vat, gross] =
        for amount <- [line.unit_price, line.net_value, line.vat_value, line.gross_value],
            do: amount |> Decimal.round(2) |> Decimal.to_string(:normal)

      {line.name, Decimal.to_string(line.quantity, :normal), unit_price, net, vat, gross}
    end)
  end

  defp ksef_scope(organization_id) do
    %Scope{
      actor: %SystemActor{org_id: organization_id, role: :ksef_session},
      tenant: organization_id
    }
  end

  defp sales_invoice_scope(organization_id) do
    %Scope{
      actor: %SystemActor{org_id: organization_id, role: :sales_invoice_processor},
      tenant: organization_id
    }
  end

  defp poll_export_args(organization_id, encryption_data, reference_number) do
    %{
      "action" => "poll_export",
      "organization_id" => organization_id,
      "reference_number" => reference_number,
      "encryption_key" => Base.encode64(encryption_data.key),
      "encryption_iv" => Base.encode64(encryption_data.iv),
      "date_from" => "2026-03-01T00:00:00Z"
    }
  end

  defp build_encrypted_package(invoices, encryption_data) do
    metadata_json = metadata_json(invoices)

    zip_entries = [
      {~c"_metadata.json", metadata_json}
      | Enum.map(invoices, fn %{ksef_number: ksef_number, xml: xml} ->
          {String.to_charlist("#{ksef_number}.xml"), xml}
        end)
    ]

    {:ok, {_name, zip_binary}} = :zip.create(~c"ksef-export.zip", zip_entries, [:memory])

    encrypted_package =
      Encryption.encrypt_aes256_cbc(zip_binary, encryption_data.key, encryption_data.iv)

    {zip_binary, encrypted_package}
  end

  defp metadata_json(invoices) do
    invoices
    |> Enum.map(fn %{ksef_number: ksef_number, permanent_storage_date: permanent_storage_date} ->
      %{
        "ksefNumber" => ksef_number,
        "permanentStorageDate" => permanent_storage_date
      }
    end)
    |> then(&%{"invoices" => &1})
    |> Jason.encode!()
  end

  defp package_part(zip_binary, encrypted_package, url) do
    encrypted_hash = :crypto.hash(:sha256, encrypted_package)
    part_hash = :crypto.hash(:sha256, zip_binary)

    %{
      "ordinalNumber" => 1,
      "url" => url,
      "method" => "GET",
      "expirationDate" => DateTime.utc_now() |> DateTime.shift(hour: 1) |> DateTime.to_iso8601(),
      "partHash" => Base.encode64(part_hash),
      "encryptedPartHash" => Base.encode64(encrypted_hash)
    }
  end

  defp cost_invoices_by_ksef_number(ksef_numbers, scope) do
    CostInvoice
    |> Ash.Query.filter(ksef_number in ^ksef_numbers)
    |> Ash.Query.sort(ksef_number: :asc)
    |> Ash.Query.load([:blob])
    |> then(&CostInvoice.list!(scope: scope, query: &1))
  end

  defp insert_existing_cost_invoice!(organization_id, ksef_number) do
    Ash.Seed.seed!(CostInvoice, %{
      seller: "Existing Supplier Sp. z o.o.",
      seller_display_name: "Existing Supplier",
      seller_address: "ul. Testowa 1, 00-001 Warszawa",
      sale_date: ~D[2026-03-01],
      issue_date: ~D[2026-03-01],
      due_date: ~D[2026-03-15],
      amount: Money.new!("PLN", Decimal.new("-50.00")),
      description: "Existing imported invoice",
      invoice_identifier: "EXISTING/#{System.unique_integer([:positive])}",
      skip_invoicing: false,
      organization_id: organization_id,
      ksef_number: ksef_number,
      ksef_permanent_storage_date: ~N[2026-03-01 08:00:00],
      ksef_downloaded_at: DateTime.utc_now()
    })
  end

  defp invoice_xml(opts) do
    invoice_identifier = Keyword.fetch!(opts, :invoice_identifier)
    total_amount = Keyword.fetch!(opts, :total_amount)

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
        <KodWaluty>#{Keyword.get(opts, :currency, "PLN")}</KodWaluty>
        <P_1>#{Keyword.get(opts, :issue_date, "2026-03-06")}</P_1>
        <P_2>#{invoice_identifier}</P_2>
        <P_15>#{total_amount}</P_15>
        <RodzajFaktury>#{Keyword.get(opts, :kind, "VAT")}</RodzajFaktury>
        <Platnosc>
          #{if opts[:partially_paid], do: "<ZnacznikZaplatyCzesciowej>1</ZnacznikZaplatyCzesciowej><ZaplataCzesciowa><KwotaZaplatyCzesciowej>50.00</KwotaZaplatyCzesciowej><DataZaplatyCzesciowej>2026-03-06</DataZaplatyCzesciowej></ZaplataCzesciowa>"}
          <FormaPlatnosci>6</FormaPlatnosci>
          <TerminPlatnosci>
            <Termin>2026-03-20</Termin>
          </TerminPlatnosci>
        </Platnosc>
        <FaWiersz>
          <NrWierszaFa>1</NrWierszaFa>
          <P_7>Imported line</P_7>
          <P_8B>1</P_8B>
          <P_9A>#{total_amount}</P_9A>
        </FaWiersz>
        #{if deposit = opts[:deposit], do: "<Rozliczenie><Obciazenia><Kwota>#{deposit}</Kwota><Powod>Kaucja</Powod></Obciazenia></Rozliczenie>"}
        #{if deduction = opts[:deduction], do: "<Rozliczenie><Odliczenia><Kwota>#{deduction}</Kwota><Powod>Nadpłata</Powod></Odliczenia></Rozliczenie>"}
      </Fa>
    </Faktura>
    """
  end

  defp seed_sales_invoice!(organization_id, invoice_number, attrs) do
    Ash.Seed.seed!(
      SalesInvoice,
      Map.merge(
        %{
          invoice_number: invoice_number,
          issue_date: ~D[2026-03-06],
          currency: "PLN",
          buyer_full_name: "Kupiec Sp. z o.o.",
          organization_id: organization_id
        },
        Map.new(attrs)
      )
    )
  end

  test "imports sales invoices whose buyer has no address", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])

    [
      {"CONSUMER/#{suffix}", "<BrakID>1</BrakID><Nazwa>Jan Kowalski</Nazwa>"},
      {"ONE-WORD/#{suffix}", "<BrakID>1</BrakID><Nazwa>Konsument</Nazwa>"},
      {"COMPANY/#{suffix}", "<NIP>5260250274</NIP><Nazwa>Kupiec Sp. z o.o.</Nazwa>"},
      # FA(3) makes the country of another tax ID optional.
      {"NO-COUNTRY/#{suffix}", "<NrID>987654321</NrID><Nazwa>Acme Ltd</Nazwa>"}
    ]
    |> Enum.map(fn {number, buyer} ->
      %{
        ksef_number: "KSEF-#{number}",
        xml: sales_invoice_xml(number, buyer: "<DaneIdentyfikacyjne>#{buyer}</DaneIdentyfikacyjne>"),
        permanent_storage_date: "2026-03-08T09:00:00Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    invoices =
      %{documents: true}
      |> SalesInvoice.list!(scope: sales_invoice_scope(organization_id))
      |> Map.new(&{&1.invoice_number, &1})

    assert %{
             buyer_type: :individual,
             buyer_surname: "Kowalski",
             buyer_country: "PL",
             buyer_address: nil
           } =
             invoices["CONSUMER/#{suffix}"]

    assert %{
             buyer_type: :individual,
             buyer_display_name: "Konsument",
             buyer_given_name: nil,
             buyer_surname: "Konsument",
             buyer_country: "PL"
           } =
             invoices["ONE-WORD/#{suffix}"]

    assert %{
             buyer_type: :company,
             buyer_id: "987654321",
             buyer_other_tax_id: true,
             buyer_country: nil
           } =
             invoices["NO-COUNTRY/#{suffix}"]

    assert %{
             buyer_type: :company,
             buyer_id: "5260250274",
             buyer_country: "PL",
             buyer_address: nil
           } =
             invoices["COMPANY/#{suffix}"]
  end

  # FA(3) lets other software leave out what Firmowid asks for when it issues an invoice itself.
  test "imports sales invoices without a buyer tax ID, a payment method or a transfer account", %{
    organization_id: organization_id
  } do
    suffix = System.unique_integer([:positive])

    [
      {"NO-ID/#{suffix}", buyer: @foreign_buyer_xml},
      {"NO-ACCOUNT/#{suffix}", payment: "<FormaPlatnosci>6</FormaPlatnosci>"},
      {"NO-METHOD/#{suffix}", payment: ""}
    ]
    |> Enum.map(fn {number, opts} ->
      %{
        ksef_number: "KSEF-#{number}",
        xml: sales_invoice_xml(number, opts),
        permanent_storage_date: "2026-03-08T09:00:00Z"
      }
    end)
    |> import_sales_package!(organization_id)
    |> then(&assert &1 == :ok)

    invoices =
      %{documents: true}
      |> SalesInvoice.list!(scope: sales_invoice_scope(organization_id))
      |> Map.new(&{&1.invoice_number, &1})

    assert %{buyer_id: nil, buyer_country: "DE", buyer_full_name: "Acme GmbH"} =
             invoices["NO-ID/#{suffix}"]

    assert %{payment_method: :transfer, seller_account_number: nil} =
             invoices["NO-ACCOUNT/#{suffix}"]

    assert %{payment_method: nil, payment_description: nil} = invoices["NO-METHOD/#{suffix}"]
  end

  @buyer_xml "<DaneIdentyfikacyjne><NIP>5260250274</NIP><Nazwa>Kupiec Sp. z o.o.</Nazwa></DaneIdentyfikacyjne><Adres><KodKraju>PL</KodKraju><AdresL1>ul. Kupiecka 2, 00-002 Kraków</AdresL1></Adres>"

  defp import_sales_package!(invoices, organization_id) do
    reference = "export-ref-#{System.unique_integer([:positive])}"
    encryption_data = Encryption.generate_encryption_data()
    {zip_binary, encrypted_package} = build_encrypted_package(invoices, encryption_data)

    part =
      package_part(zip_binary, encrypted_package, "https://ksef.example/downloads/#{reference}")

    Req.Test.stub(:ksef_api, fn conn ->
      case conn.request_path do
        "/invoices/exports/" <> ^reference ->
          Req.Test.json(conn, %{
            "status" => %{"code" => 200},
            "package" => %{"parts" => [part], "isTruncated" => false}
          })

        "/downloads/" <> ^reference ->
          Plug.Conn.send_resp(conn, 200, encrypted_package)

        _ ->
          Plug.Conn.send_resp(conn, 404, "unexpected request: #{conn.request_path}")
      end
    end)

    args =
      organization_id
      |> poll_export_args(encryption_data, reference)
      |> Map.put("subject_type", "Subject1")

    perform_job(FetchWorker, args)
  end

  defp skipped_ksef_numbers({:error, %SkippedInvoicesError{skipped: skipped}}),
    do: skipped |> Enum.map(& &1.ksef_number) |> Enum.sort()

  # Lines are {name, unit price, before?}, {name, unit price, net value, before?} or
  # {name, unit price, net value, discount, before?}, one unit each at 23% VAT.
  defp group_net(lines) do
    lines
    |> Enum.map(fn {_name, _price, net, _discount, _before?} -> Decimal.new(net) end)
    |> Enum.reduce(Decimal.new(0), &Decimal.add/2)
    |> Decimal.round(2)
  end

  defp group_vat(lines) do
    lines
    |> Enum.map(fn {_name, _price, net, _discount, _before?} ->
      Decimal.mult(Decimal.new(net), Decimal.new("0.23"))
    end)
    |> Enum.reduce(Decimal.new(0), &Decimal.add/2)
    |> Decimal.round(2)
  end

  defp gross_total(lines) do
    lines
    |> Enum.map(fn {_name, _price, net, _discount, before?} ->
      gross = Decimal.mult(Decimal.new(net), Decimal.new("1.23"))
      if before?, do: Decimal.negate(gross), else: gross
    end)
    |> Enum.reduce(Decimal.new(0), &Decimal.add/2)
    |> Decimal.round(2)
  end

  defp normalize_line({name, price, before?}), do: {name, price, price, nil, before?}
  defp normalize_line({name, price, net, before?}), do: {name, price, net, nil, before?}
  defp normalize_line(line), do: line

  defp rows_xml(lines, currency_rates) do
    lines
    |> Enum.with_index(1)
    |> Enum.map_join(fn {{name, price, net, discount, before?}, index} ->
      currency_rate = Enum.at(currency_rates, index - 1)

      """
      <FaWiersz>
        <NrWierszaFa>#{index}</NrWierszaFa>
        <P_7>#{name}</P_7>
        <P_8A>szt.</P_8A>
        <P_8B>1</P_8B>
        <P_9A>#{price}</P_9A>
        #{if discount, do: "<P_10>#{discount}</P_10>"}
        <P_11>#{net}</P_11>
        <P_12>23</P_12>
        #{if currency_rate, do: "<KursWaluty>#{currency_rate}</KursWaluty>"}
        #{if before?, do: "<StanPrzed>1</StanPrzed>"}
      </FaWiersz>
      """
    end)
  end

  # A line a document states complete (P_11, P_11Vat and P_11A), its VAT rounded to the grosz.
  defp vat_rows_xml(lines, currency_rate) do
    lines
    |> Enum.with_index(1)
    |> Enum.map_join(fn {{name, price, net}, index} ->
      net = Decimal.new(net)
      vat = net |> Decimal.mult(Decimal.new("0.23")) |> Decimal.round(2)

      """
      <FaWiersz>
        <NrWierszaFa>#{index}</NrWierszaFa>
        <P_7>#{name}</P_7>
        <P_8A>szt.</P_8A>
        <P_8B>1</P_8B>
        <P_9A>#{price}</P_9A>
        <P_11>#{net}</P_11>
        <P_11Vat>#{vat}</P_11Vat>
        <P_11A>#{Decimal.add(net, vat)}</P_11A>
        <P_12>23</P_12>
        <KursWaluty>#{currency_rate}</KursWaluty>
      </FaWiersz>
      """
    end)
  end

  # A line a document prices in gross (P_11A) alone, with no VAT of its own.
  defp gross_rows_xml(lines, currency_rate, quantity) do
    lines
    |> Enum.with_index(1)
    |> Enum.map_join(fn {{name, gross}, index} ->
      """
      <FaWiersz>
        <NrWierszaFa>#{index}</NrWierszaFa>
        <P_7>#{name}</P_7>
        <P_8A>szt.</P_8A>
        <P_8B>#{quantity}</P_8B>
        <P_11A>#{gross}</P_11A>
        <P_12>23</P_12>
        <KursWaluty>#{currency_rate}</KursWaluty>
      </FaWiersz>
      """
    end)
  end

  # A line priced in gross (P_9B) with a discount (P_10), as other software states it.
  defp gross_row_xml(name, quantity, price, discount, gross) do
    "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>#{name}</P_7><P_8A>szt.</P_8A>" <>
      "<P_8B>#{quantity}</P_8B><P_9B>#{price}</P_9B><P_10>#{discount}</P_10>" <>
      "<P_11A>#{gross}</P_11A><P_12>23</P_12></FaWiersz>"
  end

  # P_14_1 is the 23% group's VAT rounded to the grosz; for a correction, the change between
  # the rounded groups after and before it.
  defp group_totals(lines) do
    {before, after_} =
      Enum.split_with(lines, fn {_name, _price, _net, _discount, before?} -> before? end)

    {Decimal.sub(group_net(after_), group_net(before)), Decimal.sub(group_vat(after_), group_vat(before))}
  end

  # An advance of 36.90 for part of the 123.00 order, stating only its order, so it is invoiced by
  # rate group.
  defp group_advance_xml(invoice_number) do
    sales_invoice_xml(invoice_number,
      kind: "ZAL",
      rows: "",
      totals: {Decimal.new("30.00"), Decimal.new("6.90")},
      gross_total: Decimal.new("36.90"),
      order_xml: order_xml([{"100.00", false}])
    )
  end

  # An order of 123.00 whose rows, {net value, before?} at 23% VAT, state 100.00 each.
  defp order_xml(rows) do
    rows =
      rows
      |> Enum.with_index(1)
      |> Enum.map_join(fn {{net, before?}, index} ->
        vat = net |> Decimal.new() |> Decimal.mult(Decimal.new("0.23")) |> Decimal.round(2)

        """
        <ZamowienieWiersz>
          <NrWierszaZam>#{index}</NrWierszaZam>
          <P_7Z>Usługa</P_7Z>
          <P_8AZ>szt.</P_8AZ>
          <P_8BZ>1</P_8BZ>
          <P_9AZ>#{net}</P_9AZ>
          <P_11NettoZ>#{net}</P_11NettoZ>
          <P_11VatZ>#{vat}</P_11VatZ>
          <P_12Z>23</P_12Z>
          #{if before?, do: "<StanPrzedZ>1</StanPrzedZ>"}
        </ZamowienieWiersz>
        """
      end)

    "<Zamowienie><WartoscZamowienia>123.00</WartoscZamowienia>#{rows}</Zamowienie>"
  end

  # An advance of 80.00 for 123.00 of goods, which a settlement invoice deducts from its lines.
  defp settlement_advance_xml(invoice_number) do
    sales_invoice_xml(invoice_number, kind: "ZAL", lines: [{"Zaliczka", "65.04", false}])
  end

  # A settlement invoice of that order, stating the 43.00 left to pay after the advance.
  defp settlement_xml(invoice_number, advance_ksef_number) do
    sales_invoice_xml(invoice_number,
      kind: "ROZ",
      totals: {Decimal.new("34.96"), Decimal.new("8.04")},
      gross_total: Decimal.new("43.00"),
      advances_xml: advances_xml(advance_ksef_number)
    )
  end

  defp advances_xml(ksef_number) do
    "<FakturaZaliczkowa><NrKSeFFaZaliczkowej>#{ksef_number}</NrKSeFFaZaliczkowej></FakturaZaliczkowa>"
  end

  defp sales_invoice_xml(invoice_number, opts) do
    kind = Keyword.get(opts, :kind, "VAT")
    lines = Keyword.get(opts, :lines, [{"Usługa", "100.00", false}])

    lines = Enum.map(lines, &normalize_line/1)

    # P_14_1 is the 23% group's VAT rounded to the grosz; for a correction, the change between
    # the rounded groups after and before it.
    {net_total, vat_total} = Keyword.get_lazy(opts, :totals, fn -> group_totals(lines) end)

    # P_15 of a correction is the change it makes.
    gross_total = Keyword.get_lazy(opts, :gross_total, fn -> gross_total(lines) end)

    rows =
      Keyword.get_lazy(opts, :rows, fn ->
        rows_xml(lines, Keyword.get(opts, :currency_rates, []))
      end)

    """
    <?xml version="1.0" encoding="utf-8"?>
    <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
      <Podmiot1>
        #{optional_xml("PrefiksPodatnika", opts[:seller_vat_prefix])}
        <DaneIdentyfikacyjne>
          <NIP>7191575524</NIP>
          <Nazwa>Other Software Seller</Nazwa>
        </DaneIdentyfikacyjne>
        <Adres>
          <KodKraju>PL</KodKraju>
          <AdresL1>ul. Mockowana 10, 00-100 Warszawa</AdresL1>
        </Adres>
      </Podmiot1>
      <Podmiot2>
        #{Keyword.get(opts, :buyer, @buyer_xml)}
      </Podmiot2>
      <Fa>
        <KodWaluty>#{Keyword.get(opts, :currency, "PLN")}</KodWaluty>
        <P_1>#{Keyword.get(opts, :issue_date, "2026-03-06")}</P_1>
        <P_2>#{invoice_number}</P_2>
        #{Keyword.get(opts, :groups_xml, "<P_13_1>#{net_total}</P_13_1><P_14_1>#{vat_total}</P_14_1>")}
        #{if vat_pln = opts[:vat_pln], do: "<P_14_1W>#{vat_pln}</P_14_1W>"}
        <P_15>#{gross_total}</P_15>
        #{if opts[:split_payment], do: "<Adnotacje><P_18A>1</P_18A></Adnotacje>"}
        <RodzajFaktury>#{kind}</RodzajFaktury>
        #{opts[:correction_effect_xml]}
        #{if kind in ~w(KOR KOR_ZAL KOR_ROZ), do: corrected_xml(Keyword.get(opts, :corrects))}
        #{opts[:corrected_data_xml]}
        #{optional_xml("P_15ZK", opts[:amount_before])}
        #{opts[:advances_xml]}
        #{rows}
        #{if due = opts[:settlement], do: "<Rozliczenie><Obciazenia><Kwota>20.00</Kwota><Powod>Opłata</Powod></Obciazenia><SumaObciazen>20.00</SumaObciazen><DoZaplaty>#{due}</DoZaplaty></Rozliczenie>"}
        #{opts[:settlement_xml]}
        <Platnosc>
          <TerminPlatnosci>
            #{opts[:term] || "<Termin>2026-03-20</Termin>"}
          </TerminPlatnosci>
          #{if opts[:partially_paid], do: "<ZnacznikZaplatyCzesciowej>1</ZnacznikZaplatyCzesciowej><ZaplataCzesciowa><KwotaZaplatyCzesciowej>50.00</KwotaZaplatyCzesciowej><DataZaplatyCzesciowej>2026-03-06</DataZaplatyCzesciowej></ZaplataCzesciowa>"}
          #{Keyword.get_lazy(opts, :payment, fn -> payment_method_xml(opts[:payment_description]) <> "<RachunekBankowy><NrRB>12345678901234567890123456</NrRB>#{swift_xml(opts[:swift])}#{optional_xml("NazwaBanku", opts[:bank_name])}#{optional_xml("OpisRachunku", opts[:account_description])}</RachunekBankowy>" end)}
        </Platnosc>
        #{opts[:order_xml]}
      </Fa>
    </Faktura>
    """
  end

  # One DaneFaKorygowanej per corrected invoice; no number when the invoice was issued outside KSeF.
  defp corrected_xml(numbers) when is_list(numbers), do: Enum.map_join(numbers, &dane_fa_korygowanej/1)

  defp corrected_xml(ksef_number), do: dane_fa_korygowanej(ksef_number)

  # An invoice issued outside KSeF has no number to link it by.
  defp dane_fa_korygowanej(nil) do
    "<DaneFaKorygowanej><DataWystFaKorygowanej>2026-03-06</DataWystFaKorygowanej>" <>
      "<NrFaKorygowanej>X</NrFaKorygowanej><NrKSeFN>1</NrKSeFN></DaneFaKorygowanej>"
  end

  defp dane_fa_korygowanej(ksef_number) do
    "<DaneFaKorygowanej><DataWystFaKorygowanej>2026-03-06</DataWystFaKorygowanej>" <>
      "<NrFaKorygowanej>X</NrFaKorygowanej><NrKSeF>1</NrKSeF>" <>
      "<NrKSeFFaKorygowanej>#{ksef_number}</NrKSeFFaKorygowanej></DaneFaKorygowanej>"
  end

  defp payment_method_xml(nil), do: "<FormaPlatnosci>6</FormaPlatnosci>"

  defp payment_method_xml(description) do
    "<PlatnoscInna>1</PlatnoscInna><OpisPlatnosci>#{description}</OpisPlatnosci>"
  end

  defp swift_xml(nil), do: ""
  defp swift_xml(swift), do: "<SWIFT>#{swift}</SWIFT>"

  defp optional_xml(_element, nil), do: ""
  defp optional_xml(element, value), do: "<#{element}>#{value}</#{element}>"
end
