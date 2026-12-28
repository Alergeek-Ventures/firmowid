defmodule Firmowid.Invoicing.ProFormaInvoice.Document do
  @moduledoc """
  A pro forma as the document the client gets, and the data it is saved with.

  The document is an unsaved `SalesInvoice` of the kind `:pro_forma`, which no saved invoice has, so
  the preview, the PDF and the e-mail are those of an invoice.
  """

  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.InvoiceAssembly
  alias Firmowid.Invoicing.Types.ProFormaItem
  alias Firmowid.Invoicing.Types.ThirdPartyInput

  @doc "The document of an issued pro forma, with its amounts calculated."
  @spec from_pro_forma(ProFormaInvoice.t()) :: SalesInvoice.t()
  def from_pro_forma(%ProFormaInvoice{} = pro_forma) do
    fields =
      pro_forma
      |> Map.take(ProFormaInvoice.document_fields())
      |> Map.put(:invoice_number, pro_forma.number)

    pro_forma
    |> InvoiceAssembly.document(fields)
    |> from_preview()
  end

  @doc """
  Only what matching a payment compares (`Firmowid.Invoicing.InvoiceMatching`), as the pro forma
  was saved with it: many of them at once need no document calculated for each.
  """
  @spec for_matching(ProFormaInvoice.t()) :: SalesInvoice.t()
  def for_matching(%ProFormaInvoice{} = pro_forma) do
    %SalesInvoice{
      id: pro_forma.id,
      invoice_number: pro_forma.number,
      issue_date: pro_forma.issue_date,
      due_date: pro_forma.due_date,
      seller_account_number: pro_forma.seller_account_number,
      effective_due_date: pro_forma.due_date,
      effective_amount_due: pro_forma.amount,
      outstanding_amount: pro_forma.amount,
      effective_buyer_display_name_label: pro_forma.buyer_display_name_label
    }
  end

  @doc "A previewed invoice shown as a pro forma, which states no sale date and is never paid on issue."
  @spec from_preview(SalesInvoice.t()) :: SalesInvoice.t()
  def from_preview(%SalesInvoice{} = invoice) do
    Map.merge(invoice, %{
      ksef_invoice_kind: :pro_forma,
      sale_date: nil,
      is_paid_on_issue: false,
      payment_date: nil,
      is_correction: false,
      is_corrected: false,
      effective_amount_due: invoice.amount_due,
      outstanding_amount: invoice.amount_due,
      effective_due_date: invoice.due_date,
      effective_buyer_display_name_label: invoice.buyer_display_name_label,
      transactions: [],
      corrections: [],
      reference_invoice: nil,
      corrected_invoice: nil
    })
  end

  @doc "What a pro forma is saved with, from its validated preview."
  @spec attributes(SalesInvoice.t()) :: map()
  def attributes(%SalesInvoice{} = preview) do
    preview
    |> Map.take(ProFormaInvoice.document_fields())
    |> Map.merge(%{
      number: preview.invoice_number,
      amount: preview.amount_due,
      items: Enum.map(preview.sales_invoice_items, &Map.take(&1, ProFormaItem.fields())),
      settlement_entries: Enum.map(preview.settlement_entries, &Map.take(&1, [:kind, :amount, :reason])),
      third_parties: Enum.map(preview.third_parties, &Map.take(&1, ThirdPartyInput.fields()))
    })
  end
end
