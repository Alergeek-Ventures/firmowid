defmodule Firmowid.Taxes.VatExemptionLimit do
  @moduledoc """
  The yearly sales limit of the art. 113 VAT exemption, checked for an invoice about to be issued.

  The limit is 240 000 PLN net from 2026, and no other amount is announced for 2027 (art. 113
  ust. 1, https://eli.gov.pl/api/acts/DU/2026/1263/text/U/D20261263Lj.pdf). Only domestic invoices
  in Firmowid count, so the total can be lower than the sales the law counts.
  """

  alias Firmowid.Core.Organization
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.VatExemption
  alias Firmowid.Taxes.Forecast.SettledAdvances

  @limit Decimal.new(240_000)
  @first_year 2026

  @doc "The yearly limit in PLN."
  @spec limit() :: Decimal.t()
  def limit, do: @limit

  @doc """
  The year's domestic sales with the draft included, for a seller exempt under art. 113. Returns
  nil when the limit does not concern the draft or its value in PLN is not known yet.
  """
  @spec after_invoice(map(), Organization.t(), Firmowid.Scope.t()) ::
          %{year: integer(), total: Decimal.t(), exceeded?: boolean()} | nil
  def after_invoice(
        %{invoice_type: :poland, sale_date: %Date{year: year}} = draft,
        %{is_vat_payer: false, vat_exemption_type: :art_113},
        scope
      )
      when year >= @first_year do
    if draft.currency == "PLN" or Enum.all?(draft.sales_invoice_items, & &1.currency_rate) do
      total = year |> issued_invoices(scope) |> total(draft)
      %{year: year, total: total, exceeded?: exceeded?(total)}
    end
  end

  def after_invoice(_draft, _organization, _scope), do: nil

  @doc "Whether sales of this value end the exemption: exactly the limit does not."
  @spec exceeded?(Decimal.t()) :: boolean()
  def exceeded?(total), do: Decimal.gt?(total, @limit)

  @doc """
  Adds up the exempt domestic sales in PLN: the draft, and each invoice as its latest correction
  leaves it, without the advances it settles, which are invoices of their own.
  """
  @spec total([map()], map()) :: Decimal.t()
  def total(invoices, draft) do
    counted = [draft | Enum.map(invoices, &(&1.latest_correction || &1))]
    advances = Enum.flat_map(invoices, &SettledAdvances.linked/1)

    Decimal.sub(exempt_sales(counted), exempt_sales(advances))
  end

  defp exempt_sales(invoices) do
    for %{invoice_type: :poland} = invoice <- invoices,
        VatExemption.seller_exemption?(invoice.vat_exemption_type),
        %{vat_rate: "zw"} = item <- invoice.sales_invoice_items,
        reduce: Decimal.new(0) do
      # A PLN invoice has no rate; an issued one in another currency always has.
      sum -> Decimal.add(sum, Decimal.mult(item.net_value, item.currency_rate || 1))
    end
  end

  defp issued_invoices(year, scope) do
    items = [sales_invoice_items: [:net_value]]
    current = items ++ [latest_correction: items]

    Invoicing.list_sales_invoices!(
      %{
        date_from: Date.new!(year, 1, 1),
        date_to: Date.new!(year, 12, 31),
        date_field: :sale_date,
        submission: :confirmed
      },
      scope: scope,
      load: current ++ [settlement_entries: [advance_invoice: current]]
    )
  end
end
