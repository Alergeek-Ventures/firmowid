defmodule Firmowid.Invoicing.Actions.ListPaymentProposals do
  @moduledoc "Reads the pairs of `Firmowid.Invoicing.PaymentProposals` from the inbox."
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Finances
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias FirmowidWeb.Inbox.Utilities.Queue
  alias FirmowidWeb.Inbox.Utilities.Queue.Books

  @listed 100

  @impl true
  def run(input, _opts, context) do
    # A company API key's account may run it too, which `Scope.new!/2` does not take.
    scope = %Scope{actor: context.actor, tenant: context.tenant}

    {items, _put_aside} =
      scope
      |> Books.items(LocalDate.today())
      |> Enum.filter(&(&1[:match] && in_month?(&1.match.booked_on, input.arguments[:month])))
      |> Queue.split_put_aside(scope)

    {:ok,
     %{
       has_bank_account: Finances.list_bank_accounts!(%{}, scope: scope) != [],
       count: length(items),
       proposals:
         items
         |> Enum.map(&proposal/1)
         |> Enum.sort_by(&{length(&1.agrees), Date.to_gregorian_days(&1.booked_on)}, :desc)
         |> Enum.take(@listed)
     }}
  end

  defp in_month?(_day, nil), do: true
  defp in_month?(day, month), do: {day.year, day.month} == {month.year, month.month}

  defp proposal(%{invoice: invoice, match: match}) do
    Map.merge(match, %{
      side: invoice.side,
      refund: invoice.refund?,
      agrees: invoice.matching,
      invoice_number: invoice.number,
      invoice_party: invoice.party,
      invoice_due_on: invoice.due_on
    })
  end
end
