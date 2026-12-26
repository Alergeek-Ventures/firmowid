defmodule Firmowid.Taxes.TaxYear.Actions.PaymentsOfMonth do
  @moduledoc """
  Lists the tax and ZUS payments due in a month with what the bank shows of them: the expected
  transactions the forecast keeps (so the amounts are those of the inbox), each with the transfer
  linked to it or, as in the inbox, the one that looks like it
  (`Firmowid.Taxes.Forecast.LevyTransfers`).

  A missing transfer means "not paid" only as far as the bank was fetched, so the answer says until
  when it was and turns to `:unknown` when a connected PLN account is behind.

  A kind forecast from past payments alone, such as the ZUS of a limited company, leaves the forecast
  as soon as its transfer arrives, so a transfer of a period due in the month is told as a payment
  of its own, without an expected amount.
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Analysis
  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.Taxes
  alias Firmowid.Taxes.Forecast.Expectations
  alias Firmowid.Taxes.Forecast.LevyTransfers
  alias Firmowid.Taxes.Forecast.Payments

  # Accounts are fetched every two days (the schedule of `BankAccount`), so a third day is a delay.
  @fetched_within_days 3

  @impl true
  def run(input, _opts, context) do
    today = input.arguments.today
    # An argument the caller leaves out is missing, not nil.
    month = Date.beginning_of_month(input.arguments[:month] || today)
    scope = %Scope{actor: context.actor, tenant: context.tenant}

    expected =
      %{forecast: true, date_from: month, date_to: Date.end_of_month(month)}
      |> Finances.list_expected_transactions!(
        scope: scope,
        load: [transactions: [:amount, :booking_date]],
        query: [sort: [date: :asc, id: :asc]]
      )
      |> Enum.reject(&ExpectedTransaction.nothing_to_pay?/1)

    transfers = transfers(expected, scope, today)
    accounts = accounts(scope, today)
    forecasts = forecasts(expected, scope, today)
    keys = MapSet.new(expected, &period_key/1)
    due = due_periods(month)

    # A tax may be paid before the month it is due in.
    {paid, others} =
      month
      |> Date.shift(month: -1)
      |> unused_transfers(month, transfers, scope, today)
      |> Enum.split_with(&(paid_period(&1) in due and &1.pays not in keys))

    others = Enum.reject(others, &Date.before?(&1.booking_date, month))

    {:ok,
     %{
       month: month,
       payments:
         Enum.map(expected, &payment(&1, transfers[&1.id], forecasts, accounts)) ++
           paid_payments(paid),
       other_transfers: others,
       bank_fetched_on: accounts.fetched_on,
       accounts_behind: accounts.behind
     }}
  end

  # By the payment's id: the transfers linked to it, or the one that looks like it.
  defp transfers(expected, scope, today) do
    {linked, open} = Enum.split_with(expected, &(&1.transactions != []))

    refused =
      for %{until: nil, item_id: id} <- Core.list_inbox_snoozes!(scope: scope),
          into: MapSet.new(),
          do: id

    open
    |> LevyTransfers.match(refused, scope, today)
    |> Map.new(fn {id, transfer} -> {id, [transfer]} end)
    |> Map.merge(Map.new(linked, &{&1.id, &1.transactions}))
  end

  # Without the owner, as `Payments.period_key/1` of a transfer.
  defp period_key(expected), do: expected.forecast_key |> String.split(":") |> Enum.take(2) |> Enum.join(":")

  defp payment(expected, transfers, forecasts, accounts) do
    [kind, period | _owner] = String.split(expected.forecast_key, ":")
    by_hand? = ExpectedTransaction.amount_entered_by_hand?(expected)

    %{
      expected_transaction_id: expected.id,
      kind: String.to_existing_atom(kind),
      period: period,
      description: expected.description,
      due_date: expected.date,
      expected_amount: paid(expected),
      amount_from:
        if(by_hand?,
          do: :entered_by_hand,
          else: amount_from(forecasts[expected.forecast_key], paid(expected))
        ),
      automatic_amount: if(by_hand?, do: paid(%{amount: expected.automatic_amount})),
      transfer: transfer_status(transfers, accounts),
      paid_amount: transfers && transfers |> Enum.map(&paid/1) |> Enum.reduce(&Decimal.add/2),
      paid_on: transfers && transfers |> Enum.map(& &1.booking_date) |> Enum.max(Date)
    }
  end

  defp transfer_status([_ | _], _accounts), do: :seen
  defp transfer_status(nil, %{fetched_on: %Date{}, behind: []}), do: :not_seen
  defp transfer_status(nil, _behind), do: :unknown

  # The transfers of a period the forecast no longer has, by period.
  defp paid_payments(transfers) do
    transfers
    |> Enum.group_by(& &1.pays)
    |> Enum.map(fn {pays, transfers} ->
      [kind, period] = String.split(pays, ":")

      %{
        expected_transaction_id: nil,
        kind: String.to_existing_atom(kind),
        period: period,
        description: nil,
        due_date: nil,
        expected_amount: nil,
        amount_from: nil,
        automatic_amount: nil,
        transfer: :seen,
        paid_amount: transfers |> Enum.map(& &1.amount) |> Enum.reduce(&Decimal.add/2),
        paid_on: transfers |> Enum.map(& &1.booking_date) |> Enum.max(Date)
      }
    end)
  end

  defp paid_period(%{pays: nil}), do: nil
  defp paid_period(%{pays: pays}), do: pays |> String.split(":") |> List.last()

  # The periods whose taxes and ZUS are due in `month`: the day differs, but all are due in the month
  # after their month or quarter, December and the fourth quarter included.
  #
  #   * VAT, by the 25th: https://www.biznes.gov.pl/pl/portal/00232
  #   * PIT advances and the lump sum, by the 20th:
  #     https://www.podatki.gov.pl/dzialalnosc-gospodarcza/forma-opodatkowania
  #   * CIT advances, by the 20th (art. 25 sec. 1a and 1c of the CIT Act):
  #     https://isap.sejm.gov.pl/isap.nsf/download.xsp/WDU19920210086/U/D19920086Lj.pdf
  #   * ZUS, by the 5th, 15th or 20th depending on the payer (art. 47 sec. 1 of the social insurance Act):
  #     https://www.zus.pl/baza-wiedzy/skladki-wskazniki-odsetki/skladki/terminy-rozliczania-i-oplacania-skladek-na-ubezpieczenia-spoleczne
  #
  # A transfer of any other period, such as a late one or a VAT quarter paid in another month, is one
  # of `other_transfers` of the month it was booked in. Compared as text, since the period in a
  # transfer's title may be one that does not exist, such as `2026-13`.
  defp due_periods(month) do
    last = Date.shift(month, month: -1)
    monthly = Calendar.strftime(last, "%Y-%m")

    if rem(last.month, 3) == 0,
      do: [monthly, "#{last.year}-Q#{div(last.month, 3)}"],
      else: [monthly]
  end

  # Null when the forecast gives another amount by now, so it does not tell where the saved one came from.
  defp amount_from(nil, _expected), do: nil

  defp amount_from(forecast, expected) do
    cond do
      not Decimal.eq?(forecast.amount, expected) -> nil
      is_map_key(forecast.details, :typical_payment) -> :past_payments
      true -> :documents
    end
  end

  # Amounts of the periods that end in the year before are due in January, so two years may matter.
  defp forecasts(expected, scope, today) do
    expected
    |> Enum.map(&Expectations.year_of(&1.forecast_key))
    |> Enum.uniq()
    |> Enum.flat_map(&Taxes.forecast_taxes!(&1, scope: scope, private_arguments: %{today: today}))
    |> Map.new(&{Expectations.key(&1), &1})
  end

  # Those of no expected payment: of another period, withholding tax (PIT-4), a further instalment,
  # one whose title does not tell, or one that already left the forecast.
  defp unused_transfers(from, month, transfers, scope, today) do
    used = for {_id, transfers} <- transfers, %{id: id} <- transfers, into: MapSet.new(), do: id
    last = Enum.min([Date.end_of_month(month), today], Date)

    [:taxes, :payroll]
    |> Enum.flat_map(&Payments.transfers_to(&1, from, last, scope: scope))
    |> Enum.reject(&(&1.id in used))
    |> Enum.sort_by(& &1.booking_date, Date)
    |> Enum.map(fn transfer ->
      %{
        transaction_id: transfer.id,
        to: if(Analysis.public_levy(transfer) == :payroll, do: :zus, else: :tax_office),
        pays: Payments.period_key(transfer),
        amount: paid(transfer),
        booking_date: transfer.booking_date,
        title: transfer.remittance_information_unstructured
      }
    end)
  end

  # Taxes and ZUS are paid in PLN.
  defp accounts(scope, today) do
    accounts =
      [scope: scope, load: [:latest_successful_sync_at]]
      |> Finances.list_bank_accounts!()
      |> Enum.filter(&(&1.gocardless_id && &1.currency == "PLN"))
      |> Enum.map(&{&1.name || &1.institution_name || &1.iban, fetched_on(&1.latest_successful_sync_at)})

    days = Enum.map(accounts, &elem(&1, 1))
    since = Date.add(today, -@fetched_within_days)

    %{
      fetched_on: if(days != [] and nil not in days, do: Enum.min(days, Date)),
      behind: for({name, day} <- accounts, day == nil or Date.before?(day, since), do: name)
    }
  end

  defp fetched_on(nil), do: nil
  defp fetched_on(moment), do: LocalDate.of(moment)

  defp paid(%{amount: amount}), do: amount |> Money.to_decimal() |> Decimal.abs()
end
