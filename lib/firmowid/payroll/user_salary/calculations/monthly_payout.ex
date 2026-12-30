defmodule Firmowid.Payroll.UserSalary.Calculations.MonthlyPayout do
  @moduledoc "Calculates monthly net pay from applicable declarations and explicitly sourced payroll facts."

  use Ash.Resource.Calculation

  alias Firmowid.LocalDate
  alias Firmowid.Payroll
  alias Firmowid.Payroll.MemberPayrollInput
  alias Firmowid.Payroll.MemberPayrollInput.DropOtherYearBalances
  alias Firmowid.Payroll.PayoutCalculation
  alias Firmowid.Scope
  alias Firmowid.Timetracker

  @impl true
  def load(_query, _opts, _context) do
    [
      :id,
      :member_id,
      :hourly_rate,
      :starts_at,
      :employment_contract_id,
      member: [:birthday]
    ]
  end

  @impl true
  def calculate([], _opts, _context), do: []

  def calculate(records, _opts, context) do
    month = Date.beginning_of_month(context.arguments.month)
    member_ids = records |> Enum.map(& &1.member_id) |> Enum.uniq()
    facts = load_facts(member_ids, month, Scope.new!(context.actor, context.tenant))

    Enum.map(records, fn salary ->
      evaluate(
        facts,
        salary.member_id,
        salary,
        salary.member.birthday,
        Map.get(facts.inputs, salary.member_id)
      )
    end)
  end

  @doc "Reads what the payouts of `month` are calculated from, for the given members."
  @spec load_facts([Ash.UUID.t()], Date.t(), Scope.t()) :: map()
  def load_facts(member_ids, month, scope) do
    monthly_inputs =
      MemberPayrollInput.list!(%{salary_month: month},
        query: [filter: [member_id: [in: member_ids]]],
        scope: scope
      )

    declarations =
      %{}
      |> Payroll.list_tax_declarations!(
        query: [filter: [member_id: [in: member_ids]]],
        scope: scope
      )
      |> Enum.group_by(& &1.member_id)

    contracts =
      Payroll.list_employment_contracts!(%{},
        query: [
          filter: [
            member_id: [in: member_ids],
            starts_at: [less_than_or_equal: Date.end_of_month(month)]
          ],
          sort: [starts_at: :desc]
        ],
        scope: scope
      )

    next_month_start = month_start(Date.add(Date.end_of_month(month), 1))

    rates =
      %{}
      |> Payroll.list_salaries!(
        query: [
          filter: [member_id: [in: member_ids], starts_at: [less_than: next_month_start]],
          sort: [starts_at: :desc]
        ],
        scope: scope
      )
      |> Enum.group_by(& &1.member_id)

    hours =
      %{month: month.month, year: month.year}
      |> Timetracker.list_hours_records!(
        query: [filter: [member_id: [in: member_ids]]],
        scope: scope
      )
      |> Enum.group_by(& &1.member_id)

    %{
      month: month,
      inputs: Map.new(monthly_inputs, &{&1.member_id, &1}),
      declarations: declarations,
      contracts_by_id: Map.new(contracts, &{&1.id, &1}),
      contracts: Enum.group_by(contracts, & &1.member_id),
      rates: rates,
      hours: hours
    }
  end

  @doc """
  The contract, payout date and declaration a member's payout of the month rests on, when
  `monthly_input` holds its monthly facts.
  """
  @spec basis(map(), Ash.UUID.t(), struct() | nil) :: map()
  def basis(facts, member_id, monthly_input) do
    contract = facts.contracts |> Map.get(member_id, []) |> List.first()
    {payout_date, payout_date_basis} = payout_date(monthly_input, contract, facts.month)

    declaration =
      effective_declaration(
        Map.get(facts.declarations, member_id, []),
        payout_date
      )

    %{
      contract: contract,
      payout_date: payout_date,
      payout_date_basis: payout_date_basis,
      declaration: declaration
    }
  end

  @doc """
  Calculates a member's payout of the month from `monthly_input`, stored or not yet saved.
  `salary` is the rate in force at the end of the month, if the member has one.
  """
  @spec evaluate(map(), Ash.UUID.t(), struct() | nil, Date.t() | nil, struct() | nil) :: map()
  def evaluate(facts, member_id, salary, birthday, monthly_input) do
    month = facts.month

    %{
      contract: contract,
      payout_date: payout_date,
      payout_date_basis: payout_date_basis,
      declaration: declaration
    } =
      basis(facts, member_id, monthly_input)

    {gross, gross_missing, gross_unsupported} =
      resolve_gross(
        field(monthly_input, :gross),
        salary,
        Map.get(facts.rates, member_id, []),
        Map.get(facts.contracts_by_id, field(salary, :employment_contract_id)),
        Map.get(facts.hours, member_id, []),
        month_start(month),
        month_start(Date.add(Date.end_of_month(month), 1))
      )

    inputs = %{
      contract_type: field(contract, :contract_type),
      payout_date: payout_date,
      gross: decimal_amount(gross),
      employment_active: employment_active(contract, payout_date),
      single_payment: field(monthly_input, :single_payment),
      standard_pay: field(monthly_input, :standard_pay),
      insurance_unchanged: field(monthly_input, :insurance_unchanged),
      employer_ppk_date: field(monthly_input, :employer_ppk_date),
      employer_ppk_income: field(monthly_input, :employer_ppk_income),
      birthday: birthday
    }

    inputs = Map.merge(inputs, prior_balances(monthly_input, payout_date))

    outcome =
      declaration
      |> PayoutCalculation.calculate(inputs)
      |> add_source_reasons(
        gross_missing ++ payout_date_missing(payout_date, payout_date_basis),
        gross_unsupported
      )
      |> ask_for_payout_date(monthly_input, payout_date)

    Map.merge(outcome, %{
      month: month,
      payout_date: payout_date,
      payout_date_basis: payout_date_basis,
      gross: gross,
      gross_source: gross_source(monthly_input, gross)
    })
  end

  defp month_start(date), do: DateTime.new!(date, ~T[00:00:00], "Etc/UTC")

  defp effective_declaration(_declarations, nil), do: nil

  defp effective_declaration(declarations, %Date{} = payout_date) do
    Enum.find(declarations, fn declaration ->
      declaration.applies_from && declaration.received_on &&
        Date.compare(declaration.applies_from, payout_date) != :gt
    end)
  end

  defp payout_date(%{payout_date: %Date{} = date, payout_date_basis: basis}, _contract, _month), do: {date, basis}

  # A month without the contract's day (31 in April, 30 in February) pays on its last day.
  defp payout_date(_input, %{payout_day: day, payout_month_offset: offset} = contract, month)
       when is_integer(day) and is_integer(offset) do
    payment_month = Date.shift(month, month: offset)
    due_date = %{payment_month | day: min(day, Date.days_in_month(payment_month))}

    {planned_date(contract.contract_type, due_date), :planned}
  end

  defp payout_date(_input, _contract, _month), do: {nil, nil}

  # Pay under an employment contract due on a day off is paid on the day before (art. 85 § 3 of
  # the Labour Code). The Labour Code does not cover the other contracts. The working day before
  # the next day is the due date itself, unless that is a day off.
  defp planned_date(:uop, due_date), do: due_date |> Date.add(1) |> LocalDate.working_day_before()
  defp planned_date(_contract_type, due_date), do: due_date

  @balances [:prior_taxable_income, :prior_social_base, :prior_exempt_income]

  # Balances of an unknown year could count towards another year's limits, so they are
  # missing, not zero.
  defp prior_balances(input, payout_date) do
    if balances_year_unknown?(input, payout_date),
      do: Map.new(@balances, &{&1, nil}),
      else: Map.new(@balances, &{&1, field(input, &1)})
  end

  # Given alone, the balances would still lack a year, so the date is needed with them.
  defp ask_for_payout_date(outcome, input, payout_date) do
    if balances_year_unknown?(input, payout_date) and
         Enum.any?(@balances, &(&1 in outcome.missing)),
       do: %{outcome | missing: Enum.uniq([:payout_date | outcome.missing])},
       else: outcome
  end

  defp balances_year_unknown?(nil, _payout_date), do: false

  # Pay due on 1 January is planned for December, while the balances of a January row without
  # a date are those of the new year.
  defp balances_year_unknown?(input, payout_date) do
    balances_year = DropOtherYearBalances.year(input.payout_date, input.salary_month)
    is_nil(balances_year) or (not is_nil(payout_date) and balances_year != payout_date.year)
  end

  defp resolve_gross(%Decimal{} = gross, _salary, _rates, _contract, _hours, _month_start, _next_month_start),
    do: {Money.new!(:PLN, gross), [], []}

  defp resolve_gross(nil, salary, rates, contract, hours, month_start, next_month_start) do
    full_month_rate = rate_for_whole_month(rates, month_start)

    cond do
      rate_changed_during_month?(rates, month_start, next_month_start) ->
        {nil, [], [:rate_change]}

      non_pln_contract_salary?(contract) ->
        {nil, [], [:currency]}

      hours == [] ->
        {nil, [:gross, :hours_record], []}

      is_nil(full_month_rate) ->
        {nil, [:gross], []}

      full_month_rate.id != salary.id ->
        {nil, [:gross], []}

      not confirmed_rate?(salary, contract) ->
        {nil, [:gross], []}

      true ->
        [hours_record] = hours

        gross =
          salary.hourly_rate
          |> Decimal.mult(hours_record.number_of_hours)
          |> Decimal.round(2, :half_up)

        {Money.new!(:PLN, gross), [], []}
    end
  end

  defp rate_changed_during_month?(rates, month_start, next_month_start) do
    Enum.any?(rates, fn rate ->
      DateTime.after?(rate.starts_at, month_start) and
        DateTime.before?(rate.starts_at, next_month_start)
    end)
  end

  defp rate_for_whole_month(rates, month_start) do
    Enum.find(rates, &(DateTime.compare(&1.starts_at, month_start) != :gt))
  end

  defp confirmed_rate?(salary, nil), do: is_nil(field(salary, :employment_contract_id))

  defp confirmed_rate?(salary, contract) do
    is_nil(field(salary, :employment_contract_id)) or
      Map.get(contract, :hourly_rate_confirmed) == true
  end

  defp non_pln_contract_salary?(%{salary: %Money{} = contract_salary}),
    do: Money.to_currency_code(contract_salary) != :PLN

  defp non_pln_contract_salary?(_contract), do: false

  defp employment_active(%{status: :active, starts_at: starts_at}, %Date{} = payout_date),
    do: Date.compare(starts_at, payout_date) != :gt

  defp employment_active(%{status: status}, _date) when status != :active, do: false
  defp employment_active(_contract, _date), do: nil

  defp payout_date_missing(%Date{}, nil), do: [:payout_date_basis]

  defp payout_date_missing(_date, _basis), do: []

  defp decimal_amount(%Money{} = money), do: Money.to_decimal(money)
  defp decimal_amount(nil), do: nil

  defp gross_source(_input, nil), do: nil
  defp gross_source(%{gross: %Decimal{}}, _gross), do: :payroll_data
  defp gross_source(_input, %Money{}), do: :timesheet

  defp add_source_reasons(outcome, missing, unsupported) do
    missing = Enum.uniq(outcome.missing ++ missing)
    unsupported = Enum.uniq(outcome.unsupported ++ unsupported)

    status =
      cond do
        unsupported != [] -> :unsupported
        missing != [] -> :incomplete
        true -> outcome.status
      end

    %{
      outcome
      | status: status,
        missing: missing,
        unsupported: unsupported,
        result: if(status == :calculated, do: outcome.result)
    }
  end

  defp field(nil, _field), do: nil
  defp field(record, field), do: Map.get(record, field)
end
