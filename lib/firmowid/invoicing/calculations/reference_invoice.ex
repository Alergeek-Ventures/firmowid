defmodule Firmowid.Invoicing.Calculations.ReferenceInvoice do
  @moduledoc """
  Returns the "before" snapshot for a correction (KOR) invoice.

  For a VAT invoice, returns `nil` (VAT invoices have no reference).
  For a KOR invoice, returns the previous correction in timestamp order,
  or the original VAT invoice if this is the first correction.

  Requires `corrected_invoice` with `corrections` (and their `sales_invoice_items`)
  to be loaded before this calculation is invoked.
  """
  use Ash.Resource.Calculation

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Utilities.SafeTimestamp

  # A calculation's dependencies load only the fields named here, and the corrections are
  # ordered by their timestamps.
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

  defp reference_for(%{ksef_invoice_kind: :vat}), do: nil

  defp reference_for(%{ksef_invoice_kind: :kor, corrected_invoice: %{corrections: corrections}} = invoice)
       when is_list(corrections) do
    state_before(invoice.corrected_invoice, invoice.id, SafeTimestamp.safe_timestamp(invoice))
  end

  defp reference_for(_), do: nil

  @doc """
  Returns the state before the correction `id` of `corrected_invoice` with `timestamp`: the
  latest of its `corrections` (with their timestamps) not after it, or the invoice itself.
  """
  @spec state_before(SalesInvoice.t(), Ecto.UUID.t() | nil, DateTime.t()) :: SalesInvoice.t()
  def state_before(%SalesInvoice{corrections: corrections} = corrected_invoice, id, timestamp) do
    corrections
    |> Enum.reject(&(&1.id == id or SafeTimestamp.safe_after?(&1, timestamp)))
    |> Enum.max_by(&SafeTimestamp.safe_timestamp/1, DateTime, fn -> corrected_invoice end)
  end
end
