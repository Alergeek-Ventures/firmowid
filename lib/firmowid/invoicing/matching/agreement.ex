defmodule Firmowid.Invoicing.Matching.Agreement do
  @moduledoc """
  Names what a person would check to see that a transaction pays an invoice: the invoice's number
  in the title, the other party and the amount.
  """

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.InvoiceNumber
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CounterpartyDetection

  @type part :: :number | :party | :total

  @doc """
  The parts that agree. The invoice needs its effective amount (`ParametrizedResult.invoice_amount/1`)
  and the effective display name of the other party loaded.
  """
  @spec parts(CostInvoice.t() | SalesInvoice.t(), Transaction.t()) :: [part()]
  def parts(invoice, transaction) do
    Enum.filter([:number, :party, :total], &agrees?(&1, invoice, transaction))
  end

  defp agrees?(:number, invoice, transaction) do
    InvoiceNumber.named?(
      transaction.remittance_information_unstructured,
      ParametrizedResult.invoice_identifier(invoice),
      invoice.ksef_number
    )
  end

  defp agrees?(:party, invoice, transaction) do
    {party, transaction_party} = parties(invoice, transaction)
    party = CounterpartyDetection.normalize_name(party)
    transaction_party = CounterpartyDetection.normalize_name(transaction_party)

    party != nil and transaction_party != nil and String.contains?(transaction_party, party)
  end

  defp agrees?(:total, invoice, transaction) do
    Money.equal?(
      Money.abs(ParametrizedResult.invoice_amount(invoice)),
      Money.abs(transaction.amount)
    )
  end

  defp parties(%CostInvoice{} = invoice, transaction),
    do: {invoice.effective_seller_display_name || invoice.seller, transaction.creditor_name}

  defp parties(%SalesInvoice{} = invoice, transaction),
    do: {invoice.effective_buyer_display_name_label, transaction.debtor_name}
end
