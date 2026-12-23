defmodule FirmowidWeb.Inbox.Utilities.Queue.MissingInvoices do
  @moduledoc "Transfers of the month being closed that paid for something without an invoice in Firmowid."

  use Gettext, backend: Firmowid.Gettext

  import FirmowidWeb.Inbox.Utilities.Queue.Format,
    only: [money: 1, transfer_facts: 2]

  alias Firmowid.Analysis
  alias Firmowid.Analysis.OwnAccounts
  alias Firmowid.Core.Member
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Services.CounterpartyDetection
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation

  # An invoice from KSeF arrives on its own, usually within days of the payment.
  @ksef_wait_days 7

  @doc """
  The transfers without an invoice, out of those nothing else explains (`unmatched`). One whose
  invoice is likely on its way from KSeF is waited for first.
  """
  @spec items([Transaction.t()], Ash.Scope.t(), Date.t()) :: [Item.t()]
  def items(unmatched, scope, today) do
    closed = Item.closing_month(today)

    transactions =
      Enum.filter(unmatched, fn transaction ->
        Date.beginning_of_month(transaction.booking_date) == closed and
          Money.negative?(transaction.amount) and is_binary(transaction.creditor_name) and
          Analysis.public_levy(transaction) == nil
      end)

    if transactions == [] do
      []
    else
      own_accounts = OwnAccounts.load(scope)
      payout_accounts = payout_accounts(scope)
      sellers = sellers_from_ksef(scope, today)

      for transaction <- transactions,
          not OwnAccounts.transfer?(transaction, own_accounts),
          not MapSet.member?(payout_accounts, AccountNumber.key(transaction.creditor_account)),
          not awaits_ksef?(transaction, sellers, today),
          do: item(transaction)
    end
  end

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

  # The sellers of the last year's cost invoices, each with whether the latest came from KSeF.
  defp sellers_from_ksef(scope, today) do
    %{date_from: Date.shift(today, year: -1), date_to: today}
    |> Invoicing.list_cost_invoices!(
      scope: scope,
      query: [
        select: [:seller, :seller_display_name, :issue_date, :ksef_number],
        sort: [issue_date: :desc]
      ]
    )
    # Normalizing a name is slow and most sellers repeat; the latest invoice, put last, wins.
    |> Enum.uniq_by(&{&1.seller, &1.seller_display_name})
    |> Enum.reverse()
    |> Enum.flat_map(fn invoice ->
      for name <- [invoice.seller, invoice.seller_display_name],
          name = CounterpartyDetection.normalize_name(name),
          do: {name, invoice.ksef_number != nil}
    end)
    |> Map.new()
  end

  # A seller whose last invoice came from KSeF sends the next one there too, and so must a new
  # Polish company, which a transfer to a Polish account pays. A foreign one, or a card payment to
  # a seller without such a history, brings no invoice on its own.
  defp awaits_ksef?(transaction, sellers, today) do
    from_ksef? =
      case sellers[CounterpartyDetection.normalize_name(transaction.creditor_name)] do
        nil -> polish_account?(transaction.creditor_account)
        from_ksef? -> from_ksef?
      end

    from_ksef? and Date.diff(today, transaction.booking_date) < @ksef_wait_days
  end

  defp polish_account?(account), do: String.match?(AccountNumber.key(account) || "", ~r/^\d{26}$/)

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
      facts: transfer_facts(transaction, :cost),
      decisions: [
        %{
          action: :skip_transaction,
          record_id: transaction.id,
          label: gettext("There will be no invoice"),
          primary?: false
        }
      ],
      action: gettext("Add"),
      href: InvoicingNavigation.transaction_show_path(transaction)
    }
  end
end
