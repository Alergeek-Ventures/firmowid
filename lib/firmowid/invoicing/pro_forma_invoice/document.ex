defmodule Firmowid.Invoicing.ProFormaInvoice.Document do
  @moduledoc """
  A pro forma as the document the client gets, and the data it is saved with.

  The document is an unsaved `SalesInvoice` of the kind `:pro_forma`, which no saved invoice has, so
  the preview, the PDF and the e-mail are those of an invoice.
  """

  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.SalesInvoiceSettlementEntry
  alias Firmowid.Invoicing.SalesInvoiceThirdParty
  alias Firmowid.Invoicing.Types.ProFormaItem
  alias Firmowid.Invoicing.Types.ThirdPartyInput
  alias Firmowid.SystemActor

  @calculations [:amount, :amount_due, :buyer_id_type, :buyer_display_name_label]

  @doc "The document of an issued pro forma, with its amounts calculated."
  @spec from_pro_forma(ProFormaInvoice.t()) :: SalesInvoice.t()
  def from_pro_forma(%ProFormaInvoice{} = pro_forma) do
    lines =
      pro_forma.items
      |> Enum.map(&Map.take(&1, ProFormaItem.fields()))
      |> Enum.sort_by(& &1.index)

    items =
      lines
      |> Enum.zip(SalesInvoiceItem.amounts(lines))
      |> Enum.map(fn {line, amounts} -> struct(SalesInvoiceItem, Map.merge(line, amounts)) end)

    entries =
      pro_forma.settlement_entries
      |> Enum.with_index()
      |> Enum.map(fn {entry, index} ->
        struct(
          SalesInvoiceSettlementEntry,
          entry |> Map.take([:kind, :amount, :reason]) |> Map.put(:index, index)
        )
      end)

    parties =
      pro_forma.third_parties
      |> Enum.with_index()
      |> Enum.map(fn {party, index} ->
        struct(
          SalesInvoiceThirdParty,
          party |> Map.take(ThirdPartyInput.fields()) |> Map.put(:index, index)
        )
      end)

    SalesInvoice
    |> struct(Map.take(pro_forma, ProFormaInvoice.document_fields()))
    |> Map.merge(SalesInvoiceItem.totals(items))
    |> Map.merge(%{
      id: pro_forma.id,
      organization_id: pro_forma.organization_id,
      invoice_number: pro_forma.number,
      sales_invoice_items: items,
      settlement_entries: entries,
      settlement_charges: entries |> Enum.filter(&(&1.kind == :charge)) |> sum(:amount),
      settlement_deductions: entries |> Enum.filter(&(&1.kind == :deduction)) |> sum(:amount),
      third_parties: parties
    })
    |> Ash.load!(@calculations,
      reuse_values?: true,
      tenant: pro_forma.organization_id,
      actor: %SystemActor{org_id: pro_forma.organization_id, role: :sales_invoice_processor}
    )
    |> from_preview()
  end

  @doc """
  Only what matching a payment compares (`Firmowid.Invoicing.InvoiceMatching`), as the pro forma
  was saved with it: many of them at once need no document calculated for each. It waits for a
  payment until an invoice is made from it.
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
      amount_due: pro_forma.amount,
      effective_amount_due: pro_forma.amount,
      effective_buyer_display_name_label: pro_forma.buyer_display_name_label,
      counterparty_id: pro_forma.counterparty_id,
      effective_counterparty_id: pro_forma.counterparty_id,
      buyer_id: pro_forma.buyer_id,
      effective_buyer_id: pro_forma.buyer_id,
      buyer_pesel: pro_forma.buyer_pesel,
      effective_buyer_pesel: pro_forma.buyer_pesel,
      buyer_full_name: pro_forma.buyer_full_name,
      buyer_display_name: pro_forma.buyer_display_name,
      buyer_given_name: pro_forma.buyer_given_name,
      buyer_surname: pro_forma.buyer_surname,
      buyer_email: pro_forma.buyer_email,
      reconciliation_status: if(pro_forma.sales_invoice_id, do: :matched, else: :pending)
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

  defp sum(records, field), do: Enum.reduce(records, Decimal.new(0), &Decimal.add(Map.fetch!(&1, field), &2))
end
