defmodule Firmowid.Payroll.Changes.RecordContractRate do
  @moduledoc """
  Records the hourly rate of an uploaded contract.

  The newest document wins: after the newest contract is uploaded, its rate is the one in
  force, also over a rate typed by hand since the contract started. A contract older than the
  one in force only fills the history, and only where the newer contract's time is covered by
  a rate of its own.
  """

  use Ash.Resource.Change

  alias Firmowid.Payroll

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, contract ->
      with :ok <- record(contract, context), do: {:ok, contract}
    end)
  end

  @doc """
  Returns the start date of the newest contract in force that starts after this one, or `nil`
  when this contract is the newest and its details are the current ones.
  """
  @spec newer_start(struct(), keyword()) :: Date.t() | nil
  def newer_start(contract, opts) do
    %{member_id: contract.member_id}
    |> Payroll.list_employment_contracts!(opts)
    |> Enum.map(& &1.starts_at)
    |> Enum.filter(&(Date.after?(&1, contract.starts_at) and not Date.after?(&1, Date.utc_today())))
    |> Enum.max(Date, fn -> nil end)
  end

  @doc "The moment a rate that starts on `date` begins."
  @spec midnight(Date.t()) :: DateTime.t()
  def midnight(date), do: DateTime.new!(date, ~T[00:00:00], "Etc/UTC")

  @doc "Writes the contract's rate from `starts_at`, replacing one that starts at the same moment."
  @spec put(struct(), Decimal.t(), DateTime.t(), Ash.Resource.Change.Context.t()) ::
          {:ok, struct()} | {:error, term()}
  def put(contract, hourly_rate, starts_at, context) do
    Payroll.record_contract_rate(
      %{
        member_id: contract.member_id,
        employment_contract_id: contract.id,
        hourly_rate: hourly_rate,
        starts_at: starts_at
      },
      Ash.Context.to_opts(context)
    )
  end

  defp record(contract, context) do
    opts = Ash.Context.to_opts(context)
    rate = Money.to_decimal(contract.salary)
    starts_at = midnight(contract.starts_at)
    rates = list_rates(contract, opts)

    case newer_start(contract, opts) do
      nil -> record_current(contract, rate, starts_at, rates, context)
      newer -> record_history(contract, rate, starts_at, newer, rates, context)
    end
  end

  defp record_current(contract, rate, starts_at, rates, context) do
    now = DateTime.utc_now()

    at_start = Enum.find(rates, &(DateTime.compare(&1.starts_at, starts_at) == :eq))
    latest = in_force(rates, Enum.max([starts_at, now], DateTime))
    compared = at_start || latest

    with :ok <- write_unless_equal(compared, contract, rate, starts_at, context) do
      # A rate typed since the contract started would otherwise still be in force.
      case in_force(rates, now) do
        %{starts_at: since} = current ->
          if DateTime.after?(since, starts_at),
            do: write_unless_equal(current, contract, rate, now, context),
            else: :ok

        nil ->
          :ok
      end
    end
  end

  # Without a rate between its start and the newer contract's, an older rate would reach into
  # the newer contract's time and change what is paid now.
  defp record_history(contract, rate, starts_at, newer, rates, context) do
    covered? =
      Enum.any?(rates, fn %{starts_at: since} ->
        DateTime.after?(since, starts_at) and not Date.after?(DateTime.to_date(since), newer)
      end)

    if covered?, do: write(contract, rate, starts_at, context), else: :ok
  end

  defp write_unless_equal(nil, contract, rate, starts_at, context), do: write(contract, rate, starts_at, context)

  defp write_unless_equal(%{hourly_rate: current}, contract, rate, starts_at, context) do
    if Decimal.equal?(current, rate), do: :ok, else: write(contract, rate, starts_at, context)
  end

  defp write(contract, rate, starts_at, context) do
    with {:ok, _salary} <- put(contract, rate, starts_at, context), do: :ok
  end

  # Newest first.
  defp list_rates(contract, opts), do: Payroll.list_salaries!(%{member_id: contract.member_id}, opts)

  defp in_force(rates, moment), do: Enum.find(rates, &(not DateTime.after?(&1.starts_at, moment)))
end
