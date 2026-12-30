defmodule Firmowid.Payroll.PayoutQuestions do
  @moduledoc """
  Which monthly facts a payout asks about, and what is still missing for it.

  The form that enters the facts and the count of missing ones both read this, so a question
  is counted exactly when it is asked.
  """

  alias Firmowid.Payroll.PayoutCalculation

  @balances [:prior_taxable_income, :prior_social_base, :prior_exempt_income]
  @declaration_gaps [
    :applicable_declaration,
    :received_on,
    :applies_from,
    :tax_residency,
    :pit2,
    :pit0,
    :tax_mode,
    :preferential,
    :copyright_costs,
    :ppk,
    :ppk_employee_rate,
    :request_year,
    :employee_costs,
    :youth_relief,
    :student,
    :student_until,
    :other_employment,
    :own_employer,
    :sickness
  ]

  @doc "The opening balances of a payout's year."
  @spec balances() :: [atom()]
  def balances, do: @balances

  @doc """
  The monthly facts to ask about for this contract type, declaration (or `nil` when none
  covers the payout), date of birth and payout date.

  Without a declaration, or with one that leaves something open, a fact the contract type may
  need is asked already, unless what is known rules it out, so that no question appears later.
  """
  @spec asked(atom() | nil, struct() | nil, Date.t() | nil, Date.t()) :: [atom()]
  def asked(:b2b, _declaration, _birthday, _date), do: []

  def asked(contract_type, declaration, birthday, date) do
    insurance = if contract_type == :uz, do: [:insurance_unchanged], else: []

    [:single_payment, :standard_pay, :employer_ppk_income] ++
      insurance ++ asked_balances(contract_type, declaration, birthday, date)
  end

  # Asks the calculation itself, with what is not known filled in so as to need the most.
  defp asked_balances(contract_type, declaration, birthday, date) do
    most_demanding = %{
      tax_mode: :standard,
      youth_relief: :apply,
      student: false,
      student_until: Date.add(date, -1),
      other_employment: :none
    }

    known =
      declaration
      |> Kernel.||(%{})
      |> Map.take(Map.keys(most_demanding))
      |> Map.reject(fn {_field, value} -> is_nil(value) end)

    inputs =
      @balances
      |> Map.new(&{&1, nil})
      |> Map.merge(%{
        contract_type: contract_type,
        payout_date: date,
        gross: nil,
        employment_active: nil,
        single_payment: nil,
        standard_pay: nil,
        insurance_unchanged: nil,
        employer_ppk_date: nil,
        employer_ppk_income: nil,
        birthday: birthday || Date.shift(date, year: -20)
      })

    missing = PayoutCalculation.calculate(Map.merge(most_demanding, known), inputs).missing

    Enum.filter(@balances, &(&1 in missing))
  end

  @doc """
  Whether the payout depends on the member's age: it does for a contract of mandate, and for an
  employment contract unless the declaration waives the relief for the young.
  """
  @spec birthday_needed?(atom() | nil, struct() | nil) :: boolean()
  def birthday_needed?(:uz, _declaration), do: true
  def birthday_needed?(:uop, %{youth_relief: :waived}), do: false
  def birthday_needed?(:uop, _declaration), do: true
  def birthday_needed?(_contract_type, _declaration), do: false

  @doc """
  What is still missing from a payout, each thing once.

  `outcome` is the calculation of the facts as they stand, `asked` the result of `asked/4`,
  `facts` their monthly values. `context` says what the other records lack:
  `:active_contract?`, `:birthday_missing?`, `:bank_account?`, `:rate?` and `:name?`, and in
  `:ppk_transfer?` whether a contribution is said to be transferred, its amount typed or not.
  """
  @spec missing(map(), [atom()], map(), map()) :: [atom()]
  def missing(outcome, asked, facts, context) do
    reasons = outcome.missing

    # Without a gross typed, a rate changed during the month only means the gross is needed.
    gross? =
      Enum.any?([:gross, :hours_record], &(&1 in reasons)) or :rate_change in outcome.unsupported

    unanswered = Enum.filter(asked, &is_nil(Map.get(facts, &1)))

    from_calculation =
      Enum.flat_map(reasons, fn
        reason when reason in [:gross, :hours_record] ->
          []

        reason when reason in @declaration_gaps ->
          [:declaration]

        # With an active contract, only the payout date it is judged on is missing.
        :employment_active ->
          if context.active_contract?, do: [], else: [:employment_active]

        # Asked or not is decided by `asked/4`.
        reason
        when reason in [
               :single_payment,
               :standard_pay,
               :insurance_unchanged,
               :employer_ppk_income
             ] ->
          []

        reason when reason in @balances ->
          []

        # A date the schedule gives is on screen. It is asked for only so that balances of an
        # unknown year can count, and those are counted as facts of their own.
        :payout_date ->
          if outcome.payout_date, do: [], else: [:payout_date]

        reason ->
          [reason]
      end)

    from_records =
      for {present?, item} <- [
            {context.bank_account?, :bank_account},
            {context.rate?, :rate},
            {context.name?, :name}
          ],
          not present?,
          do: item

    # The calculation names these only once there is a declaration.
    also =
      for {true, item} <- [
            {transfer_date_missing?(facts, context), :employer_ppk_date},
            {context.birthday_missing?, :birthday}
          ],
          do: item

    gross = if gross?, do: [:gross], else: []

    Enum.uniq(gross ++ unanswered ++ from_calculation ++ also ++ from_records)
  end

  defp transfer_date_missing?(facts, %{ppk_transfer?: true}), do: is_nil(Map.get(facts, :employer_ppk_date))

  defp transfer_date_missing?(%{employer_ppk_income: %Decimal{} = amount, employer_ppk_date: nil}, _context),
    do: Decimal.compare(amount, 0) == :gt

  defp transfer_date_missing?(_facts, _context), do: false
end
