defmodule Firmowid.Taxes.Forecast.SettledAdvances do
  @moduledoc """
  The advance invoices a settlement invoice settles, each at the state its deduction has: the one
  KSeF held when it stored the settlement. A later correction counts as a document of its own.
  """

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.SalesInvoiceChain

  @doc """
  Returns the advances of the invoice's settlement entries, each at the state the invoice settles,
  with the shares of collective corrections in its `net_value` and `vat_value`. Its lines leave the
  shares out, as they have no VAT rate. The advances need corrections and
  collective_correction_shares, with their correction, loaded.
  """
  @spec linked(struct()) :: [SalesInvoice.t()]
  def linked(invoice) do
    for %{advance_invoice: advance} <- Map.get(invoice, :settlement_entries, []),
        not is_nil(advance),
        do: settled(advance, invoice)
  end

  defp settled(advance, invoice) do
    for share <- SalesInvoiceChain.settled_shares(advance, invoice),
        reduce: SalesInvoiceChain.settled_state(advance, invoice) do
      state ->
        %{
          state
          | net_value: Decimal.add(state.net_value, share.net),
            vat_value: Decimal.add(state.vat_value, share.vat)
        }
    end
  end
end
