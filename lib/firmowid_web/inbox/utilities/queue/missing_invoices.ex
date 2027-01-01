defmodule FirmowidWeb.Inbox.Utilities.Queue.MissingInvoices do
  @moduledoc """
  Transfers that paid for something without an invoice in Firmowid, from the month being closed and,
  in the section `:earlier`, from every month before it: one leaves when somebody settles it, not
  because time passed.
  """

  use Gettext, backend: Firmowid.Gettext

  import FirmowidWeb.Inbox.Utilities.Queue.Format,
    only: [money: 1, transfer_facts: 2]

  alias Firmowid.Analysis
  alias Firmowid.Analysis.OwnAccounts
  alias Firmowid.Core.Member
  alias Firmowid.Finances
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation

  require Ash.Query

  # An invoice from KSeF arrives on its own, usually within days of the payment.
  @ksef_wait_days 7

  # An account paid under this many names belongs to no single seller.
  @shared_account_names 3

  @doc """
  The transfers without an invoice, out of those nothing else explains (`unmatched`), the newest
  first. One whose invoice is likely on its way from KSeF is waited for first.
  """
  @spec items([Transaction.t()], Ash.Scope.t(), Date.t()) :: [Item.t()]
  def items(unmatched, scope, today) do
    closed = Item.closing_month(today)
    closed_on = Date.end_of_month(closed)

    transactions =
      unmatched
      |> Enum.filter(&(paid_by?(&1, closed_on) and is_binary(&1.creditor_name)))
      |> reject_never_invoiced(scope)
      |> Enum.sort_by(&{Date.to_gregorian_days(&1.booking_date), &1.id}, :desc)

    awaiting_ksef = awaiting_ksef(transactions, scope, today)

    for transaction <- transactions,
        not MapSet.member?(awaiting_ksef, transaction.id),
        do: transaction |> item() |> place(transaction.booking_date, closed, today)
  end

  @doc """
  The transfers of the same months that name no recipient, such as bank fees and some card
  payments. The inbox leaves them out, as it could not say whose invoice is missing.
  """
  @spec unnamed([Transaction.t()], Ash.Scope.t(), Date.t()) :: [Transaction.t()]
  def unnamed(unmatched, scope, today) do
    closed_on = today |> Item.closing_month() |> Date.end_of_month()

    unmatched
    |> Enum.filter(&(paid_by?(&1, closed_on) and is_nil(&1.creditor_name)))
    |> reject_never_invoiced(scope)
  end

  defp paid_by?(transaction, day),
    do: not Date.after?(transaction.booking_date, day) and Money.negative?(transaction.amount)

  # Taxes, transfers between own accounts and payouts have no invoices. The recipient and the
  # bank's code tell them, so each is checked once: years of transfers go to few of them.
  defp reject_never_invoiced([], _scope), do: []

  defp reject_never_invoiced(transactions, scope) do
    own_accounts = OwnAccounts.load(scope)
    payout_accounts = payout_accounts(scope)

    never_invoiced =
      for transaction <- Enum.uniq_by(transactions, &recipient/1),
          Analysis.public_levy(transaction) != nil or
            OwnAccounts.transfer?(transaction, own_accounts) or
            MapSet.member?(payout_accounts, AccountNumber.key(transaction.creditor_account)),
          into: MapSet.new(),
          do: recipient(transaction)

    Enum.reject(transactions, &MapSet.member?(never_invoiced, recipient(&1)))
  end

  # The bank itself is the recipient of its fees and of currency exchanges.
  defp recipient(transaction),
    do: {transaction.creditor_name, transaction.creditor_account, transaction.revolut_transaction_code}

  # Transfers to the team are payouts, which have no invoices. An accountant does not see the
  # account numbers, so they are read apart and only the transfers they leave out tell of them.
  defp payout_accounts(%{tenant: organization_id}) do
    scope =
      Scope.new!(%SystemActor{org_id: organization_id, role: :payout_recognizer}, organization_id)

    [scope: scope, query: [select: [:bank_account_number]]]
    |> Member.list!()
    |> MapSet.new(&AccountNumber.key(&1.bank_account_number))
    |> MapSet.delete(nil)
  end

  # The ids of the payments whose invoice should still come from KSeF on its own. The last payment
  # to the same name that has its invoice tells where the next one comes from. Without one, a Polish
  # account does, as a Polish company issues in KSeF, unless the account collects for many sellers,
  # like that of a card operator.
  defp awaiting_ksef(transactions, scope, today) do
    recent = Enum.filter(transactions, &(Date.diff(today, &1.booking_date) < @ksef_wait_days))

    if recent == [] do
      MapSet.new()
    else
      settled = settled_payments(recent, scope, today)
      shared = shared_accounts(recent, scope)

      for transaction <- recent,
          from_ksef?(transaction, settled, shared),
          into: MapSet.new(),
          do: transaction.id
    end
  end

  defp from_ksef?(transaction, settled, shared) do
    settled
    |> Map.get(name_key(transaction), [])
    |> Enum.find(&Date.before?(&1.booking_date, transaction.booking_date))
    |> case do
      nil ->
        polish_account?(transaction.creditor_account) and
          not MapSet.member?(shared, transaction.creditor_account)

      payment ->
        Enum.any?(payment.cost_invoices, & &1.ksef_number)
    end
  end

  # The last year's payments to the same names that have a cost invoice, the latest first.
  defp settled_payments(transactions, scope, today) do
    names = transactions |> Enum.map(&name_key/1) |> Enum.uniq()

    %{date_from: Date.shift(today, year: -1), date_to: today}
    |> Finances.list_transactions!(
      scope: scope,
      query:
        Transaction
        |> Ash.Query.filter(string_downcase(creditor_name) in ^names and exists(cost_invoices, true))
        |> Ash.Query.select([:creditor_name, :booking_date])
        |> Ash.Query.sort(booking_date: :desc, id: :desc),
      load: [cost_invoices: Ash.Query.select(CostInvoice, [:ksef_number])]
    )
    |> Enum.group_by(&name_key/1)
  end

  defp shared_accounts(transactions, scope) do
    accounts =
      for %{creditor_account: account} <- transactions,
          polish_account?(account),
          uniq: true,
          do: account

    %{}
    |> Finances.list_transactions!(
      scope: scope,
      query:
        Transaction
        |> Ash.Query.filter(creditor_account in ^accounts and not is_nil(creditor_name))
        |> Ash.Query.select([:creditor_account, :creditor_name])
        |> Ash.Query.distinct([:creditor_account, :creditor_name])
    )
    |> Enum.group_by(& &1.creditor_account, &name_key/1)
    |> Enum.filter(fn {_account, names} -> length(Enum.uniq(names)) >= @shared_account_names end)
    |> MapSet.new(fn {account, _names} -> account end)
  end

  defp name_key(%{creditor_name: name}), do: String.downcase(name)

  defp polish_account?(account), do: String.match?(AccountNumber.key(account) || "", ~r/^\d{26}$/)

  # A transfer of the month being closed belongs to its section, which names the month; an earlier one
  # tells its day.
  defp place(item, booking_date, closed, today) do
    if Date.before?(booking_date, closed) do
      format = if booking_date.year == today.year, do: "%d.%m", else: "%d.%m.%Y"
      Map.merge(item, %{section: :earlier, date_range: Calendar.strftime(booking_date, format)})
    else
      item
    end
  end

  @doc "How to make a transfer without an invoice leave the inbox, naming the buttons that do it."
  @spec skip_note() :: String.t()
  def skip_note do
    gettext(
      "If there will be no invoice, skip the transaction: click “%{no_invoice}” in its details or “%{skip}” on its page. It will then leave the inbox.",
      no_invoice: gettext("There will be no invoice"),
      skip: gettext("Skip")
    )
  end

  defp item(transaction) do
    %{
      id: "missing-invoice-#{transaction.id}",
      section: :month,
      category: :transactions,
      side: :cost,
      icon: "arrow-left-right",
      bank: transaction.bank_account,
      title: gettext("Missing invoice"),
      amount: money(transaction.amount),
      context: nil,
      person: transaction.creditor_name,
      paid_on: transaction.booking_date,
      invoice_for: transaction.id,
      paid_transfer: %{id: transaction.id, amount: Money.abs(transaction.amount)},
      facts: transfer_facts(transaction, :cost),
      note: skip_note(),
      decisions: [
        %{
          action: :skip_transaction,
          record_id: transaction.id,
          label: gettext("There will be no invoice"),
          primary?: false
        }
      ],
      action: pgettext("inbox action", "See"),
      href: InvoicingNavigation.transaction_show_path(transaction)
    }
  end
end
