defmodule Firmowid.Finances.DuplicateTransactionMatcher do
  @moduledoc """
  Shared matching rules for identifying duplicate-like bank transactions.

  This matcher is intentionally conservative and only returns a match when there
  is exactly one confident candidate.
  """

  alias Firmowid.Finances.TransactionDirection

  @date_tolerance_days 1
  @plain_card_replay_inserted_at_gap_days 7
  @nest_bank_institution_id "NEST_BANK_CORPORATE_NESBPLPW"
  # GoCardless sandbox institutions use transactionId as a batch id shared by unrelated rows.
  @shared_transaction_id_institution_prefixes ["SANDBOXFINANCE"]
  @debtor_fields [:debtor_name, :debtor_account]
  @creditor_fields [:creditor_name, :creditor_account]

  @type transaction_like :: map() | struct()

  @spec matching_candidates(transaction_like(), [transaction_like()], keyword()) ::
          [transaction_like()]
  def matching_candidates(transaction, candidates, opts \\ []) do
    candidates
    |> Enum.reject(&same_identity?(&1, transaction))
    |> Enum.filter(&candidate_match?(&1, transaction, opts))
  end

  @spec unique_match(transaction_like(), [transaction_like()], keyword()) ::
          transaction_like() | nil
  def unique_match(transaction, candidates, opts \\ []) do
    transaction
    |> matching_candidates(candidates, opts)
    |> narrow_by_exact_date_pair(transaction)
    |> case do
      [matched_transaction] -> matched_transaction
      _ -> nil
    end
  end

  defp narrow_by_exact_date_pair([], _transaction), do: []
  defp narrow_by_exact_date_pair([candidate], _transaction), do: [candidate]

  defp narrow_by_exact_date_pair(candidates, transaction) do
    exact_matches =
      Enum.filter(candidates, &same_exact_date_pair?(&1, transaction))

    case exact_matches do
      [] -> candidates
      [_single_match] -> exact_matches
      _multiple_matches -> candidates
    end
  end

  defp same_exact_date_pair?(left, right) do
    parse_date(get_field(left, :booking_date)) == parse_date(get_field(right, :booking_date)) and
      parse_date(get_field(left, :value_date)) == parse_date(get_field(right, :value_date))
  end

  defp candidate_match?(left, right, opts) do
    same_amount?(left, right) and
      same_currency?(left, right) and
      mismatched_fields(left, right, opts) == []
  end

  @doc """
  Names the fields that stop two transactions with the same amount and currency
  from matching: counterparty fields (`:direction` when one is income and the
  other an expense), `:dates` and `:remittance_information_unstructured`.
  """
  @spec mismatched_fields(transaction_like(), transaction_like(), keyword()) :: [atom()]
  def mismatched_fields(left, right, opts \\ []) do
    counterparty_mismatches(left, right, opts) ++
      if(dates_within_tolerance?(left, right, opts), do: [], else: [:dates]) ++
      if(remittance_matches?(left, right, opts),
        do: [],
        else: [:remittance_information_unstructured]
      )
  end

  @doc """
  Returns whether two transactions have the same signed amount and currency and
  dates within the matcher's tolerance.
  """
  @spec same_amount_and_date?(transaction_like(), transaction_like()) :: boolean()
  def same_amount_and_date?(left, right) do
    same_amount?(left, right) and same_currency?(left, right) and
      dates_within_tolerance?(left, right, [])
  end

  @doc """
  Returns whether two transactions are the same booking by the bank's own
  `transaction_id`: the same non-empty id, signed amount and currency, and dates
  within tolerance. Counterparty and remittance are not compared, as GoCardless
  may send them differently when it re-sends a booking under a new
  `internal_transaction_id`. Use only where
  `transaction_id_identifies_booking?/1` holds for the institution.
  """
  @spec same_bank_transaction?(transaction_like(), transaction_like()) :: boolean()
  def same_bank_transaction?(left, right) do
    transaction_id = get_field(left, :transaction_id)

    is_binary(transaction_id) and String.trim(transaction_id) != "" and
      transaction_id == get_field(right, :transaction_id) and same_amount_and_date?(left, right)
  end

  @doc """
  Returns whether an institution's `transaction_id` identifies a single booking
  on a bank account. GoCardless sandbox institutions share one id across
  unrelated rows.
  """
  @spec transaction_id_identifies_booking?(String.t() | nil) :: boolean()
  def transaction_id_identifies_booking?(nil), do: true

  def transaction_id_identifies_booking?(institution_id) do
    not String.starts_with?(institution_id, @shared_transaction_id_institution_prefixes)
  end

  @spec replay_reference_date(transaction_like()) :: Date.t() | nil
  def replay_reference_date(transaction) do
    transaction
    |> get_field(:booking_date)
    |> parse_date()
    |> case do
      nil -> parse_date(get_field(transaction, :value_date))
      date -> date
    end
  end

  defp normalize_remittance(value) do
    value
    |> normalize_text()
    |> String.replace(~r/\s+/, " ")
    |> String.replace(~r/[[:punct:]]+/, " ")
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  defp normalize_text(nil), do: ""

  defp normalize_text(value) do
    value
    |> to_string()
    |> String.downcase()
    |> String.trim()
  end

  defp same_identity?(left, right) do
    get_field(left, :internal_transaction_id) == get_field(right, :internal_transaction_id)
  end

  defp same_amount?(left, right) do
    case {get_field(left, :amount), get_field(right, :amount)} do
      {%Money{} = left_amount, %Money{} = right_amount} ->
        Decimal.eq?(Money.to_decimal(left_amount), Money.to_decimal(right_amount))

      _other ->
        false
    end
  end

  defp same_currency?(left, right) do
    case {get_field(left, :amount), get_field(right, :amount)} do
      {%Money{} = left_amount, %Money{} = right_amount} ->
        left_amount |> Money.to_currency_code() |> Atom.to_string() |> normalize_text() ==
          right_amount |> Money.to_currency_code() |> Atom.to_string() |> normalize_text()

      _other ->
        false
    end
  end

  defp counterparty_mismatches(left, right, opts) do
    case compared_counterparty_fields(left, right, opts) do
      :direction_mismatch ->
        [:direction]

      fields ->
        Enum.reject(fields, &comparable_field?(get_field(left, &1), get_field(right, &1)))
    end
  end

  defp compared_counterparty_fields(left, right, opts) do
    if Keyword.get(opts, :external_counterparty_only?, false) do
      external_counterparty_fields(left, right, opts)
    else
      @debtor_fields ++ @creditor_fields
    end
  end

  defp external_counterparty_fields(left, right, opts) do
    case account_aware_directions(left, right, opts) do
      {:available, :income, :income} -> @debtor_fields
      {:available, :expense, :expense} -> @creditor_fields
      {:available, _left_direction, _right_direction} -> :direction_mismatch
      :unavailable -> counterparty_fields_by_sign(left)
    end
  end

  defp counterparty_fields_by_sign(transaction) do
    case transaction_side(transaction) do
      :debtor -> @debtor_fields
      :creditor -> @creditor_fields
      :both -> @debtor_fields ++ @creditor_fields
    end
  end

  defp account_aware_directions(left, right, opts) do
    case Keyword.get(opts, :connected_account_iban) do
      iban when is_binary(iban) and iban != "" ->
        {:available, TransactionDirection.direction(left, iban), TransactionDirection.direction(right, iban)}

      _other ->
        :unavailable
    end
  end

  defp transaction_side(transaction) do
    case Decimal.compare(Money.to_decimal(get_field(transaction, :amount)), Decimal.new(0)) do
      :gt -> :debtor
      :lt -> :creditor
      :eq -> :both
    end
  end

  defp comparable_field?(left, right), do: normalize_text(left) == normalize_text(right)

  defp dates_within_tolerance?(left, right, opts) do
    date_tolerance_days = Keyword.get(opts, :date_tolerance_days, @date_tolerance_days)

    case comparable_date_pairs(left, right) do
      [] -> true
      date_pairs -> Enum.any?(date_pairs, &dates_within_tolerance?(&1, date_tolerance_days))
    end
  end

  defp remittance_matches?(left, right, opts) do
    left_raw_remittance = to_string(get_field(left, :remittance_information_unstructured))
    right_raw_remittance = to_string(get_field(right, :remittance_information_unstructured))

    left_remittance = normalize_remittance(get_field(left, :remittance_information_unstructured))

    right_remittance =
      normalize_remittance(get_field(right, :remittance_information_unstructured))

    cond do
      exact_remittance_match?(
        left,
        right,
        left_remittance,
        right_remittance,
        left_raw_remittance,
        right_raw_remittance,
        opts
      ) ->
        true

      left_remittance == "" or right_remittance == "" ->
        false

      nest_bank_remittance_match?(left, right, opts) ->
        true

      true ->
        false
    end
  end

  defp exact_remittance_match?(
         left,
         right,
         left_remittance,
         right_remittance,
         left_raw_remittance,
         right_raw_remittance,
         opts
       ) do
    left_remittance == right_remittance and
      plain_nest_bank_card_remittance_match_allowed?(
        left,
        right,
        left_remittance,
        left_raw_remittance,
        right_raw_remittance,
        opts
      )
  end

  defp plain_nest_bank_card_remittance_match_allowed?(
         left,
         right,
         remittance,
         left_raw_remittance,
         right_raw_remittance,
         opts
       ) do
    not plain_nest_bank_card_remittance?(
      remittance,
      left_raw_remittance,
      right_raw_remittance,
      opts
    ) or plain_nest_bank_card_replay_match?(left, right, opts)
  end

  defp nest_bank_remittance_match?(left, right, opts) do
    nest_bank_institution?(opts) and prefixed_remittance_match?(left, right)
  end

  defp nest_bank_institution?(opts) do
    Keyword.get(opts, :institution_id) == @nest_bank_institution_id
  end

  defp plain_nest_bank_card_remittance?(remittance, left_raw_remittance, right_raw_remittance, opts) do
    nest_bank_institution?(opts) and String.starts_with?(remittance, "nr karty") and
      not nest_bank_fx_card_remittance?(left_raw_remittance) and
      not nest_bank_fx_card_remittance?(right_raw_remittance)
  end

  defp plain_nest_bank_card_replay_match?(left, right, opts) do
    left_remittance = normalize_remittance(get_field(left, :remittance_information_unstructured))

    right_remittance =
      normalize_remittance(get_field(right, :remittance_information_unstructured))

    left_remittance == right_remittance and
      plain_nest_bank_card_remittance?(
        left_remittance,
        to_string(get_field(left, :remittance_information_unstructured)),
        to_string(get_field(right, :remittance_information_unstructured)),
        opts
      ) and inserted_at_gap_large_enough?(left, right) and
      plain_nest_bank_card_replay_dates_within_tolerance?(left, right, opts)
  end

  defp inserted_at_gap_large_enough?(left, right) do
    case {parse_naive_datetime(get_field(left, :inserted_at)), parse_naive_datetime(get_field(right, :inserted_at))} do
      {nil, _right_inserted_at} ->
        false

      {_left_inserted_at, nil} ->
        false

      {left_inserted_at, right_inserted_at} ->
        abs(NaiveDateTime.diff(left_inserted_at, right_inserted_at, :day)) >=
          @plain_card_replay_inserted_at_gap_days
    end
  end

  defp plain_nest_bank_card_replay_dates_within_tolerance?(left, right, opts) do
    date_tolerance_days = Keyword.get(opts, :date_tolerance_days, @date_tolerance_days)

    left_booking_date = parse_date(get_field(left, :booking_date))
    left_value_date = parse_date(get_field(left, :value_date))
    right_booking_date = parse_date(get_field(right, :booking_date))
    right_value_date = parse_date(get_field(right, :value_date))

    Enum.any?(
      Enum.reject(
        [
          {left_booking_date, right_booking_date},
          {left_value_date, right_value_date}
        ],
        fn {left_date, right_date} -> is_nil(left_date) or is_nil(right_date) end
      ),
      &dates_within_tolerance?(&1, date_tolerance_days)
    )
  end

  defp nest_bank_fx_card_remittance?(remittance) do
    Regex.match?(~r/\b\d+[,\.]\d{2}[A-Z]{3}\s+\d+[,\.]\d{4}\b/i, remittance)
  end

  defp comparable_date_pairs(left, right) do
    left_booking_date = parse_date(get_field(left, :booking_date))
    left_value_date = parse_date(get_field(left, :value_date))
    right_booking_date = parse_date(get_field(right, :booking_date))
    right_value_date = parse_date(get_field(right, :value_date))

    Enum.reject(
      [
        {left_booking_date, right_booking_date},
        {left_booking_date, right_value_date},
        {left_value_date, right_booking_date}
      ],
      fn {left_date, right_date} -> is_nil(left_date) or is_nil(right_date) end
    )
  end

  defp dates_within_tolerance?({left_date, right_date}, date_tolerance_days) do
    abs(Date.diff(left_date, right_date)) <= date_tolerance_days
  end

  defp prefixed_remittance_match?(left, right) do
    left_remittance = normalize_remittance(get_field(left, :remittance_information_unstructured))

    right_remittance =
      normalize_remittance(get_field(right, :remittance_information_unstructured))

    prefixed_remittance_suffix(left) == right_remittance or
      prefixed_remittance_suffix(right) == left_remittance
  end

  defp prefixed_remittance_suffix(transaction) do
    transaction
    |> get_field(:remittance_information_unstructured)
    |> to_string()
    |> String.split(",", parts: 2)
    |> case do
      [_prefix, suffix] -> normalize_remittance(suffix)
      _other -> ""
    end
  end

  defp parse_date(%Date{} = date), do: date

  defp parse_date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      {:error, _reason} -> nil
    end
  end

  defp parse_date(_), do: nil

  defp parse_naive_datetime(%NaiveDateTime{} = datetime), do: datetime

  defp parse_naive_datetime(value) when is_binary(value) do
    case NaiveDateTime.from_iso8601(value) do
      {:ok, datetime} -> datetime
      {:error, _reason} -> nil
    end
  end

  defp parse_naive_datetime(_), do: nil

  defp get_field(%_{} = struct, field), do: Map.get(struct, field)
  defp get_field(map, field) when is_map(map), do: Map.get(map, field)
end
