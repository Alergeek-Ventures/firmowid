defmodule Firmowid.StatutoryAmounts do
  @moduledoc """
  The yearly amounts set by law that more than one calculation reads: the net pay of a
  payout (`Firmowid.Payroll.PayoutCalculation`), its estimate
  (`Firmowid.Payroll.UserSalary.Calculations.PayoutEstimates`) and the forecast of an
  owner's ZUS and PIT (`Firmowid.Taxes.Forecast.Rates`).

  An amount that only one of them reads stays with it, and so do the percent rates of the
  contributions. Limits and bases that the law sets as a multiple of the forecast average
  wage are computed from it where they are used.

  Add the next year only once both notices of its forecast average wage are published, and
  the tax rules and the other rates of `Firmowid.Payroll.PayoutCalculation` are confirmed
  for it: from then on payouts dated in that year are calculated. The forecast needs an
  entry in `Firmowid.Taxes.Forecast.Rates` as well.
  """

  alias Decimal, as: D

  @type t :: %{
          average_wage: D.t(),
          tax_rate: D.t(),
          upper_tax_rate: D.t(),
          tax_threshold: D.t(),
          tax_reduction: D.t(),
          employee_costs: D.t(),
          elevated_employee_costs: D.t()
        }

  # The PIT Act, https://api.sejm.gov.pl/eli/acts/DU/2026/592/text.pdf:
  # the scale and the yearly amount that reduces the tax, art. 27 ust. 1;
  # an employee's monthly costs, standard and for commuters, art. 22 ust. 2 pkt 1 and 3.
  @tax %{
    tax_rate: D.new("0.12"),
    upper_tax_rate: D.new("0.32"),
    tax_threshold: D.new(120_000),
    tax_reduction: D.new(3_600),
    employee_costs: D.new(250),
    elevated_employee_costs: D.new(300)
  }

  # The forecast average wage is in the notice of the yearly limit of pension contributions,
  # which is 30 times it. The notice of the monthly sickness limit, 250% of it, confirms it.
  @amounts %{
    # https://api.sejm.gov.pl/eli/acts/MP/2025/1206/text.pdf
    # https://api.sejm.gov.pl/eli/acts/MP/2025/1216/text.pdf
    2026 => Map.put(@tax, :average_wage, D.new(9_420)),
    # https://api.sejm.gov.pl/eli/acts/MP/2026/1098/text.pdf
    # https://api.sejm.gov.pl/eli/acts/MP/2026/1120/text.pdf
    2027 => Map.put(@tax, :average_wage, D.new(10_033))
  }

  # Art. 83: https://isap.sejm.gov.pl/isap.nsf/download.xsp/WDU20042102135/U/D20042135Lj.pdf;
  # the PIT Act of 2021, art. 22 and 32: https://api.sejm.gov.pl/eli/acts/DU/2021/1128/text.pdf.
  # The payout estimate takes the costs of the payout's year instead, which are still the same;
  # once they change, it needs those of 2021 too.
  @advance_of_2021 %{
    tax_rate: D.new("0.17"),
    monthly_tax_reduction: D.new("43.76"),
    elevated_employee_costs: D.new(300)
  }

  @doc "Whether the amounts of `year` are known."
  @spec known?(integer()) :: boolean()
  def known?(year), do: is_map_key(@amounts, year)

  @doc "Returns the amounts of a known `year`."
  @spec fetch!(integer()) :: t()
  def fetch!(year), do: Map.fetch!(@amounts, year)

  @doc "Returns the amounts of the known year closest to `year`, for an estimate in any year."
  @spec closest(integer()) :: t()
  def closest(year) do
    {first, last} = @amounts |> Map.keys() |> Enum.min_max()
    year |> max(first) |> min(last) |> fetch!()
  end

  @doc """
  Returns the rules of 31 December 2021 for a monthly PIT advance. Since 2022 the health
  contribution of a payout of any year is not higher than the advance computed by them
  (art. 83 of the health care act).
  """
  @spec advance_of_2021() :: %{
          tax_rate: D.t(),
          monthly_tax_reduction: D.t(),
          elevated_employee_costs: D.t()
        }
  def advance_of_2021, do: @advance_of_2021
end
