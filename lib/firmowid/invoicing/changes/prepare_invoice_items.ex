defmodule Firmowid.Invoicing.Changes.PrepareInvoiceItems do
  @moduledoc """
  Supplies line ordering and contextual VAT defaults before relationship changes.

  On an invoice under the margin scheme a line without a VAT rate keeps none. So does the line a
  correction from KSeF states for the scheme it ends, which it no longer marks: such a correction of
  invoices Firmowid does not hold has one line for each group of its totals.
  """
  use Ash.Resource.Change

  import Firmowid.Invoicing.SalesInvoice, only: [is_correction_kind: 1]

  alias Firmowid.Ksef.VatRate

  @doc "Defaults omitted item indices and VAT rates using the invoice's buyer identity."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, _context) do
    case Ash.Changeset.get_argument(changeset, :sales_invoice_items) do
      items when is_list(items) ->
        rate = if not margin_scheme_lines?(changeset), do: default_rate(changeset)

        items =
          items
          |> Enum.with_index()
          |> Enum.map(fn {item, index} ->
            item
            |> default_if_nil(:index, index)
            |> default_if_nil(:vat_rate, rate)
          end)

        Ash.Changeset.set_argument(changeset, :sales_invoice_items, items)

      _ ->
        changeset
    end
  end

  defp margin_scheme_lines?(changeset) do
    not is_nil(Ash.Changeset.get_attribute(changeset, :margin_scheme)) or
      ends_margin_scheme?(changeset)
  end

  # The parser reports the scheme's total (P_13_11) as the group without a rate.
  defp ends_margin_scheme?(changeset) do
    with kind when is_correction_kind(kind) <-
           Ash.Changeset.get_attribute(changeset, :ksef_invoice_kind),
         nil <- Ash.Changeset.get_attribute(changeset, :corrected_invoice_id),
         %{net_groups: groups} <- Ash.Changeset.get_argument(changeset, :ksef_vat) do
      Enum.any?(groups, &(&1.rates == [nil]))
    else
      _other -> false
    end
  end

  defp default_rate(changeset) do
    VatRate.default_rate(
      Ash.Changeset.get_attribute(changeset, :buyer_country),
      Ash.Changeset.get_attribute(changeset, :buyer_pesel),
      Ash.Changeset.get_attribute(changeset, :buyer_type),
      Ash.Changeset.get_attribute(changeset, :buyer_other_tax_id)
    )
  end

  defp default_if_nil(item, field, default) do
    key = if Map.has_key?(item, to_string(field)), do: to_string(field), else: field
    if is_nil(item[key]), do: Map.put(item, key, default), else: item
  end
end
