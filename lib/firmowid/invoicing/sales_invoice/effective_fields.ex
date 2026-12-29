defmodule Firmowid.Invoicing.SalesInvoice.EffectiveFields do
  @moduledoc """
  Generates `effective_<field>` expression calculations for correction-aware field access.

  Each calculation resolves to:

      if is_nil(latest_correction), do: <field>, else: latest_correction.<field>

  These are expression calculations — pushed to the DB, filterable, sortable.
  The `sales_invoice_items` relationship is excluded (not a scalar field), while the
  `buyer_display_name_label` calculation is included like a field.
  """

  @effective_fields [
    sale_date: :date,
    due_date: :date,
    currency: :string,
    payment_method: :atom,
    seller_nip: :string,
    seller_display_name: :string,
    seller_address: :string,
    buyer_id: :string,
    buyer_pesel: :string,
    buyer_display_name_label: :string
  ]

  @doc false
  defmacro effective_correction_calculations do
    for {field, type} <- @effective_fields do
      calc_name = :"effective_#{field}"

      quote do
        calculate unquote(calc_name),
                  unquote(type),
                  expr(
                    if is_nil(latest_correction.id) do
                      ^ref(unquote(field))
                    else
                      ^ref([:latest_correction], unquote(field))
                    end
                  )
      end
    end
  end
end
