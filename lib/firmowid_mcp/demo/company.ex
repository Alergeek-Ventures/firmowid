defmodule FirmowidMcp.Demo.Company do
  @moduledoc """
  The made-up company of `FirmowidMcp.Demo`: constants only, with dates counted back from today.

  Two buyers are late. One of them has already sent a transfer, with a title that does not name
  the invoice, so nothing has linked it yet.
  """
  use Ash.Resource, domain: FirmowidMcp.Demo

  alias Firmowid.LocalDate

  @company "Firma Przykładowa sp. z o.o."
  @notice "Dane przykładowe. To nie jest firma użytkownika."

  code_interface do
    define :list_sales_invoices
    define :list_transactions
  end

  actions do
    action :list_sales_invoices, :map do
      description "List the made-up company's sales invoices, paid and unpaid. Set overdue_on to today's date " <>
                    "to get only unpaid invoices past their due date. effective_amount_due is what the buyer " <>
                    "pays. reconciliation_status matched means paid. pending means that no bank transaction " <>
                    "is linked to it, so check list_transactions for a transfer that may already pay it."

      allow_nil? false

      argument :overdue_on, :date, description: "Only unpaid invoices overdue on this date."

      run fn input, _context ->
        {:ok, %{notice: @notice, results: sales_invoices(input.arguments[:overdue_on])}}
      end
    end

    action :list_transactions, :map do
      description "List the made-up company's bank transactions. Amounts are signed: income positive, expenses " <>
                    "negative. reconciliation_status matched means linked to an invoice. pending means not " <>
                    "linked to one yet, so such a transfer is only a possible payment of an invoice."

      allow_nil? false

      run fn _input, _context -> {:ok, %{notice: @notice, results: transactions()}} end
    end
  end

  defp sales_invoices(overdue_on) do
    for {number, buyer, issued_days_ago, amount, paid?} <- [
          {3, "Pracownia Modrzew", 45, 2460, false},
          {8, "Studio Trzy Okna", 28, 6150, false},
          {11, "Pracownia Modrzew", 24, 1845, false},
          {12, "Warsztat Północ", 21, 9840, true}
        ],
        issue_date = days_ago(issued_days_ago),
        due_date = Date.add(issue_date, 14),
        is_nil(overdue_on) or (not paid? and Date.before?(due_date, overdue_on)) do
      %{
        invoice_number: Calendar.strftime(issue_date, "#{number}/%Y"),
        issue_date: issue_date,
        buyer_display_name: buyer,
        currency: "PLN",
        effective_due_date: due_date,
        effective_amount_due: Money.new(:PLN, amount),
        reconciliation_status: if(paid?, do: :matched, else: :pending)
      }
    end
  end

  defp transactions do
    [
      %{
        booking_date: days_ago(2),
        amount: Money.new(:PLN, 6150),
        debtor_name: "Studio Trzy Okna",
        creditor_name: @company,
        remittance_information_unstructured: "zapłata",
        direction: :income,
        reconciliation_status: :pending
      },
      %{
        booking_date: days_ago(5),
        amount: Money.new(:PLN, -1230),
        debtor_name: @company,
        creditor_name: "Biuro Klonowe",
        remittance_information_unstructured: "Czynsz za biuro",
        direction: :expense,
        reconciliation_status: :matched
      },
      %{
        booking_date: days_ago(9),
        amount: Money.new(:PLN, 9840),
        debtor_name: "Warsztat Północ",
        creditor_name: @company,
        remittance_information_unstructured: Calendar.strftime(days_ago(21), "Faktura 12/%Y"),
        direction: :income,
        reconciliation_status: :matched
      }
    ]
  end

  defp days_ago(days), do: Date.add(LocalDate.today(), -days)
end
