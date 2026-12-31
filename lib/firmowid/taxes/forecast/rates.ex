defmodule Firmowid.Taxes.Forecast.Rates do
  @moduledoc """
  The yearly amounts the forecasts of an owner's ZUS contributions and PIT
  advances are computed from. Those the payroll reads too, the forecast average wage and
  the tax scale, come from `Firmowid.StatutoryAmounts`, which must know every year known here.

  A year without figures uses the latest known year's: next year's amounts, but for the
  lump sum health ones, are complete only in November, when the forecast already reaches January, and a payment
  must not vanish from the cash flow until they are entered. Its January still has the
  right health minimum, that of the latest known year. The lump sum health amounts are
  announced later than the rest, around 22 January, so they have their own year,
  `lump_sum_health_year`. Every forecast tells the years its figures come from
  (`rates_year`, `health_rates_year`), and a ZUS forecast computed from another
  year's says so in its description.

  The other percent rates live in the modules that use them. Those of the Labour Fund and the
  Solidarity Fund are set by each year's budget act, so check them together with a
  new year's amounts (`Firmowid.Taxes.Forecast.Zus`).
  """

  alias Firmowid.StatutoryAmounts

  @type t :: %{
          year: integer(),
          full_base: Decimal.t(),
          preferential_base: Decimal.t(),
          minimum_wage: Decimal.t(),
          minimum_health_january: Decimal.t(),
          minimum_health: Decimal.t(),
          lump_sum_health_year: integer(),
          lump_sum_health: [{limit :: Decimal.t(), amount :: Decimal.t()}],
          lump_sum_health_top: Decimal.t(),
          flat_tax_health_limit: Decimal.t()
        }

  # 2026: https://www.zus.pl/firmy/rozliczenia-z-zus/skladki-na-ubezpieczenia and
  # https://www.zus.pl/-/informacja-w-sprawie-podstawy-wymiaru-sk%C5%82adki-oraz-kwoty-sk%C5%82adki-na-ubezpieczenie-zdrowotne-w-2026-r.;
  # the flat tax limit: obwieszczenie Ministra Finansów, M.P. 2025 poz. 1274.
  #
  # 2027: the minimum wage https://api.sejm.gov.pl/eli/acts/DU/2026/1213,
  # the flat tax limit https://api.sejm.gov.pl/eli/acts/MP/2026/1163.
  @rates %{
    2026 => %{
      # 30% of the minimum wage.
      preferential_base: "1441.80",
      minimum_wage: "4806.00",
      # The minimum health contribution is 9% of the minimum wage of the month.
      minimum_health_january: "314.96",
      minimum_health: "432.54",
      # The lump sum health contribution by revenue since 1 January: up to 60 000 zł,
      # up to 300 000 zł, and above.
      lump_sum_health_year: 2026,
      lump_sum_health: [{"60000", "498.35"}, {"300000", "830.58"}],
      lump_sum_health_top: "1495.04",
      flat_tax_health_limit: "14100"
    },
    2027 => %{
      preferential_base: "1485.00",
      minimum_wage: "4950.00",
      # The contribution year runs from February to January, so January keeps the 2026 minimum.
      minimum_health_january: "432.54",
      minimum_health: "445.50",
      # TODO: the amounts of 2026. Replace them, and the year, once GUS announces the average wage
      # of the fourth quarter of 2026 (about 22 January 2027; art. 81 ust. 2f of the health care act).
      lump_sum_health_year: 2026,
      lump_sum_health: [{"60000", "498.35"}, {"300000", "830.58"}],
      lump_sum_health_top: "1495.04",
      flat_tax_health_limit: "15100"
    }
  }

  @doc """
  Returns the figures of `year`, or of the latest known year before it (of the first known year when
  there is none before). After the latest known year the health minimum of January is that year's of
  February to December, as the contribution year ends on 31 January.
  """
  @spec for_year(integer()) :: t()
  def for_year(year) do
    known = Map.keys(@rates)
    used = known |> Enum.filter(&(&1 <= year)) |> Enum.max(fn -> Enum.min(known) end)

    @rates
    |> Map.fetch!(used)
    |> Map.new(fn
      {:lump_sum_health, tiers} ->
        {:lump_sum_health, for({limit, amount} <- tiers, do: {Decimal.new(limit), Decimal.new(amount)})}

      {:lump_sum_health_year, amounts_year} ->
        {:lump_sum_health_year, amounts_year}

      {key, amount} ->
        {key, Decimal.new(amount)}
    end)
    |> Map.put(:year, used)
    |> Map.put(:full_base, full_base(used))
    |> then(&if(used < year, do: %{&1 | minimum_health_january: &1.minimum_health}, else: &1))
  end

  # 60% of the forecast average wage (art. 18 ust. 8 of the social insurance system act).
  defp full_base(year), do: Decimal.mult(StatutoryAmounts.fetch!(year).average_wage, "0.60")

  @doc "Returns the year whose amounts the health contribution of a partner taxed by `income_tax` uses."
  @spec health_year(t(), :tax_scale | :flat_tax | :lump_sum) :: integer()
  def health_year(rates, :lump_sum), do: rates.lump_sum_health_year
  def health_year(rates, _income_tax), do: rates.year

  @doc "Returns the minimum health contribution of `month` (1 to 12)."
  @spec minimum_health(t(), 1..12) :: Decimal.t()
  def minimum_health(rates, 1), do: rates.minimum_health_january
  def minimum_health(rates, _month), do: rates.minimum_health
end
