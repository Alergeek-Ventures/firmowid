defmodule Firmowid.Analysis.CashOutlook do
  @moduledoc """
  How much money the payments known for the next 30 days need in the account today, and on which
  day it is lowest. The balance runs from zero, because the bank balance is not stored.
  """

  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Scope

  require Ash.Query

  @days 30

  @type entry :: %{date: Date.t(), amount: Money.t(), label: String.t()}
  @type t :: %{
          rows: [%{date: Date.t(), amount: Money.t(), label: String.t(), balance: Money.t()}],
          needed: Money.t(),
          low_on: Date.t() | nil,
          overdue: [entry()],
          foreign: [entry()]
        }

  @doc """
  Orders the entries by day with a running balance. `needed` covers its lowest point, first reached
  on `low_on`. Overdue entries and other currencies are set aside, out of the balance.
  """
  @spec build([entry()], Date.t()) :: t()
  def build(entries, today) do
    zero = Money.zero(:PLN)
    {pln, foreign} = Enum.split_with(entries, &(&1.amount.currency == :PLN))
    {overdue, upcoming} = Enum.split_with(pln, &Date.before?(&1.date, today))

    # Nobody knows the order within a day, so its expenses go first.
    {rows, _balance} =
      upcoming
      |> Enum.sort_by(&{Date.to_iso8601(&1.date), Money.positive?(&1.amount)})
      |> Enum.map_reduce(zero, fn entry, balance ->
        balance = Money.add!(balance, entry.amount)
        {Map.put(entry, :balance, balance), balance}
      end)

    lowest = Enum.min_by([%{date: nil, balance: zero} | rows], & &1.balance, Money)

    %{
      rows: rows,
      needed: Money.negate!(lowest.balance),
      low_on: lowest.date,
      overdue: Enum.sort_by(overdue, & &1.date, Date),
      foreign: Enum.sort_by(foreign, & &1.date, Date)
    }
  end

  @doc "Unpaid invoices and expected payments due within 30 days from `today`, with the overdue ones."
  @spec entries(Scope.t(), Date.t()) :: [entry()]
  def entries(scope, today) do
    # An unpaid invoice is chosen by `overdue_on`, not by its reconciliation: a cost paid by card
    # waits for its transaction too. An invoice paid on issue is left to its expected payment.
    due_before = Date.add(today, @days)

    sales =
      Invoicing.list_sales_invoices!(%{overdue_on: due_before, submission: :confirmed},
        query: Ash.Query.filter(SalesInvoice, do: SalesInvoice.payable_filter()),
        scope: scope,
        load: [:effective_due_date, :effective_amount_due, :effective_buyer_display_name_label]
      )

    costs =
      Invoicing.list_cost_invoices!(%{overdue_on: due_before, merge_corrections: true},
        scope: scope,
        load: [
          :effective_due_date,
          :effective_amount,
          :effective_seller_display_name
        ]
      )

    # The payment of an invoice paid on issue is dated when it came, so its money is not awaited.
    expected =
      %{fulfilled: false, date_to: Date.add(due_before, -1)}
      |> Finances.list_expected_transactions!(scope: scope, load: [:is_invoice_payment])
      |> Enum.reject(&(&1.is_invoice_payment and not Date.after?(&1.date, today)))

    Enum.map(
      sales,
      &entry(&1.effective_due_date, &1.effective_amount_due, [
        &1.effective_buyer_display_name_label,
        &1.invoice_number
      ])
    ) ++
      Enum.map(
        costs,
        &entry(&1.effective_due_date, &1.effective_amount, [
          &1.effective_seller_display_name,
          &1.invoice_identifier
        ])
      ) ++
      Enum.map(expected, &entry(&1.date, &1.amount, [&1.counterparty_name, &1.description]))
  end

  defp entry(date, amount, names) do
    %{
      date: date,
      amount: amount,
      label: names |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" · ")
    }
  end
end
