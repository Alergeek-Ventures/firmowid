defmodule Firmowid.Taxes do
  @moduledoc """
  Ash domain for how the company is taxed: per tax year, the VAT period, CIT
  settings, the ZUS accident insurance rate and the owners who pay their own
  income tax and ZUS on its profit.
  """
  use Ash.Domain, extensions: [AshAi]

  alias Ash.Resource.Info
  alias Firmowid.Taxes.Partner
  alias Firmowid.Taxes.TaxYear
  alias Firmowid.Taxes.TaxYear.Changes.FitLegalForm

  # The partners argument is a plain map to the tools, so their descriptions list its fields.
  @partner_fields "Each partner: member_id (from list_members or list_tax_years), profit_share in percent, " <>
                    "income_tax (tax_scale, flat_tax or lump_sum), lump_sum_rate in percent (one of " <>
                    Enum.map_join(
                      Partner.lump_sum_rates(),
                      ", ",
                      &Decimal.to_string/1
                    ) <>
                    "; only with lump_sum, null otherwise), pit_advances (monthly or quarterly), social_insurance " <>
                    "(start_relief, preferential, small_plus, full or none) and voluntary_sickness (true or false; " <>
                    "false with start_relief or none). A limited company has no partners ([]), a sole " <>
                    "proprietorship exactly one with profit_share 100, a civil partnership at least two whose " <>
                    "shares add up to 100. "

  tools do
    tool :list_tax_years, TaxYear, :list do
      annotations title: "List tax settings",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List how the company is taxed in each saved year: legal_form, the organization's current " <>
                    "legal form (sole_proprietorship, " <>
                    "civil_partnership or limited_company), vat_period (nil outside VAT), the CIT rate and advances " <>
                    "of a limited company, the accident insurance rate in percent, and the partners who pay their " <>
                    "own income tax and ZUS: member_id, profit_share in percent, income_tax, lump_sum_rate, " <>
                    "pit_advances, social_insurance and voluntary_sickness. An empty list means nothing is set yet. " <>
                    "The settings are entered and confirmed by an admin in the company settings. Changes nothing."

      load [:legal_form, :partners]
    end

    tool :suggest_tax_settings, TaxYear, :suggest_settings do
      annotations title: "Suggest tax settings",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Suggest a year's vat_period, cit_advances, income_tax and pit_advances from the transfers to " <>
                    "the company's tax micro-account: the period (month or quarter) and form symbol in their titles. " <>
                    "Each suggestion has the year whose transfers it comes from (the year before when the year has " <>
                    "none) and how many transfers it counts. Income tax suggestions only fit a sole proprietorship, " <>
                    "whose owner pays from the company account. For a sole proprietorship with its one owner saved " <>
                    "in the year, also social_insurance and voluntary_sickness (from the ZUS transfers, each month's " <>
                    "total equal to the contributions that setting makes, to the grosz) and lump_sum_rate (from lump " <>
                    "sum advances, equal within 1 zł, only when the saved income tax is the lump sum); each needs two " <>
                    "matching months or periods and no other setting matching as often. value is a word, true/false " <>
                    "(voluntary_sickness) or the rate in percent (lump_sum_rate). Not binding: say they are based " <>
                    "on the transactions; an admin confirms them by saving the year in the company settings. " <>
                    "Changes nothing."
    end

    tool :create_tax_year, TaxYear, :create do
      annotations title: "Save tax settings of a new year",
                  read_only_hint: false,
                  destructive_hint: false,
                  open_world_hint: false

      description "Save how the company is taxed in a year that list_tax_years does not have; use update_tax_year " <>
                    "for one it has. Take the values from suggest_tax_settings, a saved year or the user, and ask " <>
                    "the user for any that none of them gives: never guess. cit_rate and cit_advances only for a " <>
                    "limited company, vat_period only for a VAT payer; null otherwise. accident_insurance_rate is " <>
                    "1.67 unless the user has another rate from ZUS. " <>
                    @partner_fields <>
                    "Saving recalculates the forecast of taxes and ZUS. Only an admin can save it."

      select [:id, :year, :vat_period, :cit_rate, :cit_advances, :accident_insurance_rate]
    end

    tool :update_tax_year, TaxYear, :update do
      annotations title: "Change tax settings of a saved year",
                  read_only_hint: false,
                  destructive_hint: true,
                  open_world_hint: false

      description "Replace how the company is taxed in a saved year. Pass the id from list_tax_years and every " <>
                    "setting: the ones that change with the new value, the rest with the saved one. Take new values " <>
                    "from suggest_tax_settings or the user, never guess. partners is the complete list: a partner " <>
                    "left out is removed from the year. " <>
                    @partner_fields <>
                    "Saving recalculates the forecast of taxes and ZUS. Only an admin can save it."

      select [:id, :year, :vat_period, :cit_rate, :cit_advances, :accident_insurance_rate]
    end

    tool :forecast_taxes, TaxYear, :forecast do
      annotations title: "Forecast taxes and ZUS",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Forecast a year's tax and ZUS payments from the saved tax settings and the invoices and bank " <>
                    "transactions Firmowid has. An estimate to plan cash, not a tax return: say so. One item per " <>
                    "period: kind, period, period_start, period_end, amount in PLN, due_date, description, " <>
                    "member_id and details, the figures the amount comes from; use details to explain an amount. " <>
                    "The period that is still running includes the typical rest of the period, and the periods " <>
                    "ahead the typical month, both taken from the previous three months, so their amounts are " <>
                    "for the whole period and not only for the documents dated so far; the forecast looks " <>
                    "ahead to the end of the second month after today's, later periods count the documents " <>
                    "only; details projected_output_vat and projected_input_vat (vat) and " <>
                    "projected_revenue and projected_costs (cit, pit) say how much of the figure is that " <>
                    "expectation (zero for a period without any). " <>
                    "vat: for a VAT payer with a saved vat_period; details output_vat, input_vat, carried_over, " <>
                    "refunded. carried_over is the surplus input VAT from earlier periods, deducted first, " <>
                    "already lowered by refunded: the VAT refunds from a tax office (incoming transfers from " <>
                    "Urząd Skarbowy titled with VAT) booked in the period. A period with more input than " <>
                    "output VAT pays 0 and carries the surplus forward. " <>
                    "cit: advances of a limited company with a saved CIT rate and advance form (none for " <>
                    "simplified advances); cumulative from 1 January: details revenue, costs, income, tax " <>
                    "(on the whole income so far), advances_before, rate in percent; revenue includes transfer_revenue. " <>
                    "pit and zus: per partner of a sole proprietorship or civil partnership, member_id is the " <>
                    "partner (see list_tax_years); pit details revenue, transfer_revenue (the part of revenue " <>
                    "from incoming transfers without an invoice), costs, income (the partner's share, " <>
                    "cumulative), social_deducted, health_deducted, tax_base, tax, advances_before, income_tax, " <>
                    "rate (nil on the tax scale), rates_year, health_rates_year; zus is monthly, details pension, " <>
                    "disability, accident, sickness, labour_fund, health, social_base, health_base, rates_year, " <>
                    "health_rates_year. rates_year is the year whose announced amounts the social contributions and " <>
                    "limits use, health_rates_year the one of the health contribution; when either is not the " <>
                    "period's year, Firmowid does not have the amounts of that year and the figure is an estimate " <>
                    "with the other year's (the description of zus says so too), unless typical_payment replaced " <>
                    "it: tell the user. The lump-sum health amounts are announced only at the end of January. " <>
                    "details documents_amount and typical_payment are present only when amount is the median " <>
                    "of the last three payments of that kind (transfers to the tax micro-account or to ZUS; only " <>
                    "the periods due on or after the booking date of the earliest transaction count, so for a " <>
                    "recent bank history the median of two (their mean) or of one, and none without any) " <>
                    "instead of what the documents gave: for a period not past due and within the look-ahead, " <>
                    "when the documents did not track the payments (the forecasts of those last three periods " <>
                    "were not within 1.5 times of the three sums paid) and the documents' amount is not within " <>
                    "1.5 times of that median, so too low as for a company that does not issue its invoices in " <>
                    "Firmowid, or too high as from wrong settings; documents_amount is what the documents gave. " <>
                    "A year without saved settings is forecast with those of the latest saved year before it; " <>
                    "without any saved year the vat_period that suggest_tax_settings gives (from the transfers " <>
                    "to the tax micro-account) lets a VAT payer's VAT be forecast from the documents, nothing is " <>
                    "saved, and cit, pit and zus come from the payments alone as their rate, owners and ZUS " <>
                    "settings are unknown. " <>
                    "A kind that the settings do not forecast at all (no saved year, ZUS of a limited company, " <>
                    "simplified CIT advances, unknown legal form) is forecast from the payments alone: the " <>
                    "frequency of its latest paid period, one item per period of the year not past due, within " <>
                    "the look-ahead and not paid yet, amount the median of the last three payments, member_id " <>
                    "empty (the organization's total) and only typical_payment in details; ZUS of a limited " <>
                    "company is due on the 15th. " <>
                    "vat and cit details also have cost_invoices_without_vat, the cost invoices up to the period " <>
                    "without a VAT amount: they bring no input VAT and count at their gross amount in CIT costs. " <>
                    "vat details margin_scheme_invoices counts the sales invoices under the VAT margin scheme whose VAT " <>
                    "on the margin is not in the amount, as they do not state it; for a period not over yet also those " <>
                    "of the last three months, which its projection is made from. Above zero the VAT is higher than " <>
                    "the forecast, unless typical_payment replaced it: say so. Income taxes count these invoices gross. " <>
                    "Simplifications: revenue is issued invoices net of VAT plus incoming transfers without an invoice " <>
                    "that the analysis put into a revenue category (not from a tax office or ZUS, between own " <>
                    "accounts, unclassified or other_income), at their gross amount: a VAT payer's revenue " <>
                    "is overstated by the VAT in them, and the VAT of such sales is not forecast; " <>
                    "costs are cost invoices net of VAT, " <>
                    "salary and business trip transfers and skipped outgoing transfers that the analysis put into a cost " <>
                    "category (not taxes or other, ZUS of owners or transfers between own accounts; " <>
                    "unclassified transfers are not costs); no depreciation, reliefs or losses of earlier years; " <>
                    "PIT deducts contributions in the month they are for, not when paid; VAT " <>
                    "surplus is carried forward and lowered by refunds, not refunded itself. Changes nothing."
    end

    tool :list_tax_payments, TaxYear, :payments_of_month do
      annotations title: "List taxes and ZUS to pay in a month",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Answer what the company still has to pay to the tax office and ZUS in a month (the current one " <>
                    "by default), until when, and whether the transfer is already visible. payments: one per tax, " <>
                    "period and partner due that month, with expected_amount, an estimate to be given as \"about\" " <>
                    "in whole zlotys, and amount_from: documents (invoices and transfers in Firmowid) or " <>
                    "past_payments (the median of the last three payments). With entered_by_hand the amount is what " <>
                    "a person gave, for example from the accountant: tell it exactly, not as \"about\"; " <>
                    "automatic_amount is what Firmowid had calculated. transfer seen comes with paid_amount and " <>
                    "paid_on: say when they differ from the estimate; without expected_amount the forecast ended " <>
                    "with the transfer, so tell what was paid, not that it was enough. not_seen means no transfer " <>
                    "until bank_fetched_on, so name that day; unknown means Firmowid cannot tell, as no PLN account " <>
                    "is connected or accounts_behind have stopped synchronizing or have not been fetched lately: never " <>
                    "call such a payment unpaid. " <>
                    "other_transfers are the rest that went to the tax office or ZUS that month: mention one that " <>
                    "may belong to a listed payment, as something to check. Not counted: income tax withheld from " <>
                    "salaries and other payouts, employees' ZUS unless past_payments include it, annual returns, and VAT " <>
                    "on the margin of margin scheme sales, which the description of the payment then says. " <>
                    "Partners of a civil partnership often pay PIT and ZUS from private accounts, which Firmowid " <>
                    "does not see. A missing tax or ZUS means that it is not forecast, or that a person set it to " <>
                    "zero or moved it to another month, not that nothing is due: one estimated from past payments " <>
                    "alone, without tax settings, leaves the list the day after its due date. The forecast reaches " <>
                    "the end of the second month after today's. forecast_taxes explains an amount. Requires an " <>
                    "administrator. Changes nothing."
    end
  end

  resources do
    resource TaxYear do
      define :get_tax_year, action: :read, get_by: [:year]
      define :list_tax_years, action: :list
      define :create_tax_year, action: :create
      define :update_tax_year, action: :update
      define :suggest_tax_settings, action: :suggest_settings, args: [:year]
      define :forecast_taxes, action: :forecast, args: [:year]
      define :list_tax_payments, action: :payments_of_month
      define :save_tax_forecasts, action: :save_forecasts
    end

    resource Partner
  end

  authorization do
    authorize :by_default
    require_actor? true
  end

  @doc """
  Returns the suggestions from `suggest_tax_settings/2` that wait for an admin's
  confirmation: those for settings the year does not have yet, and those that
  contradict the saved year with transfers synced after it was last saved. Saving
  the year confirms them, so a contradiction comes back only with new transfers.
  Only the settings of the legal form and VAT status count; `tax_year` needs its
  partners loaded.
  """
  @spec pending_suggestions([map()], TaxYear.t() | nil, Firmowid.Core.Organization.t()) :: [map()]
  def pending_suggestions(suggestions, tax_year, organization) do
    Enum.filter(suggestions, &(applies?(&1.setting, organization) and pending?(&1, tax_year)))
  end

  defp applies?(:vat_period, organization), do: organization.is_vat_payer
  defp applies?(:cit_advances, organization), do: organization.legal_form == :limited_company

  # The owner of a sole proprietorship pays income tax and ZUS from the company account; partners of
  # a civil partnership usually pay their own from private ones, so their transfers say nothing.
  defp applies?(_income_tax, organization), do: organization.legal_form == :sole_proprietorship

  defp pending?(_suggestion, nil), do: true

  defp pending?(suggestion, tax_year) do
    case saved_value(tax_year, suggestion.setting) do
      nil ->
        true

      value ->
        not same_value?(value, suggestion.value) and
          DateTime.after?(suggestion.latest_transfer_at, tax_year.updated_at)
    end
  end

  # ZUS reliefs with a time limit: a new year may begin after one has ended.
  @temporary_reliefs [:start_relief, :preferential, :small_plus]

  @doc """
  Whether the year's settings can be saved unchanged for the next one: they still fit the company's
  legal form and VAT status, and no partner uses a ZUS relief that ends after some time.
  `tax_year` needs its partners and legal form loaded.
  """
  @spec repeatable?(TaxYear.t(), Ash.Scope.t()) :: boolean()
  def repeatable?(tax_year, scope) do
    changeset = changeset_to_create_tax_year(next_year_params(tax_year), scope: scope)

    changeset.valid? and
      FitLegalForm.partners_error(tax_year.legal_form, tax_year.partners) == nil and
      not Enum.any?(tax_year.partners, &(&1.social_insurance in @temporary_reliefs))
  end

  @doc """
  The year's settings and partners as the parameters of `create_tax_year/2` for the next year.
  """
  @spec next_year_params(TaxYear.t()) :: map()
  def next_year_params(tax_year) do
    tax_year
    |> Map.take(accepted(TaxYear))
    |> Map.merge(%{
      year: tax_year.year + 1,
      partners: Enum.map(tax_year.partners, &Map.take(&1, accepted(Partner)))
    })
  end

  defp accepted(resource), do: Info.action(resource, :create).accept

  # A rate is a decimal, and 12 and 12.0 are the same one.
  defp same_value?(%Decimal{} = saved, %Decimal{} = suggested), do: Decimal.eq?(saved, suggested)
  defp same_value?(saved, suggested), do: saved == suggested

  @doc """
  The value the year has saved for a setting that `suggest_tax_settings/2` can
  suggest, nil when it has none. The owner's settings need the year's partners
  loaded, and exist only while the year has one owner.
  """
  @spec saved_value(TaxYear.t(), atom()) :: term()
  def saved_value(tax_year, setting) when setting in [:vat_period, :cit_advances], do: Map.fetch!(tax_year, setting)

  # A year saved under another legal form has no owner yet.
  def saved_value(%TaxYear{partners: [owner]}, setting), do: Map.fetch!(owner, setting)
  def saved_value(%TaxYear{partners: _partners}, _setting), do: nil
end
