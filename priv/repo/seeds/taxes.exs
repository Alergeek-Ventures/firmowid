# credo:disable-for-this-file Credo.Check.Readability.Specs
defmodule Firmowid.Seeds.Taxes do
  @moduledoc """
  Seeds for taxes and ZUS: Biuro Cyfrowe paid them in each of the last three months, and this month
  ZUS but not VAT yet; every organization has the payments the tax forecast expects.
  """

  alias Firmowid.Core.Organization
  alias Firmowid.Seeds.Helpers
  alias Firmowid.SystemActor
  alias Firmowid.Taxes

  # Made-up accounts: the NBP parts 60000002026 (ZUS contributions) and 10100071222 (tax
  # micro-account) after the check digits.
  @zus_account "PL12600000020262000123456789"
  @tax_account "PL12101000712222000123456789"

  def seed!(%{bytecraft: bytecraft, bank_accounts: banks}) do
    this_month = Helpers.date_this_month(min(Helpers.today().day, 10))

    for {date, amount} <- [
          {this_month, "-3112.47"},
          {Helpers.date_months_ago(1, 10), "-3098.10"},
          {Helpers.date_months_ago(2, 10), "-3121.85"},
          {Helpers.date_months_ago(3, 10), "-3098.10"}
        ],
        do:
          seed_transfer(
            bytecraft,
            banks,
            date,
            amount,
            "Zakład Ubezpieczeń Społecznych",
            @zus_account,
            "Składki ZUS"
          )

    for {months, amount} <- [{1, "-4031"}, {2, "-3870"}, {3, "-3655"}] do
      date = Helpers.date_months_ago(months, 25)
      period = date |> Date.shift(month: -1) |> Calendar.strftime("%yM%m")

      seed_transfer(
        bytecraft,
        banks,
        date,
        amount,
        "Urząd Skarbowy",
        @tax_account,
        "/TI/N6161525811/OKR/#{period}/SFP/VAT-7/"
      )
    end

    Organization |> Ash.read!(authorize?: false) |> Enum.each(&save_forecasts/1)
  end

  defp seed_transfer(bytecraft, banks, date, amount, creditor_name, creditor_account, title) do
    Helpers.seed_transaction!(
      %{
        internal_transaction_id: "levy_#{creditor_account}_#{date}",
        bank_account_id: banks.pln.id,
        amount: Helpers.money!("PLN", amount),
        booking_date: date,
        creditor_name: creditor_name,
        creditor_account: creditor_account,
        debtor_name: "Biuro Cyfrowe sp. z o.o.",
        debtor_account: "PL61105000997603123456789012",
        skip_invoicing: true,
        remittance_information_unstructured: title
      },
      bytecraft.id
    )
  end

  # The payments of this month as they were expected on its first day, then recalculated for today:
  # a payment past its date is recalculated, but not added.
  defp save_forecasts(organization) do
    scope = %Firmowid.Scope{
      actor: %SystemActor{org_id: organization.id, role: :tax_forecaster},
      tenant: organization.id
    }

    for today <- [Date.beginning_of_month(Helpers.today()), Helpers.today()],
        do: Taxes.save_tax_forecasts!(%{}, scope: scope, private_arguments: %{today: today})
  end
end
