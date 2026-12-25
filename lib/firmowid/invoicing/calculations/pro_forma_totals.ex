defmodule Firmowid.Invoicing.Calculations.ProFormaTotals do
  @moduledoc "Sums a pro forma's lines: net, VAT and gross, before the settlement's charges and deductions."
  use Ash.Resource.Calculation

  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.Types.ProFormaItem

  @impl true
  def load(_query, _opts, _context), do: [:items]

  @impl true
  def calculate(pro_formas, _opts, _context) do
    Enum.map(pro_formas, fn pro_forma ->
      pro_forma.items
      |> Enum.map(&Map.take(&1, ProFormaItem.fields()))
      |> SalesInvoiceItem.amounts()
      |> Enum.reduce(&Map.merge(&1, &2, fn _field, one, other -> Decimal.add(one, other) end))
    end)
  end
end
