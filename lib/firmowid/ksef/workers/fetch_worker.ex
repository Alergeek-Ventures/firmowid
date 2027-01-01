# credo:disable-for-this-file ExDNA.Credo
# Export polling, pagination, decryption, and invoice ingestion intentionally share repeated
# reliability patterns; deduplicating safely requires broader worker/service boundary extraction.
defmodule Firmowid.Ksef.Workers.FetchWorker do
  @moduledoc """
  Oban worker for fetching invoices from KSeF.

  The `subject_type` argument selects the organization's side of the invoices:
  `Subject2` (buyer, the default) imports cost invoices, `Subject1` (seller) imports
  sales invoices issued outside Firmowid through `SalesInvoiceImport`.

  Manages the two-phase fetch lifecycle:
  1. `initiate_export` — requests an encrypted export of the organization's invoices from KSeF
  2. `poll_export` — polls for export readiness, downloads encrypted package parts,
     decrypts, unzips, parses FA(3) XML, and creates `CostInvoice` or `SalesInvoice` records

  ## Reliability guarantees

  - Uses `restrictToPermanentStorageHwmDate = true` to activate KSeF's HWM
    (High Water Mark) completeness guarantee — exports only include invoices up
    to a point where KSeF guarantees no new invoices will appear.
  - KSeF caps an export's date range at 100 days, so a history import walks forward in
    windows of at most 90 days. Following KSeF's incremental sync, a truncated package
    continues from `lastPermanentStorageDate` inside the same window, and a bounded window
    that completed before the present continues from its `permanentStorageHwmDate`: the
    organization's history imports without waiting for the dispatcher.
  - Each new cost invoice of a package is recorded as `SkippedKsefCostInvoice` before anything
    else, and its record is removed once the package's invoices are saved. A later fetch starts
    no later than the oldest record left, so an invoice a crashed job never saved is fetched
    again, also when newer ones are saved meanwhile.
  - For truncated cost-invoice exports, the next-page fetch is scheduled **after** that and
    **before** saving invoices, so a crash while saving won't lose the continuation point.
    Sales-invoice pages schedule it **after** they are saved, so a correction on the next
    page finds its original; a page that crashes is retried and schedules it then.
  - If any cost invoice in a batch fails to parse or create, the others are saved and the
    job fails, so the batch is retried. The records of the failed ones stay, with the reason.
    Sales invoices import the documents they can represent and then fail the batch once with the
    ones not skipped before, or fail it right away on any other error (see `SalesInvoiceImport`).
  - Individual invoice failures are reported to Sentry with full context.
  - Polling is bounded to 120 snoozes (~60 minutes) to prevent indefinite polling.
  - An export that expires before its download is requested again at most 3 times in a row, then
    the job fails: while it goes on, no other fetch of the organization's invoices may start.
  """
  use Oban.Worker,
    queue: :ksef_fetch,
    max_attempts: 3

  import Firmowid.Ksef.Services.ApiClient, only: [parse_datetime!: 1]

  alias Ash.Error.Invalid
  alias Firmowid.Blobs
  alias Firmowid.ErrorKind
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SkippedKsefCostInvoice
  alias Firmowid.Ksef.Services.ApiClient
  alias Firmowid.Ksef.Services.Encryption
  alias Firmowid.Ksef.Services.InvoiceParser
  alias Firmowid.Ksef.Services.SalesInvoiceImport
  alias Firmowid.Ksef.Workers.SessionWorker
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query
  require Logger

  defmodule UnsavedInvoicesError do
    @moduledoc """
    KSeF cost invoices a fetch could not save. `error_kinds` name the stage and the
    `Firmowid.ErrorKind` of each distinct failure; the job meta lists the invoices.
    """
    defexception [:count, :error_kinds]

    @type t :: %__MODULE__{count: pos_integer(), error_kinds: [String.t(), ...]}

    @impl true
    # KSeF numbers contain the seller's NIP, so they stay in the job meta, which Sentry does not get.
    def message(%{count: count, error_kinds: error_kinds}) do
      "Failed to save #{count} KSeF cost invoice(s), listed in failed_invoices in the job meta: " <>
        Enum.join(error_kinds, "; ")
    end
  end

  @snooze_seconds 30
  @max_snooze_count 120
  @max_expired_exports 3

  # KSeF refuses an export whose date range spans more than 100 days (counted in UTC), so a
  # history import walks forward through shorter windows instead of asking for it all at once.
  @window_days 90

  @impl Oban.Worker
  def timeout(_job), do: to_timeout(minute: 20)

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%{args: %{"action" => action, "organization_id" => organization_id} = args} = job) do
    actor = %SystemActor{org_id: organization_id, role: :ksef_session}
    scope = %Scope{actor: actor, tenant: organization_id}

    case action do
      "initiate_export" -> initiate_export(args, organization_id)
      "poll_export" -> poll_export(args, scope, job)
    end
  end

  defp initiate_export(args, organization_id) do
    export = args |> export_window() |> Map.merge(Map.take(args, ["expired_exports"]))
    encryption_data = Encryption.generate_encryption_data()

    case perform_initiate_export(export, encryption_data, organization_id) do
      {:ok, reference_number} ->
        schedule_poll_job(reference_number, encryption_data, organization_id, export)

      {:error, _reason} = error ->
        error
    end
  end

  # A job carrying an end continues inside that window, so a truncated export stays there.
  # Any other window covers @window_days from its start, or stays open when that reaches the
  # present: KSeF's incremental sync requests the ongoing window without an end.
  defp export_window(%{"date_to" => date_to} = args) when is_binary(date_to) do
    %{
      "date_from" => args["date_from"],
      "date_to" => date_to,
      "subject_type" => subject_type(args)
    }
  end

  defp export_window(args) do
    window_end = DateTime.shift(parse_datetime!(args["date_from"]), day: @window_days)

    if DateTime.before?(window_end, DateTime.utc_now()) do
      %{
        "date_from" => args["date_from"],
        "date_to" => DateTime.to_iso8601(window_end),
        "subject_type" => subject_type(args)
      }
    else
      %{"date_from" => args["date_from"], "subject_type" => subject_type(args)}
    end
  end

  defp poll_export(%{"reference_number" => reference_number} = args, scope, job) do
    session = SessionWorker.get_access_token!(scope.tenant)

    case ApiClient.get_export_status(session, reference_number) do
      {:ok, package} ->
        process_downloaded_package(package, args, scope, job)

      :pending ->
        handle_pending_poll(job)

      {:error, :expired} ->
        handle_expired_export(args, scope)

      {:error, _reason} = error ->
        error
    end
  end

  # A snooze does not use up an attempt; Oban counts snoozes in the job's meta.
  defp handle_pending_poll(job) do
    snooze_count = Map.get(job.meta, "snoozed", 0)

    if snooze_count >= @max_snooze_count do
      {:error, :export_not_ready_in_time}
    else
      {:snooze, @snooze_seconds}
    end
  end

  # The count travels in the args, because every new export is polled by a new job.
  defp handle_expired_export(args, scope) do
    expired_exports = Map.get(args, "expired_exports", 0) + 1

    if expired_exports > @max_expired_exports do
      {:error, :export_keeps_expiring}
    else
      Logger.warning("KSeF export expired, re-initiating from #{args["date_from"]}")

      # Re-initiate the export for the same window instead of retrying the expired reference.
      %{
        "date_from" => args["date_from"],
        "organization_id" => scope.tenant,
        "subject_type" => subject_type(args),
        "expired_exports" => expired_exports
      }
      |> Map.merge(Map.take(args, ["date_to"]))
      |> initiate_export(scope.tenant)
    end
  end

  # Jobs queued before sales invoice imports carry no subject type and fetch cost invoices.
  defp subject_type(args), do: Map.get(args, "subject_type", "Subject2")

  defp perform_initiate_export(export, encryption_data, organization_id) do
    date_range = %{
      "dateType" => "PermanentStorage",
      "from" => export["date_from"],
      "restrictToPermanentStorageHwmDate" => true
    }

    date_range =
      if export["date_to"], do: Map.put(date_range, "to", export["date_to"]), else: date_range

    filters = %{"subjectType" => export["subject_type"], "dateRange" => date_range}

    with {:ok, encrypted_key} <- Encryption.encrypt_symmetric_key(encryption_data.key) do
      encryption_data = %{
        "encryptedSymmetricKey" => Base.encode64(encrypted_key),
        "initializationVector" => Base.encode64(encryption_data.iv)
      }

      session = SessionWorker.get_access_token!(organization_id)
      ApiClient.initiate_invoice_export(session, filters, encryption_data)
    end
  end

  defp process_downloaded_package(%{"parts" => []} = package, args, scope, job) do
    Logger.info("KSeF export completed with no invoices to download")

    stamp_job_meta(job, %{
      total_in_package: 0,
      created: 0,
      skipped_duplicate: 0,
      is_truncated: false
    })

    schedule_following_fetch(package, args, scope.tenant)

    :ok
  end

  defp process_downloaded_package(package, args, scope, job) do
    encryption_key = export_key!(args)
    encryption_iv = Base.decode64!(args["encryption_iv"])

    files =
      package["parts"]
      |> download_and_decrypt_parts!(encryption_key, encryption_iv)
      |> IO.iodata_to_binary()
      |> unzip_package!()

    metadata =
      Enum.find_value(files, fn
        {"_metadata.json", metadata} -> metadata
        {_name, _content} -> nil
      end)

    invoices = Enum.filter(files, fn {name, _} -> String.ends_with?(name, ".xml") end)
    is_truncated = package["isTruncated"] == true

    case subject_type(args) do
      "Subject2" ->
        cost_package = read_cost_package(metadata, invoices, scope)

        # Scheduled BEFORE saving, so a worker killed while saving keeps the continuation, and AFTER
        # recording, so the next pages cannot move the start of later fetches past an unsaved invoice.
        record_unsaved(cost_package, scope)
        schedule_following_fetch(package, args, scope.tenant)
        save_cost_invoices(cost_package, scope, job, is_truncated)

      "Subject1" ->
        summary =
          SalesInvoiceImport.import_package(parse_metadata_json(metadata), invoices, scope)

        {newly_skipped, summary} = Map.pop!(summary, :newly_skipped)
        stamp_job_meta(job, Map.put(summary, :is_truncated, is_truncated))

        # Scheduled AFTER this page is saved, so corrections on the next page find their originals.
        # A job that fails before this point is retried and schedules it then.
        schedule_following_fetch(package, args, scope.tenant)

        case newly_skipped do
          [] -> :ok
          skipped -> {:error, %SalesInvoiceImport.SkippedInvoicesError{skipped: skipped}}
        end
    end
  end

  defp export_key!(%{"export_key" => export_key}), do: export_key |> Base.decode64!() |> Firmowid.Vault.decrypt!()

  # Poll jobs queued before the export key was encrypted carry it in plain text.
  defp export_key!(%{"encryption_key" => export_key}), do: Base.decode64!(export_key)

  # KSeF's incremental sync: a truncated package continues inside its window from its last
  # invoice. A bounded window that completed before the present continues from its permanent
  # storage HWM, up to which the export actually reached, and computes its next end afresh.
  # An export without an end is the ongoing window, so nothing follows it.
  defp schedule_following_fetch(package, args, organization_id) do
    cond do
      package["isTruncated"] ->
        {:ok, _job} =
          schedule_next_fetch(
            Map.take(args, ["date_to"]),
            package["lastPermanentStorageDate"],
            args,
            organization_id
          )

      args["date_to"] ->
        {:ok, _job} =
          schedule_next_fetch(%{}, package["permanentStorageHwmDate"], args, organization_id)

      true ->
        :ok
    end
  end

  defp download_and_decrypt_parts!(parts, key, iv) do
    parts
    |> Enum.map(fn part ->
      expiration_date = parse_datetime!(part["expirationDate"])

      if DateTime.before?(expiration_date, DateTime.utc_now()) do
        raise RuntimeError,
              "Package part #{part["ordinalNumber"]} has expired on #{expiration_date}"
      end

      part
    end)
    |> Enum.sort_by(& &1["ordinalNumber"])
    |> Task.async_stream(
      fn part ->
        part
        |> download_part()
        |> Encryption.decrypt_aes256_cbc(key, iv)
        |> validate_part_checksum!(part)
      end,
      timeout: to_timeout(minute: 5)
    )
    |> Stream.map(fn
      {:ok, body} ->
        body

      {:exit, reason} ->
        raise RuntimeError,
              "Failed to download package part: error_kind=#{ErrorKind.classify(reason)}"
    end)
    |> Enum.to_list()
  end

  # sobelow_skip ["DOS.Zip"]
  # KSeF builds this archive from the organization's invoices; we decrypt it with
  # our key and check KSeF's part hashes, so nobody can swap it in transit. Its
  # unpacked size is not bounded here: KSeF caps exports at 1 GB of compressed
  # invoices (_metadata.json excluded), and the whole package already sits in
  # memory before unzipping.
  defp unzip_package!(zip_binary) when is_binary(zip_binary) do
    case :zip.unzip(zip_binary, [:memory]) do
      {:ok, files} ->
        Enum.map(files, fn {filename, content} -> {to_string(filename), content} end)

      {:error, reason} ->
        raise RuntimeError,
              "Failed to unzip KSeF package: error_kind=#{ErrorKind.classify(reason)}"
    end
  end

  defp download_part(part) do
    method = download_method(part["method"])
    request_options = Application.get_env(:firmowid, :ksef, [])[:request_options] || []

    checksum =
      part["encryptedPartHash"]
      |> Base.decode64!()
      |> Base.encode16(case: :lower)

    [
      url: part["url"],
      method: method,
      checksum: "sha256:#{checksum}",
      http_errors: :raise,
      retry: :transient
    ]
    |> Req.request!(request_options)
    |> Map.fetch!(:body)
  end

  defp download_method("GET"), do: :get
  defp download_method("POST"), do: :post

  defp validate_part_checksum!(data, part) do
    checksum = :crypto.hash(:sha256, data)
    part_hash = Base.decode64!(part["partHash"])

    if checksum == part_hash do
      data
    else
      raise RuntimeError, "Checksum mismatch for downloaded part #{part["ordinalNumber"]}"
    end
  end

  defp read_cost_package(metadata_json, invoice_files, scope) do
    metadata_by_ksef_number = parse_metadata_json(metadata_json)

    ksef_numbers = Map.keys(metadata_by_ksef_number)

    Logger.info("KSeF export metadata loaded: invoice_count=#{length(ksef_numbers)}")

    existing_invoices =
      CostInvoice
      |> Ash.Query.filter(ksef_number in ^ksef_numbers)
      |> Ash.Query.select([:ksef_number])
      |> then(&CostInvoice.list!(scope: scope, query: &1))
      |> MapSet.new(& &1.ksef_number)

    invoice_entries =
      Enum.map(invoice_files, fn {filename, xml} ->
        {String.replace_suffix(filename, ".xml", ""), xml}
      end)

    # A fetch starts at the latest imported invoice's storage date (a continuation at the previous
    # package's lastPermanentStorageDate), and the range includes that moment, so the latest invoice
    # comes back; finding it already imported is expected.
    {new_invoices, already_imported_invoices} =
      Enum.split_with(invoice_entries, fn {ksef_number, _xml_content} ->
        not MapSet.member?(existing_invoices, ksef_number)
      end)

    Logger.info(
      "KSeF invoices in package: new_count=#{length(new_invoices)} " <>
        "already_imported_count=#{length(already_imported_invoices)}"
    )

    %{
      metadata_by_ksef_number: metadata_by_ksef_number,
      invoice_entries: invoice_entries,
      new_invoices: new_invoices
    }
  end

  defp save_cost_invoices(cost_package, scope, job, is_truncated) do
    %{
      metadata_by_ksef_number: metadata_by_ksef_number,
      invoice_entries: invoice_entries,
      new_invoices: new_invoices
    } = cost_package

    results =
      Enum.map(new_invoices, fn {ksef_number, xml_content} ->
        metadata = Map.fetch!(metadata_by_ksef_number, ksef_number)

        case create_cost_invoice_from_xml(ksef_number, xml_content, metadata, scope) do
          :ok ->
            :ok

          {:error, %{reason: reason}} = error ->
            report_invoice_failure(reason, scope.tenant)
            record_skipped(ksef_number, metadata, reason, scope)
            error
        end
      end)

    failed_invoices =
      for {{ksef_number, _xml_content}, {:error, %{reason: reason}}} <-
            Enum.zip(new_invoices, results),
          do: %{ksef_number: ksef_number, reason: reason}

    failed_numbers = Enum.map(failed_invoices, & &1.ksef_number)
    saved_numbers = Enum.map(invoice_entries, &elem(&1, 0)) -- failed_numbers
    clear_skipped(saved_numbers, scope)

    created_count = Enum.count(results, &(&1 == :ok))

    summary = %{
      total_in_package: length(invoice_entries),
      created: created_count,
      skipped_duplicate: length(invoice_entries) - length(new_invoices),
      failed: length(failed_invoices),
      failed_invoices: failed_invoices,
      newest_failed: newest_failed?(failed_numbers, saved_numbers, metadata_by_ksef_number),
      is_truncated: is_truncated
    }

    stamp_job_meta(job, summary)

    if failed_invoices == [] do
      :ok
    else
      error_kinds = for {:error, failure} <- results, uniq: true, do: failure.error_kind
      {:error, %UnsavedInvoicesError{count: length(failed_invoices), error_kinds: error_kinds}}
    end
  end

  # Read by `Ksef.last_cost_fetch_at/2`: such a fetch did not reach the newest invoices.
  defp newest_failed?([], _saved_numbers, _metadata), do: false
  defp newest_failed?(_failed_numbers, [], _metadata), do: true

  defp newest_failed?(failed_numbers, saved_numbers, metadata) do
    newest = fn ksef_numbers ->
      ksef_numbers
      |> Enum.map(&parse_datetime!(metadata[&1]["permanentStorageDate"]))
      |> Enum.max(DateTime)
    end

    DateTime.after?(newest.(failed_numbers), newest.(saved_numbers))
  end

  # An invoice recorded earlier keeps its reason, which says more than that it is not saved yet.
  defp record_unsaved(cost_package, scope) do
    cost_package.new_invoices
    |> Enum.map(fn {ksef_number, _xml_content} ->
      skipped_attrs(
        ksef_number,
        Map.fetch!(cost_package.metadata_by_ksef_number, ksef_number),
        "Not saved yet: a fetch stopped before it finished with this invoice"
      )
    end)
    |> Invoicing.record_skipped_ksef_cost_invoice!(
      scope: scope,
      bulk_options: [upsert_fields: [:ksef_permanent_storage_date], notify?: false]
    )
  end

  defp record_skipped(ksef_number, metadata, reason, scope) do
    ksef_number
    |> skipped_attrs(metadata, reason)
    |> Invoicing.record_skipped_ksef_cost_invoice!(scope: scope)
  end

  defp skipped_attrs(ksef_number, metadata, reason) do
    stored_at = parse_datetime!(metadata["permanentStorageDate"])

    %{
      ksef_number: ksef_number,
      reason: reason,
      ksef_permanent_storage_date: DateTime.to_naive(stored_at)
    }
  end

  # The records of the invoices that are saved now, by this job or an earlier one that crashed.
  defp clear_skipped(ksef_numbers, scope) do
    SkippedKsefCostInvoice
    |> Ash.Query.filter(ksef_number in ^ksef_numbers)
    |> SkippedKsefCostInvoice.destroy!(scope: scope)
  end

  defp stamp_job_meta(job, summary) do
    Logger.info(
      "KSeF invoice package processed",
      summary
      |> Map.take([
        :total_in_package,
        :created,
        :skipped_known,
        :skipped_unsupported,
        :skipped_duplicate,
        :failed,
        :is_truncated
      ])
      |> Map.to_list()
    )

    # The stored meta has string keys; with atom ones beside them a retry would keep the old values.
    summary = Map.new(summary, fn {key, value} -> {to_string(key), value} end)

    Oban.update_job(job.id, fn job ->
      %{meta: Map.merge(job.meta, summary)}
    end)
  end

  # The reason is already a message with the stage and error kind.
  defp report_invoice_failure(reason, organization_id) do
    Logger.error("KSeF invoice processing failed: organization_id=#{organization_id} #{reason}")
  end

  defp parse_metadata_json(metadata_json) do
    metadata_json
    |> Jason.decode!()
    |> Map.fetch!("invoices")
    |> Map.new(fn invoice -> {invoice["ksefNumber"], invoice} end)
  end

  defp create_cost_invoice_from_xml(ksef_number, xml_content, ksef_metadata, scope) do
    with {:ok, attrs} <- InvoiceParser.parse(xml_content),
         attrs =
           enrich_cost_invoice_with_metadata(attrs, ksef_number, ksef_metadata, scope.tenant),
         {:ok, path} <- write_to_temp_file(xml_content, "#{ksef_number}.xml") do
      path
      |> Blobs.create_blob("application/xml", "#{ksef_number}.xml", scope: scope)
      |> handle_blob_upload_result(ksef_number, attrs, scope, path)
    else
      {:error, reason} ->
        save_failure(:parse, ErrorKind.classify(reason))
    end
  end

  # `error_kind` goes to Sentry; `reason` to the log, the job meta and the skipped invoice's record.
  defp save_failure(stage, error_kind) do
    {:error,
     %{
       error_kind: "#{stage}:#{error_kind}",
       reason: "Failed to save cost invoice from XML: stage=#{stage} error_kind=#{error_kind}"
     }}
  end

  defp enrich_cost_invoice_with_metadata(attrs, ksef_number, ksef_metadata, organization_id) do
    attrs
    |> Map.update!(:amount, &Money.negate!/1)
    |> Map.put(:ksef_number, ksef_number)
    |> Map.put(
      :ksef_permanent_storage_date,
      parse_datetime!(ksef_metadata["permanentStorageDate"])
    )
    |> Map.put(:ksef_downloaded_at, DateTime.utc_now())
    |> Map.put(:organization_id, organization_id)
  end

  # sobelow_skip ["Traversal.FileModule"]
  # Path comes from Briefly.create/1 (OS-managed temp directory), not user input.
  defp write_to_temp_file(binary, original_filename) do
    extension = Path.extname(original_filename)

    with {:ok, path} <- Briefly.create(extname: extension),
         :ok <- File.write(path, binary) do
      {:ok, path}
    else
      {:error, reason} -> {:error, {:file_write_failed, reason}}
    end
  end

  defp schedule_poll_job(reference_number, encryption_data, organization_id, export) do
    %{
      "action" => "poll_export",
      "organization_id" => organization_id,
      "subject_type" => export["subject_type"],
      "reference_number" => reference_number,
      "export_key" => encryption_data.key |> Firmowid.Vault.encrypt!() |> Base.encode64(),
      "encryption_iv" => Base.encode64(encryption_data.iv),
      "date_from" => export["date_from"]
    }
    |> Map.merge(Map.take(export, ["date_to", "expired_exports"]))
    |> new(schedule_in: 15)
    |> Firmowid.Oban.insert(skip_organization_id: true)
  end

  # One continuation per export page: a retry of the page finds it already queued or done.
  # The window keys are kept only when the next export continues the same window.
  defp schedule_next_fetch(window, date_from, args, organization_id) do
    Logger.info("Scheduling next KSeF fetch starting from #{date_from}")

    %{
      "action" => "initiate_export",
      "organization_id" => organization_id,
      "subject_type" => subject_type(args),
      "date_from" => date_from,
      "continues" => args["reference_number"]
    }
    |> Map.merge(window)
    |> new(unique: [keys: [:continues], period: :infinity, states: :all])
    |> Firmowid.Oban.insert(skip_organization_id: true)
  end

  defp handle_blob_upload_result({:ok, blob}, _ksef_number, attrs, _scope, _path) do
    create_cost_invoice_for_blob(blob, attrs)
  end

  defp handle_blob_upload_result({:error, error}, ksef_number, attrs, scope, path)
       when is_struct(error, Invalid) or is_struct(error, Ecto.Changeset) do
    if blob_checksum_conflict?(error) do
      handle_duplicate_blob(ksef_number, attrs, scope, path)
    else
      save_failure(:upload, ErrorKind.classify(error))
    end
  end

  defp handle_blob_upload_result({:error, reason}, _ksef_number, _attrs, _scope, _path) do
    save_failure(:upload, ErrorKind.classify(reason))
  end

  defp handle_duplicate_blob(ksef_number, attrs, scope, path) do
    checksum = compute_checksum(path)

    case Blobs.find_blob_with_cost_invoice(checksum, scope: scope) do
      {:ok, _blob, %CostInvoice{ksef_number: existing_ksef_number}}
      when existing_ksef_number == ksef_number ->
        Logger.info("KSeF invoice already has a cost invoice, skipping")
        :ok

      {:ok, _blob, %CostInvoice{} = existing_invoice} ->
        Logger.error("KSeF invoice has the file of another cost invoice: existing_invoice_id=#{existing_invoice.id}")

        save_failure(:upload, "checksum_collision")

      {:ok, blob, nil} ->
        Logger.info("Found orphan KSeF blob, creating cost invoice")
        create_cost_invoice_for_blob(blob, attrs)

      {:error, :not_found} ->
        save_failure(:upload, "duplicate_blob_not_found")
    end
  end

  defp create_cost_invoice_for_blob(blob, attrs) do
    Logger.info("Creating cost invoice from KSeF XML")

    case attrs |> Map.put(:blob_id, blob.id) |> Invoicing.create_cost_invoice_from_ksef() do
      {:ok, _cost_invoice} ->
        :ok

      {:error, reason} ->
        save_failure(:create, ErrorKind.classify(reason))
    end
  end

  # Every error must be the conflict: a duplicate whose S3 cleanup failed carries
  # the cleanup failure next to the checksum error, and `Enum.any?` would drop it
  # by treating the whole result as a plain duplicate.
  defp blob_checksum_conflict?(%Invalid{errors: errors}) when is_list(errors) do
    errors != [] and
      Enum.all?(errors, fn
        %Ash.Error.Changes.InvalidAttribute{
          field: :blob_checksum,
          message: "has already been taken"
        } ->
          true

        _ ->
          false
      end)
  end

  defp blob_checksum_conflict?(%Ecto.Changeset{errors: errors}) do
    Keyword.has_key?(errors, :blob_checksum)
  end

  defp blob_checksum_conflict?(_), do: false

  # sobelow_skip ["Traversal.FileModule"]
  # path comes from Briefly.create/1 (OS-managed temp directory), not user input.
  defp compute_checksum(upload_path) do
    upload_path
    |> Path.expand()
    |> File.stream!(64 * 1024)
    |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
    |> :crypto.hash_final()
    |> Base.encode16()
    |> String.downcase()
  end
end
