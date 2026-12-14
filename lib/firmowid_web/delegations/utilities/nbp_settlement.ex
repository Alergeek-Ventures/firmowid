defmodule FirmowidWeb.Delegations.Utilities.NbpSettlement do
  @moduledoc "Calculates NBP-based settlement amounts for delegation expense forms."

  alias Firmowid.Currencies.NbpApiClient
  alias Firmowid.Degradation

  @doc "Converts an expense amount to PLN at the NBP rate, dated with the table it comes from."
  @spec calculate(map(), map(), String.t()) :: {:ok, map()} | {:error, :rate_unavailable}
  def calculate(expense_forms, expense_currencies, expense_id) do
    with %{expense: form} <- Map.fetch!(expense_forms, expense_id),
         %Money{} = amount <- form[:expense_amount].value,
         source_currency = Map.get(expense_currencies, expense_id, "PLN"),
         {:ok, rate, date} <- nbp_rate(source_currency, Date.utc_today()) do
      rate = Decimal.round(rate, 4)

      {:ok,
       %{
         amount: Money.new("PLN", Decimal.mult(Money.to_decimal(amount), rate)),
         source_currency: source_currency,
         rate: rate,
         date: date
       }}
    else
      _ -> {:error, :rate_unavailable}
    end
  end

  defp nbp_rate("PLN", date), do: {:ok, Decimal.new(1), date}

  # NBP table A has no rate for other currencies; the user settles them another way.
  defp nbp_rate(currency, date) do
    if currency in NbpApiClient.supported_currencies(),
      do: fetch_nbp_rate(currency, date),
      else: {:error, :rate_unavailable}
  end

  defp fetch_nbp_rate(currency, date) do
    case NbpApiClient.get_exchange_rate(currency, date) do
      {:ok, %{rate: rate, effective_date: effective_date}} ->
        {:ok, Decimal.from_float(rate), Date.from_iso8601!(effective_date)}

      # The user is told the rate is unavailable and settles the expense another way.
      {:error, reason} ->
        Degradation.report(reason, :nbp_settlement)
        {:error, :rate_unavailable}
    end
  end
end
