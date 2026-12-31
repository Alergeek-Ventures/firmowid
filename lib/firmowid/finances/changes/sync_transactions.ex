defmodule Firmowid.Finances.Changes.SyncTransactions do
  @moduledoc """
  Ash.Resource.Change that syncs transactions from GoCardless.

  1. Fetches transactions via `ApiClient` (with automatic token refresh)
  2. Parses them using `TransactionParser`
  3. Upserts the booked ones via `Ash.bulk_create` to the Transaction resource
  4. Replaces the account's transfers the bank has not booked yet (`ExpectedTransaction.PendingAtBank`)

  ## Requisition Expiration Detection

  When GoCardless returns `:expired_eua`, or no longer finds the account and its
  requisition at all, this change cancels the sync and
  expires the parent requisition after the sync transaction rolls back,
  so expiration persists without recording a successful sync. Sync must run
  outside an existing transaction so the expiration can commit independently.

  A connection that ends before the owner's consent does is reported to Sentry: Oban's
  integration skips cancelled jobs, and the bank or GoCardless may be failing for others too.
  A consent that ended on time is not, since the owner sees it in the inbox and renews it.

  ## Daily limit

  Banks let an account be fetched only a few times a day. The change stores on the account
  until when GoCardless refuses the next fetch. A sync above the limit is not a failure: its
  job waits for that moment and runs again.
  """
  use Ash.Resource.Change

  import Ash.Expr

  alias AshOban.Errors.CancelJob
  alias AshOban.Errors.SnoozeJob
  alias Firmowid.Degradation
  alias Firmowid.ErrorKind
  alias Firmowid.Events
  alias Firmowid.Finances
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Finances.DuplicateTransactionMatcher
  alias Firmowid.Finances.ExpectedTransaction.PendingAtBank
  alias Firmowid.Finances.GoCardless.ApiClient
  alias Firmowid.Finances.GoCardless.TransactionParser
  alias Firmowid.Finances.Requisition
  alias Firmowid.Finances.Transaction
  alias Firmowid.Finances.TransactionDirection
  alias Firmowid.Scope
  alias Firmowid.Sentry
  alias Firmowid.SystemActor

  require Logger

  @sync_replay_buffer_days 7
  @sync_replay_min_days 14
  @sync_replay_max_days 90
  @sync_candidate_date_tolerance_days 1
  @impl true
  def change(changeset, _opts, _context) do
    sync_started_at = DateTime.utc_now()

    changeset
    |> Ash.Changeset.before_transaction(fn changeset ->
      if Ash.DataLayer.in_transaction?(changeset.resource) do
        Ash.Changeset.add_error(changeset, "Bank sync must run outside an existing transaction")
      else
        changeset
      end
    end)
    |> Ash.Changeset.after_action(fn changeset, bank_account ->
      case perform_sync(bank_account, build_sync_scope(bank_account), sync_started_at) do
        {:ok, _} ->
          {:ok, bank_account}

        {:error, %oban_return{} = reason} when oban_return in [CancelJob, SnoozeJob] ->
          {:error, reason}

        {:error, reason} ->
          {:error, Ash.Changeset.add_error(changeset, "sync failed: #{ErrorKind.classify(reason)}")}
      end
    end)
    |> Ash.Changeset.after_transaction(&after_sync_transaction/2)
  end

  defp after_sync_transaction(changeset, {:error, error} = result) do
    case AshOban.check_for_oban_return(error) do
      {:cancel, :bank_connection_expired} ->
        bank_account = changeset.data

        with :ok <- expire_parent_requisition(bank_account, build_sync_scope(bank_account)) do
          result
        end

      {:snooze, seconds} ->
        bank_account = changeset.data
        limited_until = DateTime.shift(DateTime.utc_now(:second), second: seconds)

        with {:ok, _bank_account} <-
               record_sync_limit(bank_account, limited_until, build_sync_scope(bank_account)) do
          result
        end

      _ ->
        result
    end
  end

  defp after_sync_transaction(_changeset, result), do: result

  defp record_sync_limit(bank_account, nil, _scope), do: {:ok, bank_account}

  defp record_sync_limit(bank_account, limited_until, scope) do
    Finances.record_bank_account_sync_limit(bank_account, limited_until, scope: scope)
  end

  defp perform_sync(bank_account, scope, sync_started_at) do
    with {:ok, previous_successful_sync_at} <-
           previous_successful_sync_at(bank_account, scope, sync_started_at),
         {:ok, %{booked: booked, pending: pending, limited_until: limited_until}} <-
           fetch_transactions(bank_account),
         :ok <- upsert_transactions(booked, bank_account, previous_successful_sync_at, scope),
         :ok <- replace_pending(pending, booked, bank_account, scope) do
      record_sync_limit(bank_account, limited_until, scope)
    else
      {:error, {:rate_limited, limited_until}} ->
        snooze_for = limited_until |> DateTime.diff(DateTime.utc_now(:second)) |> max(1)
        {:error, SnoozeJob.exception(snooze_for: snooze_for)}

      {:error, :expired_eua} ->
        {:error, CancelJob.exception(reason: :bank_connection_expired)}

      {:error, :not_found} = error ->
        requisition = fetch_remote(bank_account.requisition_id, &ApiClient.get_requisition/1)
        log_missing_account(bank_account, requisition)
        missing_account_result(requisition, error)

      error ->
        error
    end
  end

  # GoCardless no longer knows the whole connection, so no retry can bring the account
  # back: the connection ends as an expired one does and the owner connects the bank again.
  defp missing_account_result({:error, :not_found}, _error),
    do: {:error, CancelJob.exception(reason: :bank_connection_expired)}

  defp missing_account_result(_requisition, error), do: error

  # GoCardless answers 404 for the transactions of an account it no longer knows, without
  # saying why. The remote requisition and account show whether the connection was removed,
  # the account dropped from it, or the account itself is in an error state.
  defp log_missing_account(bank_account, requisition) do
    account = fetch_remote(bank_account.gocardless_id, &ApiClient.get_account_status/1)

    Logger.warning(
      "GoCardless account not found during sync for bank account #{bank_account.id}: " <>
        "requisition_status=#{remote_status(requisition)} " <>
        "account_listed=#{account_listed?(requisition, bank_account.gocardless_id)} " <>
        "account_status=#{remote_status(account)}"
    )
  end

  defp fetch_remote(nil, _fetch), do: {:error, :missing_id}
  defp fetch_remote(id, fetch), do: ApiClient.with_token_refresh(fn -> fetch.(id) end)

  defp remote_status({:ok, %{"status" => status}}), do: status
  defp remote_status({:error, reason}), do: ErrorKind.classify(reason)

  defp account_listed?({:ok, %{"accounts" => accounts}}, account_id), do: account_id in accounts
  defp account_listed?(_requisition, _account_id), do: :unknown

  defp fetch_transactions(bank_account) do
    ApiClient.with_token_refresh(fn ->
      ApiClient.get_transactions_for_account(bank_account.gocardless_id)
    end)
  end

  defp expire_parent_requisition(bank_account, scope) do
    case bank_account.requisition_id do
      nil ->
        Logger.warning("Cannot expire missing requisition during sync for bank account #{bank_account.id}")

        :ok

      requisition_id ->
        requisition_id
        |> fetch_parent_requisition(scope)
        |> expire_parent_requisition_record(requisition_id, scope)
    end
  end

  defp fetch_parent_requisition(requisition_id, scope) do
    Finances.get_requisition(requisition_id,
      actor: scope.actor,
      tenant: scope.tenant,
      not_found_error?: false
    )
  end

  defp expire_parent_requisition_record({:ok, nil}, requisition_id, _scope) do
    Logger.warning("Cannot expire missing requisition #{requisition_id} during sync")
    :ok
  end

  defp expire_parent_requisition_record({:ok, %Requisition{status: :expired}}, _requisition_id, _scope) do
    :ok
  end

  defp expire_parent_requisition_record({:ok, requisition}, requisition_id, scope) do
    case Requisition.expire(requisition, actor: scope.actor, tenant: scope.tenant) do
      {:ok, _} ->
        Logger.info("Expired requisition #{requisition_id} during sync")
        report_early_expiration(requisition)

      {:error, reason} ->
        Logger.warning(
          "Could not expire requisition #{requisition_id} during sync: error_kind=#{ErrorKind.classify(reason)}"
        )

        {:error, reason}
    end
  end

  defp expire_parent_requisition_record({:error, reason}, requisition_id, _scope) do
    if not_found_error?(reason) do
      Logger.warning("Cannot expire missing requisition #{requisition_id} during sync")
      :ok
    else
      Logger.warning("Could not load requisition #{requisition_id} during sync: error_kind=#{ErrorKind.classify(reason)}")

      {:error, reason}
    end
  end

  # Without a date nobody knows whether the consent ended on time.
  defp report_early_expiration(%Requisition{access_expires_at: nil}), do: :ok

  defp report_early_expiration(%Requisition{} = requisition) do
    if DateTime.before?(DateTime.utc_now(), requisition.access_expires_at) do
      Degradation.report(:connection_ended_before_consent, :bank_sync,
        tags: %{
          oban_worker: inspect(BankAccount.Worker.SyncTransactions),
          organization_id: requisition.organization_id
        }
      )
    else
      :ok
    end
  end

  defp not_found_error?(%Ash.Error.Invalid{errors: errors}) do
    Enum.any?(errors, &match?(%Ash.Error.Query.NotFound{}, &1))
  end

  defp not_found_error?(_reason), do: false

  defp replace_pending(pending, booked, bank_account, scope) do
    %{transactions: transfers, errors: parse_errors} =
      pending
      |> PendingAtBank.without_booked(booked, bank_account)
      |> TransactionParser.parse_all(bank_account)

    report_parse_errors(parse_errors, bank_account)

    PendingAtBank.replace(transfers, bank_account, scope)
  end

  defp upsert_transactions(booked_transactions, bank_account, previous_successful_sync_at, scope) do
    %{transactions: parsed_transactions, errors: parse_errors} =
      TransactionParser.parse_all(booked_transactions, bank_account)

    report_parse_errors(parse_errors, bank_account)

    transactions =
      parsed_transactions
      |> Enum.map(&Map.put(&1, :bank_account_id, bank_account.id))
      |> filter_transactions_for_replay(bank_account, previous_successful_sync_at)
      |> dedupe_against_existing_transactions(bank_account, scope)
      |> dedupe_final_upsert_batch(bank_account)

    cond do
      transactions == [] and parse_errors == [] ->
        Logger.debug("No transactions returned for bank account #{bank_account.id}")
        :ok

      transactions == [] ->
        Logger.error(
          "All fetched transactions failed to parse for bank account #{bank_account.id}; " <>
            "skipped #{length(parse_errors)} invalid transactions"
        )

        {:error, {:all_transactions_invalid, length(parse_errors)}}

      true ->
        with :ok <- do_upsert_transactions(transactions, bank_account, scope) do
          report_duplicate_transaction_ids(transactions, bank_account, scope)
        end
    end
  end

  defp do_upsert_transactions(transactions, bank_account, scope) do
    result =
      Finances.upsert_transaction_from_sync(
        transactions,
        scope: scope,
        bulk_options: [
          return_errors?: true,
          stop_on_error?: false,
          batch_size: 100,
          notify?: true
        ]
      )

    case result do
      %{status: :success} ->
        Logger.debug("Synced transactions for bank account #{bank_account.id}")
        :ok

      %{status: :partial_success, errors: errors} ->
        Logger.warning(
          "Partial sync for bank account #{bank_account.id}: " <>
            "#{length(errors)} errors error_kinds=#{inspect(error_kinds(errors))}"
        )

        report_upsert_errors(errors, bank_account)
        :ok

      %{status: :error, errors: errors} ->
        Logger.error(
          "Failed to sync transactions for bank account #{bank_account.id}: " <>
            "stage=upsert errors=#{length(errors)} error_kinds=#{inspect(error_kinds(errors))}"
        )

        report_upsert_errors(errors, bank_account)
        {:error, :upsert_failed}
    end
  end

  defp report_parse_errors([], _bank_account), do: :ok

  defp report_parse_errors(errors, bank_account) do
    Enum.each(errors, &report_parse_error(&1, bank_account))
  end

  defp report_parse_error(error, bank_account) do
    Logger.warning(
      "Skipping GoCardless transaction for bank account #{bank_account.id}: " <>
        "stage=parse error_kind=#{ErrorKind.classify(error)}"
    )

    error_kind = ErrorKind.classify(error)

    Sentry.capture_exception(
      RuntimeError.exception("Transaction parse failed during GoCardless sync"),
      tags: %{
        source: "gocardless_transaction_sync",
        stage: "parse",
        error_kind: error_kind
      },
      extra: %{
        bank_account_id: bank_account.id,
        organization_id: bank_account.organization_id,
        requisition_id: bank_account.requisition_id,
        error_kind: error_kind
      }
    )
  end

  defp report_upsert_errors(errors, bank_account) do
    Logger.error(
      "Transaction upsert errors for bank account #{bank_account.id}: " <>
        "stage=upsert errors=#{length(errors)} error_kinds=#{inspect(error_kinds(errors))}"
    )

    Sentry.capture_exception(
      RuntimeError.exception("Transaction upsert failed during GoCardless sync"),
      tags: %{
        source: "gocardless_transaction_sync",
        stage: "upsert"
      },
      extra: %{
        bank_account_id: bank_account.id,
        organization_id: bank_account.organization_id,
        requisition_id: bank_account.requisition_id,
        error_count: length(errors),
        error_kinds: error_kinds(errors)
      }
    )
  end

  # The dedupe maps a re-sent booking onto its stored row. Two rows with one bank transaction_id
  # mean a re-sent booking got past it. Only ids from this batch are checked: a new duplicate
  # always carries one, and the whole account would be too much to scan on every sync.
  defp report_duplicate_transaction_ids(transactions, bank_account, scope) do
    transaction_ids =
      for %{transaction_id: transaction_id} <- transactions,
          is_binary(transaction_id) and String.trim(transaction_id) != "",
          uniq: true,
          do: transaction_id

    if transaction_ids != [] and
         DuplicateTransactionMatcher.transaction_id_identifies_booking?(bank_account.institution_id) do
      query =
        Transaction
        |> Ash.Query.filter(expr(bank_account_id == ^bank_account.id and transaction_id in ^transaction_ids))
        |> Ash.Query.select([:id, :transaction_id])

      duplicate_record_ids =
        %{}
        |> Transaction.list!(query: query, scope: scope)
        |> Enum.group_by(& &1.transaction_id, & &1.id)
        |> Enum.flat_map(fn
          {_transaction_id, [_, _ | _] = ids} -> Enum.sort(ids)
          {_transaction_id, _single_id} -> []
        end)

      if duplicate_record_ids != [] do
        report_duplicate_transaction_records(duplicate_record_ids, bank_account)
      end
    end

    :ok
  end

  defp report_duplicate_transaction_records(record_ids, bank_account) do
    Logger.error(
      "Transactions sharing a bank transaction_id for bank account #{bank_account.id}: " <>
        "stage=duplicate_check transaction_record_ids=#{inspect(record_ids)}"
    )

    Sentry.capture_exception(
      RuntimeError.exception("Duplicate bank transaction_id after GoCardless sync"),
      tags: %{
        source: "gocardless_transaction_sync",
        stage: "duplicate_check"
      },
      extra: %{
        bank_account_id: bank_account.id,
        transaction_record_ids: record_ids
      }
    )
  end

  defp error_kinds(errors), do: errors |> Enum.map(&ErrorKind.classify/1) |> Enum.uniq()

  defp build_sync_scope(bank_account) do
    %Scope{
      actor: %SystemActor{org_id: bank_account.organization_id, role: :bank_sync},
      tenant: bank_account.organization_id
    }
  end

  defp previous_successful_sync_at(bank_account, scope, sync_started_at) do
    Events.last_successful_sync_at(bank_account, scope: scope, before: sync_started_at)
  end

  defp filter_transactions_for_replay(transactions, _bank_account, nil), do: transactions

  defp filter_transactions_for_replay(transactions, bank_account, previous_successful_sync_at) do
    lookback_days = replay_lookback_days(previous_successful_sync_at)
    cutoff_date = Date.add(Date.utc_today(), -lookback_days)

    {kept, skipped} =
      Enum.split_with(transactions, fn transaction ->
        keep_for_replay?(transaction, cutoff_date)
      end)

    if skipped != [] do
      Logger.info(
        "Filtered #{length(skipped)} replayed transactions older than #{cutoff_date} " <>
          "for bank account #{bank_account.id} using #{lookback_days}-day window"
      )
    end

    kept
  end

  defp replay_lookback_days(latest_successful_sync_at) do
    latest_successful_sync_at
    |> DateTime.to_date()
    |> Date.diff(Date.utc_today())
    |> Kernel.*(-1)
    |> Kernel.+(@sync_replay_buffer_days)
    |> max(@sync_replay_min_days)
    |> min(@sync_replay_max_days)
  end

  defp keep_for_replay?(transaction, cutoff_date) do
    case DuplicateTransactionMatcher.replay_reference_date(transaction) do
      nil -> true
      reference_date -> Date.compare(reference_date, cutoff_date) != :lt
    end
  end

  defp dedupe_against_existing_transactions([], _bank_account, _scope), do: []

  defp dedupe_against_existing_transactions(transactions, bank_account, scope) do
    snapshot_ids = MapSet.new(transactions, & &1.internal_transaction_id)

    existing_transactions =
      load_existing_transactions_for_dedupe(bank_account, transactions, scope)

    existing_ids = MapSet.new(existing_transactions, & &1.internal_transaction_id)

    new_transactions =
      Enum.reject(transactions, &MapSet.member?(existing_ids, &1.internal_transaction_id))

    # A stored row whose internal id is still in the snapshot is a separate booking, never a
    # candidate: this keeps two real identical payments apart.
    candidates =
      Enum.reject(
        existing_transactions,
        &MapSet.member?(snapshot_ids, &1.internal_transaction_id)
      )

    transaction_id_matches = match_by_transaction_id(new_transactions, candidates, bank_account)
    claimed_ids = MapSet.new(Map.values(transaction_id_matches), & &1.id)
    unclaimed = Enum.reject(existing_transactions, &MapSet.member?(claimed_ids, &1.id))

    connected_account_iban = bank_account.iban

    dedupe = %{
      bank_account: bank_account,
      snapshot_ids: snapshot_ids,
      existing_by_amount: Enum.group_by(unclaimed, &amount_key/1),
      candidate_map:
        unclaimed
        |> Enum.reject(&MapSet.member?(snapshot_ids, &1.internal_transaction_id))
        |> build_candidate_transaction_buckets(connected_account_iban),
      matcher_opts: [
        institution_id: bank_account.institution_id,
        external_counterparty_only?: true,
        connected_account_iban: connected_account_iban
      ]
    }

    Enum.map(transactions, fn transaction ->
      cond do
        MapSet.member?(existing_ids, transaction.internal_transaction_id) ->
          transaction

        Map.has_key?(transaction_id_matches, transaction.internal_transaction_id) ->
          adopt_existing_identity(
            transaction,
            Map.fetch!(transaction_id_matches, transaction.internal_transaction_id),
            :transaction_id,
            bank_account
          )

        true ->
          dedupe_by_heuristic(transaction, dedupe)
      end
    end)
  end

  # GoCardless may re-send a booking under a new internal id, with counterparty or remittance
  # fields changed, so the heuristic misses it; the bank's own transaction_id still identifies
  # it. Each match must be unique on both sides: one stored row for the record, and one record
  # claiming that row.
  defp match_by_transaction_id(new_transactions, candidates, bank_account) do
    if DuplicateTransactionMatcher.transaction_id_identifies_booking?(bank_account.institution_id) do
      candidates_by_transaction_id = Enum.group_by(candidates, & &1.transaction_id)

      new_transactions
      |> Enum.flat_map(fn transaction ->
        candidates_by_transaction_id
        |> Map.get(transaction[:transaction_id], [])
        |> Enum.filter(&DuplicateTransactionMatcher.same_bank_transaction?(&1, transaction))
        |> case do
          [stored] -> [{transaction.internal_transaction_id, stored}]
          _none_or_several -> []
        end
      end)
      |> Enum.group_by(fn {_internal_id, stored} -> stored.id end)
      |> Enum.flat_map(fn
        {_stored_id, [claim]} -> [claim]
        {_stored_id, _several_claims} -> []
      end)
      |> Map.new()
    else
      %{}
    end
  end

  defp dedupe_by_heuristic(transaction, dedupe) do
    bucket =
      Map.get(
        dedupe.candidate_map,
        transaction_match_key(transaction, dedupe.bank_account.iban),
        []
      )

    case DuplicateTransactionMatcher.unique_match(transaction, bucket, dedupe.matcher_opts) do
      nil ->
        # GoCardless sandbox accounts repeat identical demo bookings, so their near misses are noise.
        if DuplicateTransactionMatcher.transaction_id_identifies_booking?(dedupe.bank_account.institution_id) do
          log_near_misses(transaction, bucket, dedupe)
        end

        transaction

      matched_transaction ->
        adopt_existing_identity(transaction, matched_transaction, :heuristic, dedupe.bank_account)
    end
  end

  defp adopt_existing_identity(transaction, matched_transaction, matched_by, bank_account) do
    Logger.info(
      "Deduplicating GoCardless transaction #{inspect(transaction[:internal_transaction_id])} " <>
        "against existing transaction #{matched_transaction.id} for bank account #{bank_account.id} " <>
        "matched_by=#{matched_by}"
    )

    transaction
    |> Map.put(:internal_transaction_id, matched_transaction.internal_transaction_id)
    |> Map.put(
      :transaction_id,
      matched_transaction.transaction_id || transaction[:transaction_id]
    )
  end

  # A new record is about to be inserted next to a stored row with the same amount and date.
  # Log why no match was made, with ids and field names only, so a duplicate can be explained
  # after the next sync has overwritten the differing fields.
  defp log_near_misses(transaction, bucket, dedupe) do
    near_misses =
      dedupe.existing_by_amount
      |> Map.get(amount_key(transaction), [])
      |> Enum.filter(&DuplicateTransactionMatcher.same_amount_and_date?(&1, transaction))

    if near_misses != [] do
      {in_snapshot, outside_snapshot} =
        Enum.split_with(
          near_misses,
          &MapSet.member?(dedupe.snapshot_ids, &1.internal_transaction_id)
        )

      reason =
        cond do
          outside_snapshot == [] -> "candidate_in_snapshot"
          bucket == [] -> "empty_bucket"
          several_matches?(transaction, bucket, dedupe.matcher_opts) -> "several_candidates"
          true -> "candidate_mismatch"
        end

      details =
        Enum.map(in_snapshot, &{&1.id, :in_snapshot}) ++
          Enum.map(outside_snapshot, fn stored ->
            {stored.id,
             DuplicateTransactionMatcher.mismatched_fields(
               stored,
               transaction,
               dedupe.matcher_opts
             )}
          end)

      Logger.info(
        "No existing match for new GoCardless transaction #{inspect(transaction[:internal_transaction_id])} " <>
          "for bank account #{dedupe.bank_account.id}: reason=#{reason} near_misses=#{inspect(details)}"
      )
    end
  end

  defp several_matches?(transaction, bucket, matcher_opts) do
    match?(
      [_, _ | _],
      DuplicateTransactionMatcher.matching_candidates(transaction, bucket, matcher_opts)
    )
  end

  defp dedupe_final_upsert_batch(transactions, bank_account) do
    {deduped_transactions, _seen_keys, duplicate_count} =
      Enum.reduce(transactions, {[], MapSet.new(), 0}, fn transaction, {kept, seen_keys, dropped} ->
        key = final_upsert_key(transaction, bank_account.organization_id)

        if MapSet.member?(seen_keys, key) do
          {kept, seen_keys, dropped + 1}
        else
          {[transaction | kept], MapSet.put(seen_keys, key), dropped}
        end
      end)

    if duplicate_count > 0 do
      Logger.warning(
        "Dropped #{duplicate_count} duplicate transactions from sync batch for bank account #{bank_account.id}"
      )
    end

    Enum.reverse(deduped_transactions)
  end

  defp final_upsert_key(transaction, organization_id) do
    {
      Map.get(transaction, :internal_transaction_id),
      Map.get(transaction, :bank_account_id),
      organization_id
    }
  end

  defp load_existing_transactions_for_dedupe(bank_account, transactions, scope) do
    {oldest_date, newest_date} = replay_date_bounds(transactions)
    internal_ids = Enum.map(transactions, & &1.internal_transaction_id)

    query =
      Transaction
      |> Ash.Query.filter(expr(bank_account_id == ^bank_account.id))
      |> apply_replay_date_filter(oldest_date, newest_date, internal_ids)
      |> Ash.Query.sort(inserted_at: :desc)

    Transaction.list!(%{}, query: query, scope: scope)
  end

  defp apply_replay_date_filter(query, nil, nil, _internal_ids), do: query

  defp apply_replay_date_filter(query, oldest_date, newest_date, internal_ids) do
    lower_bound = Date.add(oldest_date, -@sync_candidate_date_tolerance_days)
    upper_bound = Date.add(newest_date, @sync_candidate_date_tolerance_days)

    Ash.Query.filter(
      query,
      expr(
        internal_transaction_id in ^internal_ids or
          (is_nil(booking_date) and is_nil(value_date)) or
          (booking_date >= ^lower_bound and booking_date <= ^upper_bound) or
          (value_date >= ^lower_bound and value_date <= ^upper_bound)
      )
    )
  end

  defp build_candidate_transaction_buckets(transactions, connected_account_iban) do
    Enum.group_by(transactions, &transaction_match_key(&1, connected_account_iban))
  end

  defp transaction_match_key(transaction, connected_account_iban) do
    base_key = amount_key(transaction)

    case TransactionDirection.direction(transaction, connected_account_iban) do
      :income ->
        base_key ++
          [
            normalized_text(Map.get(transaction, :debtor_name)),
            normalized_text(Map.get(transaction, :debtor_account))
          ]

      :expense ->
        base_key ++
          [
            normalized_text(Map.get(transaction, :creditor_name)),
            normalized_text(Map.get(transaction, :creditor_account))
          ]
    end
  end

  defp amount_key(transaction) do
    [
      transaction.amount |> Money.to_decimal() |> normalized_amount(),
      transaction.amount |> Money.to_currency_code() |> Atom.to_string() |> normalized_text()
    ]
  end

  defp normalized_amount(value) do
    value
    |> Decimal.normalize()
    |> Decimal.to_string()
  end

  defp normalized_text(nil), do: ""

  defp normalized_text(value), do: value |> to_string() |> String.downcase() |> String.trim()

  defp replay_date_bounds(transactions) do
    dates =
      transactions
      |> Enum.map(&DuplicateTransactionMatcher.replay_reference_date/1)
      |> Enum.reject(&is_nil/1)

    case dates do
      [] -> {nil, nil}
      _ -> {Enum.min(dates, Date), Enum.max(dates, Date)}
    end
  end
end
