defmodule Firmowid.Taxes.Forecast.SettledAdvances do
  @moduledoc """
  The advance invoices a settlement invoice settles, each at the state its deduction has: the one
  KSeF held when it stored the settlement. A later correction counts as a document of its own.
  """

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.SalesInvoiceChain

  @doc """
  Returns the advances of the invoice's settlement entries, each at the state the invoice settles.
  The advances need corrections loaded.
  """
  @spec linked(struct()) :: [SalesInvoice.t()]
  def linked(invoice) do
    for %{advance_invoice: advance} <- Map.get(invoice, :settlement_entries, []),
        not is_nil(advance),
        do: SalesInvoiceChain.settled_state(advance, invoice)
  end
end
