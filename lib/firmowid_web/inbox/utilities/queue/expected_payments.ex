defmodule FirmowidWeb.Inbox.Utilities.Queue.ExpectedPayments do
  @moduledoc """
  Payments the company expects without an invoice to match: taxes and ZUS from the forecast, and
  regular ones, such as a lease.
  """

  use Gettext, backend: Firmowid.Gettext

  import FirmowidWeb.Inbox.Utilities.Queue.Format,
    only: [money: 1, plain_amount: 1, short_legal_forms: 1, transfer_facts: 2]

  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.RecommendationThresholds
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Taxes.Forecast.LevyTransfers
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation

  # A payout can take a few days to reach the account, so an expected payment is late only
  # after three days without its bank transaction.
  @expected_payment_grace_days 3

  @doc """
  Payments that wait for their transfer, each with the transfer that looks like it, or `nil`,
  leaving out the pairs a person refused (`refused`, by the item's id).
  Taxes and ZUS from the forecast show from a week before their day; what the company expects
  besides them, such as a lease, shows only once it is late, as it is usually collected on its own.
  """
  @spec with_transfers([Transaction.t()], MapSet.t(String.t()), Ash.Scope.t(), Date.t()) ::
          [{ExpectedTransaction.t(), Transaction.t() | nil}]
  def with_transfers(unmatched, refused, scope, today) do
    late_from = Date.add(today, -@expected_payment_grace_days)

    {levies, others} =
      %{fulfilled: false, pending_at_bank: false, date_to: Date.add(today, Item.soon_days())}
      |> Finances.list_expected_transactions!(
        scope: scope,
        load: [:sales_invoices],
        query: [sort: [date: :asc, id: :asc]]
      )
      |> Enum.reject(&ExpectedTransaction.nothing_to_pay?/1)
      |> Enum.filter(&(&1.forecast_key != nil or not Date.after?(&1.date, late_from)))
      |> Enum.split_with(& &1.forecast_key)

    transfers =
      Map.merge(
        LevyTransfers.match(levies, refused, scope, today),
        expected_transfers(others, unmatched, refused)
      )

    Enum.map(levies ++ others, &{&1, transfers[&1.id]})
  end

  # Another expected payment is told as an invoice's would be.
  defp expected_transfers(others, unmatched, refused) do
    for {document, transaction, _score} <-
          InvoiceMatching.recommendations_for(
            Enum.map(others, &expected_document/1),
            unmatched,
            &MapSet.member?(refused, LevyTransfers.match_id(&1.id, &2)),
            RecommendationThresholds.high_threshold()
          ),
        into: %{},
        do: {document.id, transaction}
  end

  defp expected_document(expected) do
    if Money.positive?(expected.amount) do
      %SalesInvoice{
        id: expected.id,
        invoice_number: Enum.find_value(expected.sales_invoices, & &1.invoice_number),
        issue_date: expected.date,
        due_date: expected.date,
        effective_amount_due: expected.amount,
        outstanding_amount: expected.amount,
        effective_buyer_display_name_label: expected.counterparty_name
      }
    else
      %CostInvoice{
        id: expected.id,
        issue_date: expected.date,
        due_date: expected.date,
        effective_amount: Money.abs(expected.amount),
        seller_display_name: expected.counterparty_name
      }
    end
  end

  @doc "The item of an expected payment, with the transfer that looks like it or without one."
  @spec item({ExpectedTransaction.t(), Transaction.t() | nil}, Date.t()) :: Item.t()
  # The transfer arrived, so nothing is late any more: it only waits to be confirmed.
  def item({expected, %{} = transaction}, _today) do
    side = if(Money.positive?(expected.amount), do: :sales, else: :cost)

    %{
      id: LevyTransfers.match_id(expected.id, transaction),
      section: :month,
      category: :transactions,
      side: side,
      icon: "arrow-left-right",
      bank: transaction.bank_account,
      title: gettext("Transfer to confirm: %{description}", description: expected.description),
      amount: money(transaction.amount),
      income?: side == :sales,
      context: nil,
      person: short_legal_forms(expected.counterparty_name),
      facts:
        transfer_facts(transaction, side) ++
          [
            %{
              label: gettext("Expected"),
              value: "#{money(expected.amount)}, #{Calendar.strftime(expected.date, "%d.%m.%Y")}"
            }
          ],
      not_this: gettext("Not this payment"),
      decisions: [
        %{
          action: :confirm_expected_payment,
          record_id: "#{expected.id}:#{transaction.id}",
          label: gettext("Confirm"),
          primary?: true
        }
      ]
    }
  end

  def item({%{forecast_key: key} = expected, nil}, today) when is_binary(key) do
    amount = money(expected.amount)

    %{
      id:
        if(Date.before?(expected.date, today),
          do: "expected-#{expected.id}",
          else: "due-tax-#{expected.id}"
        ),
      section: Item.section_by_due(expected.date, today),
      category: :payments,
      side: :cost,
      due_on: expected.date,
      icon: "landmark",
      title: expected.description,
      amount: amount,
      context: nil,
      person: if(String.starts_with?(key, "zus"), do: gettext("ZUS"), else: gettext("Tax office")),
      facts: [
        %{label: gettext("Amount"), value: amount, copy: plain_amount(expected.amount)},
        %{label: gettext("Payment date"), value: Calendar.strftime(expected.date, "%d.%m.%Y")}
      ],
      note: note(expected),
      action: gettext("Pay")
    }
  end

  def item({expected, nil}, _today) do
    income? = Money.positive?(expected.amount)

    %{
      id: "expected-#{expected.id}",
      section: :today,
      category: if(income?, do: :sales, else: :payments),
      side: if(income?, do: :sales, else: :cost),
      due_on: expected.date,
      icon: "repeat",
      title: missing_title(expected),
      amount: money(expected.amount),
      context: nil,
      person: short_legal_forms(expected.counterparty_name),
      facts: [
        %{label: gettext("Expected"), value: Calendar.strftime(expected.date, "%d.%m.%Y")},
        %{
          label: gettext("On the accounts"),
          value: gettext("no transfer matched to this payment")
        }
      ],
      note: missing_note(expected),
      decisions: decisions(expected),
      action: gettext("Check"),
      page: %{
        label: gettext("Find the transfer"),
        href: InvoicingNavigation.transactions_list_path()
      }
    }
  end

  # An invoice paid on issue is settled; what is in question is the transfer that brings the money.
  defp missing_title(%{sales_invoices: [invoice | _]}),
    do: gettext("No transfer for the payment of %{number}", number: invoice.invoice_number)

  defp missing_title(expected), do: gettext("No transfer: %{description}", description: expected.description)

  defp missing_note(%{sales_invoices: [_ | _]}),
    do:
      gettext(
        "The invoice counts as paid. Only the transfer from the bank is missing. Check whether it reached the account."
      )

  defp missing_note(_expected), do: nil

  defp note(expected) do
    if ExpectedTransaction.amount_entered_by_hand?(expected),
      do:
        gettext(
          "Amount entered by hand; Firmowid calculated %{amount}. Once the transfer arrives, you confirm it here.",
          amount: money(expected.automatic_amount)
        ),
      else: gettext("Firmowid calculated the amount. Once the transfer arrives from the bank, you confirm it here.")
  end

  # An invoice's expected payment documents that the invoice is paid, so it is not dropped here.
  defp decisions(%{sales_invoices: [], id: id}) do
    [
      %{
        action: :drop_expected_payment,
        record_id: id,
        label: gettext("I no longer expect it"),
        primary?: false
      }
    ]
  end

  defp decisions(_invoice_payment), do: []
end
