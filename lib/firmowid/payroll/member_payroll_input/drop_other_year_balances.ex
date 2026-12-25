defmodule Firmowid.Payroll.MemberPayrollInput.DropOtherYearBalances do
  @moduledoc """
  Clears the opening balances when an update changes the calendar year they cover.

  The limits they count towards start again each year, and the year is known only from the
  dates of the row (see `year/2`). A balance given in the same update is stated for the
  new year and stays.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @balances [:prior_taxable_income, :prior_social_base, :prior_exempt_income]

  @impl true
  def change(%{data: data} = changeset, _opts, _context) do
    new_date = Changeset.get_attribute(changeset, :payout_date)

    if year(data.payout_date, data.salary_month) == year(new_date, data.salary_month) do
      changeset
    else
      @balances
      |> Enum.reject(&given?(changeset, &1))
      |> Enum.reduce(changeset, &Changeset.force_change_attribute(&2, &1, nil))
    end
  end

  @doc """
  Returns the calendar year the balances of a row cover, or `nil` when it is not known.

  It is the year of the payout. Without a payout date that is the year of the salary month,
  except in December: that pay is often due in January.
  """
  @spec year(Date.t() | nil, Date.t()) :: Calendar.year() | nil
  def year(nil, %Date{month: 12}), do: nil
  def year(nil, salary_month), do: salary_month.year
  def year(payout_date, _salary_month), do: payout_date.year

  # A given balance equal to the stored one is not a change, so the parameters tell.
  defp given?(%{params: params}, field), do: Map.has_key?(params, field) or Map.has_key?(params, to_string(field))
end
