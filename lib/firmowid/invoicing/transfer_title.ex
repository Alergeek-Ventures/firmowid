defmodule Firmowid.Invoicing.TransferTitle do
  @moduledoc """
  The title of a transfer that pays an invoice from KSeF: its KSeF number, then the number its
  seller gave it.

  From 1 January 2027 art. 108g of the VAT Act requires the KSeF number in the title of transfers
  between active VAT payers, and lets the payer add the seller's number:
  https://ksef.podatki.gov.pl/pytania-i-odpowiedzi-ksef-20/.
  """

  # A bank takes up to 140 characters. The KSeF number goes first, so only the other one is cut.
  @max_length 140

  @doc "Joins the numbers an invoice has. Without a KSeF number the title is the seller's number alone."
  @spec build(String.t() | nil, String.t() | nil) :: String.t()
  def build(ksef_number, invoice_number) do
    [ksef_number, invoice_number]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(", ")
    |> String.slice(0, @max_length)
  end
end
