defmodule Firmowid.Invoicing.Calculations.ReferenceInvoice do
  @moduledoc """
  Returns the "before" snapshot for a correction invoice: the state it corrects,
  as `SalesInvoiceChain.state_before/2` finds it in the chain of the document it corrects.
  For a VAT invoice, returns `nil` (VAT invoices have no reference).
  """
  use Ash.Resource.Calculation

  import Firmowid.Invoicing.SalesInvoice, only: [is_correction_kind: 1]

  alias Firmowid.Invoicing.Services.SalesInvoiceChain

  # A calculation's dependencies load only the fields named here, and the corrections are
  # ordered by the fields the chain compares.
  @impl true
  def load(_query, _opts, _context) do
    [
      :locked_at,
      :inserted_at,
      :corrected_invoice,
      corrected_invoice: [corrections: [:locked_at, :inserted_at, :sales_invoice_items]]
    ]
  end

  @impl true
  def calculate(records, _opts, _context) do
    Enum.map(records, &reference_for/1)
  end

  defp reference_for(%{ksef_invoice_kind: kind, corrected_invoice: %{corrections: corrections} = corrected} = invoice)
       when is_list(corrections) and is_correction_kind(kind), do: SalesInvoiceChain.state_before(corrected, invoice)

  defp reference_for(_invoice), do: nil
end
