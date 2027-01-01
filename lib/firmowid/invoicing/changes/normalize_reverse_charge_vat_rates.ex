defmodule Firmowid.Invoicing.Changes.NormalizeReverseChargeVatRates do
  @moduledoc """
  Ash change that normalizes VAT rates on line items based on reverse charge status.

  Works in dual mode:

  - **Attribute mode** (for WizardState) — reads/writes items as an attribute
    containing a list of embedded resource structs.
  - **Argument mode** (for SalesInvoice) — reads/writes items as an action argument
    containing a list of maps for `manage_relationship`.

  When `is_reverse_charge` is true, forces all item VAT rates to the one of reverse
  charge for the buyer (`VatRate.reverse_charge_rate/2`): `"np II"` or `"np I"` for a
  business abroad, `"oo"` for a domestic buyer.
  When switching from reverse charge back to normal, replaces `"oo"` rates
  with the appropriate fallback rate based on buyer context.

  ## Options

    * `:source` — `:attribute` or `:argument` (where to read/write items)
    * `:field` — atom (`:items` for WizardState, `:sales_invoice_items` for SalesInvoice)
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Ksef.VatRate

  @impl true
  def change(changeset, opts, _context) do
    source = opts[:source] || :argument
    field = opts[:field] || :items

    items = read_items(changeset, source, field)

    if is_nil(items) or items == [] do
      changeset
    else
      is_reverse_charge = Ash.Changeset.get_attribute(changeset, :is_reverse_charge)
      target_rate = target_rate(changeset, is_reverse_charge)

      normalized = Enum.map(items, &normalize_item(&1, is_reverse_charge, target_rate))

      write_items(changeset, source, field, normalized)
    end
  end

  defp read_items(changeset, :argument, field), do: Ash.Changeset.get_argument(changeset, field)
  defp read_items(changeset, :attribute, field), do: Ash.Changeset.get_attribute(changeset, field)

  defp write_items(changeset, :argument, field, items), do: Ash.Changeset.set_argument(changeset, field, items)

  defp write_items(changeset, :attribute, field, items), do: Ash.Changeset.force_change_attribute(changeset, field, items)

  @doc "The rate every line takes under reverse charge, or without it a line marked `oo`."
  @spec target_rate(Ash.Changeset.t(), boolean() | nil) :: String.t()
  def target_rate(changeset, is_reverse_charge) do
    buyer_pesel = Ash.Changeset.get_attribute(changeset, :buyer_pesel)
    buyer_type = Ash.Changeset.get_attribute(changeset, :buyer_type)
    other_tax_id? = Ash.Changeset.get_attribute(changeset, :buyer_other_tax_id)

    # A buyer without a country is a Polish one, unless an imported tax ID of an unknown country
    # names them.
    buyer_country =
      Ash.Changeset.get_attribute(changeset, :buyer_country) ||
        if(other_tax_id? != true, do: "PL")

    if is_reverse_charge do
      buyer_id_type =
        CountryCodes.tax_id_type(buyer_country, buyer_pesel, buyer_type, other_tax_id?)

      VatRate.reverse_charge_rate(buyer_country, buyer_id_type)
    else
      VatRate.default_rate(buyer_country, buyer_pesel, buyer_type, other_tax_id?)
    end
  end

  defp normalize_item(item, true, target_rate) do
    set_vat_rate(item, target_rate)
  end

  defp normalize_item(item, _is_reverse_charge, target_rate) do
    current_rate = get_vat_rate(item)

    if current_rate == "oo" do
      set_vat_rate(item, target_rate)
    else
      item
    end
  end

  # Reading vat_rate — handles both structs and maps with atom/string keys
  defp get_vat_rate(%{vat_rate: rate}), do: rate
  defp get_vat_rate(%{"vat_rate" => rate}), do: rate
  defp get_vat_rate(_), do: nil

  # Writing vat_rate — handles both structs and maps with atom/string keys
  defp set_vat_rate(%{__struct__: _} = item, rate), do: %{item | vat_rate: rate}

  defp set_vat_rate(%{} = item, rate) do
    key = if Map.has_key?(item, "vat_rate"), do: "vat_rate", else: :vat_rate
    Map.put(item, key, rate)
  end
end
