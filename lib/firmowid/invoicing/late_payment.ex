defmodule Firmowid.Invoicing.LatePayment do
  @moduledoc """
  What the law lets a creditor claim from a business that pays late: the act of 8 March 2013 on
  counteracting excessive delays in commercial transactions, consolidated text
  Dz.U. 2023 poz. 1790 (https://api.sejm.gov.pl/eli/acts/DU/2023/1790/text.pdf).

    * Interest without a demand from the day the payment fell due to the day it is paid (art. 7
      and 8), at a rate announced for each half-year. Each part paid late has its own such day.
    * Compensation for the cost of recovery: 40, 70 or 100 euro, by the amount owed (art. 10).

  A payment term that ends on a Saturday or a day off ends on the next working day (art. 115 of
  the Civil Code, Dz.U. 2026 poz. 795), so the first day of the delay is the one after it.
  """

  alias Firmowid.LocalDate

  # The minister announces the rates of the next half-year in Monitor Polski in the second half of
  # June and of December (art. 11c). Add the new row then: a period without a row is not computed.
  # {from, to, rate, rate when the debtor is a public medical entity, Monitor Polski}
  @rates [
    {~D[2024-01-01], ~D[2024-06-30], "15.75", "13.75", "M.P. 2023 poz. 1465"},
    {~D[2024-07-01], ~D[2024-12-31], "15.75", "13.75", "M.P. 2024 poz. 546"},
    {~D[2025-01-01], ~D[2025-06-30], "15.75", "13.75", "M.P. 2024 poz. 1106"},
    {~D[2025-07-01], ~D[2025-12-31], "15.25", "13.25", "M.P. 2025 poz. 602"},
    {~D[2026-01-01], ~D[2026-06-30], "14", "12", "M.P. 2025 poz. 1257"},
    {~D[2026-07-01], ~D[2026-12-31], "13.75", "11.75", "M.P. 2026 poz. 642"},
    {~D[2027-01-01], ~D[2027-06-30], "13.75", "11.75", "M.P. 2026 poz. 1231"}
  ]

  @type period :: %{
          from: Date.t(),
          to: Date.t(),
          days: pos_integer(),
          annual_rate_percent: Decimal.t(),
          source: String.t()
        }

  @doc "The last day to pay on time, for a payment term that ends on `due_date`."
  @spec last_day_to_pay(Date.t()) :: Date.t()
  def last_day_to_pay(due_date), do: LocalDate.working_day(due_date)

  @doc """
  The interest on `amount` for every day after `last_day_to_pay` until `on`, that day included,
  with the periods it was computed in. A year counts 365 days. Returns `{:error, :rate_unknown}`
  when the rate of any of these days is not known.
  """
  @spec interest(Money.t(), Date.t(), Date.t(), public_medical_entity?: boolean()) ::
          {:ok, %{amount: Money.t(), periods: [period()]}} | {:error, :rate_unknown}
  def interest(%Money{} = amount, last_day_to_pay, on, opts \\ []) do
    first_day = Date.add(last_day_to_pay, 1)
    periods = periods(first_day, on, Keyword.get(opts, :public_medical_entity?, false))

    if Enum.sum_by(periods, & &1.days) == Date.diff(on, last_day_to_pay) do
      interest =
        periods
        |> Enum.reduce(
          Decimal.new(0),
          &Decimal.add(&2, Decimal.mult(&1.annual_rate_percent, &1.days))
        )
        |> Decimal.mult(amount.amount)
        |> Decimal.div(365 * 100)
        |> Decimal.round(2)

      {:ok, %{amount: Money.new(interest, amount.currency), periods: periods}}
    else
      {:error, :rate_unknown}
    end
  end

  defp periods(first_day, on, public_medical_entity?) do
    for {from, to, rate, medical_rate, source} <- @rates,
        from = Enum.max([from, first_day], Date),
        to = Enum.min([to, on], Date),
        not Date.after?(from, to) do
      %{
        from: from,
        to: to,
        days: Date.diff(to, from) + 1,
        annual_rate_percent: Decimal.new(if(public_medical_entity?, do: medical_rate, else: rate)),
        source: source
      }
    end
  end

  @doc "The compensation in euro for an amount in PLN that was not paid on time (art. 10 ust. 1)."
  @spec compensation_eur(Money.t()) :: 40 | 70 | 100
  def compensation_eur(%Money{currency: :PLN, amount: amount}) do
    cond do
      Decimal.lte?(amount, 5_000) -> 40
      Decimal.lt?(amount, 50_000) -> 70
      true -> 100
    end
  end

  @doc """
  The day whose NBP average euro rate, or the latest one before it, converts the compensation: the
  end of the month before the one the payment fell due in (art. 10 ust. 1a). The payment falls due
  on the first day of the delay, the same day the interest starts.
  """
  @spec compensation_rate_day(Date.t()) :: Date.t()
  def compensation_rate_day(last_day_to_pay),
    do: last_day_to_pay |> Date.add(1) |> Date.beginning_of_month() |> Date.add(-1)
end
