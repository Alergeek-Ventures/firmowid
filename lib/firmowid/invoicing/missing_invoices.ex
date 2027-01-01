defmodule Firmowid.Invoicing.MissingInvoices do
  @moduledoc """
  The invoices a company still has to collect, summed up by who was paid: what is left to ask the
  sellers for before the books of a month go to the accountant.

  They come from the inbox itself, without those put aside one by one, so the assistant and AI clients
  speak of the ones the user sees. The transfers of earlier months, one item there, count each here,
  also while that item is put aside: who asks about such a month has to hear of them. The transfers
  that name no recipient are told apart, as the inbox does not show them.
  """

  alias Firmowid.Core
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias FirmowidWeb.Inbox.Utilities.Queue.Books
  alias FirmowidWeb.Inbox.Utilities.Queue.Item

  # A company that never collected its invoices has years of them, so each currency lists only its
  # largest. The sums and counts cover all.
  @listed_payees 50
  @listed_transfers 5
  @listed_unnamed 20

  @doc "The missing invoices of the month `month` falls in, or of all months the inbox covers."
  @spec summary(Date.t() | nil, Scope.t()) :: map()
  def summary(month, scope) do
    today = LocalDate.today()
    {items, unnamed} = Books.missing_invoices(scope, today)
    put_aside = MapSet.new(Core.list_inbox_snoozes!(scope: scope), & &1.item_id)

    named =
      for item <- items,
          item.id not in put_aside,
          do: Map.merge(item.paid_transfer, %{payee: item.person, booked_on: item.paid_on})

    unnamed =
      for transaction <- unnamed do
        %{
          id: transaction.id,
          amount: Money.abs(transaction.amount),
          booked_on: transaction.booking_date,
          title: transaction.remittance_information_unstructured
        }
      end

    named = of_month(named, month)
    unnamed = of_month(unnamed, month)
    payees = payees(named)
    listed = largest_first(payees, @listed_payees)

    %{
      covered_until: today |> Item.closing_month() |> Date.end_of_month(),
      count: length(named),
      totals: totals(named),
      payees: listed,
      payees_not_listed: length(payees) - length(listed),
      without_payee: %{
        count: length(unnamed),
        totals: totals(unnamed),
        transfers: largest_first(unnamed, @listed_unnamed)
      }
    }
  end

  defp of_month(transfers, nil), do: transfers

  defp of_month(transfers, month) do
    range = Date.range(Date.beginning_of_month(month), Date.end_of_month(month))
    Enum.filter(transfers, &(&1.booked_on in range))
  end

  # Amounts in different currencies do not add up, so somebody paid in two has a row for each.
  defp payees(transfers) do
    transfers
    |> Enum.group_by(&{String.downcase(&1.payee), &1.amount.currency})
    |> Enum.map(fn {_payee, [latest | _] = paid} ->
      %{
        payee: latest.payee,
        amount: sum(paid),
        count: length(paid),
        transfers: paid |> Enum.take(@listed_transfers) |> Enum.map(&Map.delete(&1, :payee))
      }
    end)
  end

  defp totals(transfers) do
    transfers
    |> Enum.group_by(& &1.amount.currency)
    |> Enum.map(fn {_currency, paid} -> %{amount: sum(paid), count: length(paid)} end)
    |> Enum.sort_by(& &1.count, :desc)
  end

  defp sum(transfers), do: transfers |> Enum.map(& &1.amount) |> Enum.reduce(&Money.add!/2)

  # The currencies come one after another, as their amounts do not compare.
  defp largest_first(rows, limit) do
    rows
    |> Enum.group_by(& &1.amount.currency)
    |> Enum.sort_by(fn {_currency, rows} -> length(rows) end, :desc)
    |> Enum.flat_map(fn {_currency, rows} ->
      rows |> Enum.sort_by(&Money.to_decimal(&1.amount), {:desc, Decimal}) |> Enum.take(limit)
    end)
  end
end
