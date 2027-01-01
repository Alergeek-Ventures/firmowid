defmodule Firmowid.Invoicing.Actions.ListPayables do
  @moduledoc """
  Lists what the company has to pay in the coming days: the open cost invoices of
  `Firmowid.Invoicing.CostInvoiceTransfers`, with everything a transfer needs and what to check
  before it is sent.

  An invoice is paid only once its bank transaction is matched, so one past its due date is
  "unconfirmed", not overdue: the transfer may have left an account Firmowid does not see, or after
  the bank was last fetched. The answer therefore says how recent the bank and KSeF data are.
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Finances.BankDataGap
  alias Firmowid.Finances.BatchTransfer
  alias Firmowid.Invoicing.CostInvoiceTransfers
  alias Firmowid.Ksef
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation
  alias FirmowidWeb.Transfers.Utilities.Navigation, as: TransfersNavigation

  # Older ones are mostly paid some other way.
  @recent_days 60
  # Oban keeps the jobs the fetch is read from for that long.
  @ksef_days 30

  @impl true
  def run(input, _opts, context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}
    today = input.arguments.today
    last = Date.add(today, input.arguments.days)
    first = Date.add(today, -@recent_days)

    {older, recent} =
      scope
      |> CostInvoiceTransfers.list()
      # A copy is told by the better one.
      |> Enum.reject(&(&1.repeated == :copy or Date.after?(&1.due_on, last)))
      |> Enum.reverse()
      |> Enum.split_with(&Date.before?(&1.due_on, first))

    accounts = BankDataGap.connected_accounts(scope)

    {:ok,
     %{
       payables: Enum.map(recent, &payable(&1, today)),
       totals: totals(recent),
       older_unconfirmed_count: length(older),
       bank_connected: accounts != [],
       bank_fetched_on: accounts |> paying(recent) |> fetched_on(),
       ksef_fetched_on: ksef_fetched_on(scope),
       transfers_url: Endpoint.url() <> TransfersNavigation.batch_path(:cost_invoices)
     }}
  end

  defp payable(%{transfer: transfer} = entry, today) do
    %{
      invoice_id: transfer.id,
      seller: transfer.recipient,
      account: transfer.account,
      account_swift: entry.swift,
      amount: transfer.amount,
      title: transfer.title,
      due_date: entry.due_on,
      unconfirmed: Date.before?(entry.due_on, today),
      warnings: warnings(entry),
      previous_account: entry.account_change && entry.account_change.previous_account,
      url: Endpoint.url() <> InvoicingNavigation.cost_invoice_show_path(transfer.id)
    }
  end

  defp warnings(%{transfer: transfer} = entry) do
    Enum.filter(
      [
        entry.account_change && :account_changed,
        entry.unverified? && :compare_with_document,
        entry.repeated == :settled && :other_copy_paid,
        entry.repeated == :first && :added_twice,
        entry.partly_paid? && entry.repeated != :settled && :partly_paid,
        entry.account_is_factors? && :factor_account,
        transfer.skip_reason in [:split_payment, :invalid_amount] && transfer.skip_reason,
        account_problem(transfer)
      ],
      & &1
    )
  end

  # Split payment or another currency comes before the account in a transfer's one reason, so the
  # account is checked again as if it were an ordinary transfer. In another currency only one that
  # is meant to be Polish can be wrong: an American account, for example, has no checksum.
  defp account_problem(transfer) do
    ordinary = %{Map.from_struct(transfer) | skip_reason: nil, amount: Money.new!(:PLN, 1)}
    problem = BatchTransfer.new(ordinary).skip_reason

    if transfer.amount.currency == :PLN or problem not in [:foreign_account, :invalid_account] or
         String.match?(transfer.account, ~r/^(PL|\d{26}$)/),
       do: problem
  end

  # Without those paid by another copy, which nobody should pay again.
  defp totals(entries) do
    entries
    |> Enum.reject(&(&1.repeated == :settled))
    |> Enum.group_by(& &1.transfer.amount.currency, & &1.transfer.amount)
    |> Enum.map(fn {_currency, amounts} -> Enum.reduce(amounts, &Money.add!/2) end)
  end

  # As in `BankDataGap`, an old account in a currency nobody asks about puts no other invoice in doubt.
  defp paying(accounts, entries) do
    currencies = ["PLN" | Enum.map(entries, &to_string(&1.transfer.amount.currency))]

    case Enum.filter(accounts, &(&1.currency in currencies)) do
      [] -> accounts
      paying -> paying
    end
  end

  # The day until which every one of the accounts is fetched.
  defp fetched_on([]), do: nil

  defp fetched_on(accounts) do
    moments = Enum.map(accounts, & &1.latest_successful_sync_at)
    if nil not in moments, do: moments |> Enum.min(DateTime) |> LocalDate.of()
  end

  defp ksef_fetched_on(scope) do
    moment = Ksef.last_cost_fetch_at(scope, DateTime.shift(DateTime.utc_now(), day: -@ksef_days))
    moment && LocalDate.of(moment)
  end
end
