defmodule Firmowid.Taxes.VatExemptionLimit do
  @moduledoc """
  The yearly sales limit of the art. 113 VAT exemption, checked for an invoice about to be issued.

  The limit is 240 000 PLN net from 2026, and no other amount is announced for 2027 (art. 113
  ust. 1, https://eli.gov.pl/api/acts/DU/2026/1263/text/U/D20261263Lj.pdf). Only domestic invoices
  in Firmowid under art. 113 count, so the total can be lower than the sales the law counts: that
  includes some sales exempt under art. 43, such as real estate (art. 113 ust. 2 pkt 2).
  """

  alias Firmowid.Core.Organization
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Services.SalesInvoiceChain
  alias Firmowid.Invoicing.VatExemption

  @limit Decimal.new(240_000)
  # From 90% of the limit the next invoice can already be the one that exceeds it.
  @near Decimal.new(216_000)
  @first_year 2026

  @type result :: %{
          total: Decimal.t(),
          status: :below | :near | :uncertain | :exceeded,
          unlinked_deductions: Decimal.t(),
          before_excess?: boolean()
        }

  @doc "The yearly limit in PLN."
  @spec limit() :: Decimal.t()
  def limit, do: @limit

  @doc """
  Checks the year's domestic sales with the draft included, for a seller exempt under art. 113.
  Returns nil when the limit does not concern the draft or its value in PLN is not known yet.
  """
  @spec after_invoice(map(), Organization.t(), Firmowid.Scope.t()) :: result() | nil
  def after_invoice(
        %{invoice_type: :poland, sale_date: %Date{year: year}} = draft,
        %{is_vat_payer: false} = organization,
        scope
      )
      when year >= @first_year do
    if art_113?(organization) and art_113?(draft) and
         (draft.currency == "PLN" or Enum.all?(draft.sales_invoice_items, & &1.currency_rate)) do
      year |> issued_invoices(scope) |> check(draft)
    end
  end

  def after_invoice(_draft, _organization, _scope), do: nil

  @doc """
  Adds the draft to the year's issued invoices and compares the total with the limit.

  `unlinked_deductions` is by how much the total may be too high: a deduction names no advance
  invoice unless KSeF gave it, so an advance it settles is not left out. The status is
  `:uncertain` only when that amount decides whether the limit is exceeded.

  `before_excess?` tells that the sales up to the draft's date do not exceed the limit as surely as
  the year's do. The exemption ends from the sale that exceeded the limit (art. 113 ust. 5), so the
  draft can then still be exempt.
  """
  @spec check([map()], map()) :: result()
  def check(invoices, draft) do
    year = compare(invoices, draft)

    up_to_draft =
      invoices
      |> Enum.reject(&Date.after?(current(&1).sale_date, draft.sale_date))
      |> compare(draft)

    Map.put(
      year,
      :before_excess?,
      year.status in [:uncertain, :exceeded] and
        up_to_draft.status not in [:exceeded, year.status]
    )
  end

  defp compare(invoices, draft) do
    total = total(invoices, draft)

    unlinked_deductions =
      Enum.reduce(
        invoices,
        unlinked_deductions(draft, draft),
        &Decimal.add(unlinked_deductions(&1, current(&1)), &2)
      )

    status =
      cond do
        total |> Decimal.sub(unlinked_deductions) |> exceeded?() -> :exceeded
        exceeded?(total) -> :uncertain
        Decimal.gte?(total, @near) -> :near
        true -> :below
      end

    %{total: total, unlinked_deductions: unlinked_deductions, status: status}
  end

  # Exactly the limit keeps the exemption.
  defp exceeded?(total), do: Decimal.gt?(total, @limit)

  # The exempt domestic sales in PLN: the draft, and each invoice as its latest correction leaves
  # it, without the advances it settles as it settled them, which are invoices of their own.
  # A collective correction is left out of both, as it states no invoice's part per exemption.
  defp total(invoices, draft) do
    advances =
      for %{settlement_entries: entries} = invoice <- invoices,
          %{advance_invoice: advance} when not is_nil(advance) <- entries,
          do: SalesInvoiceChain.settled_state(advance, invoice)

    [draft | Enum.map(invoices, &current/1)]
    |> exempt_sales()
    |> Decimal.sub(exempt_sales(advances))
    |> Decimal.round(2)
  end

  # A correction carries no deductions of its own. They cannot lower the total by more than the
  # invoice adds to it, which is nothing once it is cancelled. A correction of an invoice that is not
  # in Firmowid can be negative.
  defp unlinked_deductions(invoice, current) do
    deductions =
      for %{kind: :deduction, advance_invoice_id: nil} = deduction <- invoice.settlement_entries,
          item <- Enum.take(invoice.sales_invoice_items, 1),
          reduce: Decimal.new(0) do
        sum -> Decimal.add(sum, in_pln(deduction.amount, item))
      end

    [current] |> exempt_sales() |> Decimal.max(0) |> Decimal.min(deductions) |> Decimal.round(2)
  end

  defp current(invoice), do: invoice.latest_correction || invoice

  # Other programs word the basis their own way, which an import from KSeF keeps as `:other`.
  defp art_113?(%{vat_exemption_type: :other, vat_exemption_basis: basis}),
    do: is_binary(basis) and basis =~ ~r/\bart\w*\.?\s*113\b/iu

  defp art_113?(%{vat_exemption_type: type}), do: VatExemption.seller_exemption?(type)

  defp exempt_sales(invoices) do
    for %{invoice_type: :poland} = invoice <- invoices,
        art_113?(invoice),
        %{vat_rate: "zw"} = item <- invoice.sales_invoice_items,
        reduce: Decimal.new(0) do
      sum -> Decimal.add(sum, in_pln(item.net_value, item))
    end
  end

  # A PLN invoice has no rate; an issued one in another currency always has.
  defp in_pln(amount, item), do: Decimal.mult(amount, item.currency_rate || 1)

  defp issued_invoices(year, scope) do
    items = [sales_invoice_items: [:net_value]]
    current = items ++ [latest_correction: items]
    settled = items ++ [corrections: items]

    Invoicing.list_sales_invoices!(
      %{
        date_from: Date.new!(year, 1, 1),
        date_to: Date.new!(year, 12, 31),
        date_field: :sale_date,
        submission: :confirmed
      },
      scope: scope,
      load: current ++ [settlement_entries: [advance_invoice: settled]]
    )
  end
end
