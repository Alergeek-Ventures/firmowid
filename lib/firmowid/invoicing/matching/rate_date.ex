defmodule Firmowid.Invoicing.Matching.RateDate do
  @moduledoc """
  Helpers for choosing exchange-rate dates during invoice matching.
  """

  alias Firmowid.LocalDate

  @doc """
  Caps future matching dates to yesterday, because historic Open Exchange Rates
  are not available for future days.
  """
  @spec normalize_rate_date(Date.t()) :: Date.t()
  def normalize_rate_date(%Date{} = date) do
    # A UTC day, unlike `LocalDate.today/0`: the rate service closes its day in UTC, so after Polish
    # midnight yesterday in Poland may still lack its final rate, and the rate read is kept for good.
    yesterday =
      LocalDate.now()
      |> DateTime.shift_zone!("Etc/UTC")
      |> DateTime.to_date()
      |> Date.shift(day: -1)

    case Date.compare(date, yesterday) do
      :gt -> yesterday
      _ -> date
    end
  end
end
