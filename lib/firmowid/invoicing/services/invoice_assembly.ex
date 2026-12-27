defmodule Firmowid.Invoicing.Services.InvoiceAssembly do
  @moduledoc """
  Builds an unsaved `Firmowid.Invoicing.SalesInvoice` from a record that keeps an invoice's data
  without being one: a pro forma or an expected invoice. Its preview is then that of an invoice.
  """
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.SalesInvoiceSettlementEntry
  alias Firmowid.Invoicing.SalesInvoiceThirdParty
  alias Firmowid.Invoicing.Types.ProFormaItem
  alias Firmowid.Invoicing.Types.ThirdPartyInput
  alias Firmowid.SystemActor

  @calculations [:amount, :amount_due, :buyer_id_type, :buyer_display_name_label]

  @doc "The document with the given invoice fields and the record's lines, its amounts calculated."
  @spec document(struct(), map(), [atom()]) :: SalesInvoice.t()
  def document(record, fields, calculations \\ []) do
    lines =
      record.items
      |> Enum.map(&Map.take(&1, ProFormaItem.fields()))
      |> Enum.sort_by(& &1.index)

    items =
      lines
      |> Enum.zip(SalesInvoiceItem.amounts(lines))
      |> Enum.map(fn {line, amounts} -> struct(SalesInvoiceItem, Map.merge(line, amounts)) end)

    entries =
      record.settlement_entries
      |> Enum.with_index()
      |> Enum.map(fn {entry, index} ->
        struct(
          SalesInvoiceSettlementEntry,
          entry |> Map.take([:kind, :amount, :reason]) |> Map.put(:index, index)
        )
      end)

    parties =
      record.third_parties
      |> Enum.with_index()
      |> Enum.map(fn {party, index} ->
        struct(
          SalesInvoiceThirdParty,
          party |> Map.take(ThirdPartyInput.fields()) |> Map.put(:index, index)
        )
      end)

    SalesInvoice
    |> struct(fields)
    |> Map.merge(SalesInvoiceItem.totals(items))
    |> Map.merge(%{
      id: record.id,
      organization_id: record.organization_id,
      sales_invoice_items: items,
      settlement_entries: entries,
      settlement_charges: entries |> Enum.filter(&(&1.kind == :charge)) |> sum(:amount),
      settlement_deductions: entries |> Enum.filter(&(&1.kind == :deduction)) |> sum(:amount),
      third_parties: parties
    })
    |> Ash.load!(@calculations ++ calculations,
      reuse_values?: true,
      tenant: record.organization_id,
      actor: %SystemActor{org_id: record.organization_id, role: :sales_invoice_processor}
    )
  end

  defp sum(records, field), do: Enum.reduce(records, Decimal.new(0), &Decimal.add(Map.fetch!(&1, field), &2))
end
