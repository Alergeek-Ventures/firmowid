defmodule Firmowid.Invoicing.ItemSuggestions.InvoicedSettlementEntries do
  @moduledoc """
  The distinct charges and deductions of the organization's sales invoices issued
  in the last year, those of invoices to the counterparty first.
  """

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceSettlementEntry
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  require Ash.Query

  # Reasons are printed on the invoice, which is in Polish.
  @common [%{kind: :charge, reason: "Kaucja"}, %{kind: :deduction, reason: "Zaliczka"}]

  @type entry :: %{
          kind: :charge | :deduction,
          reason: String.t(),
          amount: Decimal.t() | nil,
          currency: String.t() | nil
        }

  @doc """
  Lists the entries, most used first, each with the amount and currency of its
  latest use. Entries are told apart by their kind and reason in any letter case. An organization
  that has used none gets the common ones.
  """
  @spec list(Scope.t(), Ash.UUID.t() | nil) :: [entry()]
  def list(scope, counterparty_id) do
    invoices = invoices(scope)

    own =
      if counterparty_id,
        do: Enum.filter(invoices, &(&1.effective_counterparty_id == counterparty_id)),
        else: []

    case Enum.uniq_by(distinct(own) ++ distinct(invoices), &key/1) do
      [] -> Enum.map(@common, &Map.merge(&1, %{amount: nil, currency: nil}))
      used -> used
    end
  end

  defp invoices(scope) do
    SalesInvoice
    |> Ash.Query.select([:id, :currency, :issue_date])
    |> Ash.Query.filter(ksef_invoice_kind not in ^SalesInvoice.correction_kinds())
    |> Ash.Query.sort(issue_date: :desc)
    |> Ash.Query.load(:effective_counterparty_id)
    |> Ash.Query.load(settlement_entries: Ash.Query.select(SalesInvoiceSettlementEntry, [:kind, :reason, :amount]))
    |> then(
      &Invoicing.list_sales_invoices!(
        %{date_from: Date.shift(LocalDate.today(), year: -1), submission: :confirmed},
        scope: scope,
        query: &1
      )
    )
  end

  defp distinct(invoices) do
    invoices
    |> Enum.flat_map(fn invoice ->
      Enum.map(
        invoice.settlement_entries,
        &%{
          kind: &1.kind,
          reason: String.trim(&1.reason),
          amount: &1.amount,
          currency: invoice.currency
        }
      )
    end)
    |> Enum.with_index()
    |> Enum.group_by(fn {entry, _recency} -> key(entry) end)
    |> Enum.map(fn {_key, [{latest, recency} | _older] = uses} ->
      {latest, length(uses), recency}
    end)
    |> Enum.sort_by(fn {_entry, count, recency} -> {-count, recency} end)
    |> Enum.map(fn {entry, _count, _recency} -> entry end)
  end

  defp key(entry), do: {entry.kind, String.downcase(entry.reason)}
end
