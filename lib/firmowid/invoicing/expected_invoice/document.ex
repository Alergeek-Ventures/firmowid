defmodule Firmowid.Invoicing.ExpectedInvoice.Document do
  @moduledoc """
  An expected invoice as the document the client would get if it were issued on the planned day.

  The document is an unsaved `Firmowid.Invoicing.SalesInvoice` without a number, so its preview is
  that of an invoice.
  """
  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Invoicing.Changes.PrepareInvoiceSeller
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.InvoiceAssembly
  alias Firmowid.Scope

  @doc "The document with today's details of the seller and its amounts calculated."
  @spec build(ExpectedInvoice.t(), Scope.t()) :: SalesInvoice.t()
  def build(%ExpectedInvoice{} = expected, scope) do
    seller = Core.get_organization!(scope.tenant, scope: scope)
    due_date = Date.add(expected.issue_date, expected.payment_days)

    fields =
      expected
      |> Map.take(ExpectedInvoice.document_fields())
      |> Map.merge(%{
        ksef_invoice_kind: :vat,
        issue_date: expected.issue_date,
        sale_date: expected.issue_date,
        due_date: due_date,
        is_cash_account:
          PrepareInvoiceSeller.cash_account?(
            expected.is_cash_account,
            expected.invoice_type,
            seller
          ),
        seller_display_name: seller.name,
        seller_address: seller.address,
        seller_nip: seller.nip,
        seller_account_number: expected.seller_account_number || default_account(expected, scope)
      })

    invoice =
      InvoiceAssembly.document(%{expected | organization_id: scope.tenant}, fields, [
        :is_paid_on_issue,
        :payment_date
      ])

    Map.merge(invoice, %{
      is_correction: false,
      is_corrected: false,
      effective_amount_due: invoice.amount_due,
      outstanding_amount: invoice.amount_due,
      effective_due_date: due_date,
      effective_buyer_display_name_label: invoice.buyer_display_name_label,
      transactions: [],
      corrections: [],
      reference_invoice: nil,
      corrected_invoice: nil
    })
  end

  # The account the invoice gets when it is issued, see `Changes.PrepareInvoiceSeller`.
  defp default_account(%{payment_method: :transfer, currency: currency}, scope) do
    case Finances.get_default_bank_account_for_currency(currency, scope) do
      {:ok, %{iban: iban}} -> iban
      {:ok, nil} -> nil
    end
  end

  defp default_account(_expected, _scope), do: nil
end
