defmodule Firmowid.Taxes.Forecast.SettledAdvances do
  @moduledoc """
  The advance invoices a settlement invoice settles, each at its current state: the one
  its latest correction leaves rather than the amount it first stated.
  """

  alias Firmowid.Invoicing.SalesInvoice

  @doc """
  Returns the advances of the invoice's settlement entries, each at its current state.
  The advances need latest_correction loaded.
  """
  @spec linked(struct()) :: [SalesInvoice.t()]
  def linked(invoice) do
    for %{advance_invoice: advance} <- Map.get(invoice, :settlement_entries, []),
        not is_nil(advance),
        do: current(advance)
  end

  defp current(%SalesInvoice{latest_correction: %SalesInvoice{} = correction}), do: correction
  defp current(invoice), do: invoice
end
