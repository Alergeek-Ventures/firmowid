defmodule Firmowid.Currencies do
  @moduledoc """
  Ash domain for exchange rate caching.

  Provides database-backed cache for historic exchange rates used by the
  Money library for currency conversions. Cleanup of expired entries is
  handled by an AshOban trigger on the ExchangeRate resource.
  """

  use Ash.Domain, extensions: [AshAi]

  alias Firmowid.Currencies.ExchangeRate

  tools do
    tool :list_exchange_rates, ExchangeRate, :read do
      annotations title: "List stored exchange rates",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Stored exchange rate sets by cache_date, the historic rates Firmowid uses to convert amounts in other currencies to PLN. " <>
                    "rates maps a currency code to its stored rate for that date; only dates Firmowid fetched and cached have a row, so filter by cache_date for one day's rates. retrieved_at is when the set was fetched and expires_at when the cached set stops being used, after which a fresh fetch replaces it. Records are shared reference data, not organization data."

      select [:id, :cache_date, :rates, :retrieved_at, :expires_at, :inserted_at, :updated_at]
    end
  end

  resources do
    resource ExchangeRate do
      define :get_exchange_rate_by_date, action: :get_by_date, args: [:cache_date]
      define :upsert_exchange_rate, action: :upsert
    end
  end
end
