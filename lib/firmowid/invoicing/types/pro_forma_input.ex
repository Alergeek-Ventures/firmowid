defmodule Firmowid.Invoicing.Types.ProFormaInput do
  @moduledoc """
  Editable pro forma input: the fields of `Firmowid.Invoicing.Types.InvoiceInput` a pro forma has, and
  its own number. It states no sale or payment date, and goes neither to KSeF nor out by e-mail. Its
  lines take only what a pro forma saves, so no GTU code or annex 15 mark.
  """
  use Ash.Type.NewType,
    subtype_of: :map,
    constraints: [
      preserve_nil_values?: true,
      fields:
        Firmowid.Invoicing.Types.InvoiceInput.subtype_constraints()[:fields]
        |> Keyword.take([
          :invoice_type,
          :due_date,
          :payment_method,
          :currency,
          :is_cash_account,
          :is_reverse_charge,
          :counterparty_id,
          :seller_account_number,
          :vat_exemption_type,
          :vat_exemption_basis,
          :buyer_type,
          :buyer_id,
          :buyer_full_name,
          :buyer_given_name,
          :buyer_surname,
          :buyer_pesel,
          :buyer_display_name,
          :buyer_address,
          :buyer_country,
          :buyer_address_country,
          :buyer_other_tax_id,
          :buyer_email,
          :buyer_phone,
          :buyer_description,
          :invoice_note,
          :internal_note,
          :sales_invoice_items,
          :settlement_entries,
          :third_parties
        ])
        |> Keyword.put(:sales_invoice_items,
          type: {:array, :map},
          constraints: [
            items: [
              fields:
                Keyword.take(
                  Firmowid.Invoicing.Types.InvoiceItemInput.subtype_constraints()[:fields],
                  Firmowid.Invoicing.Types.ProFormaItem.fields()
                )
            ]
          ]
        )
        |> Keyword.put(:number,
          type: :string,
          constraints: [max_length: 256],
          description: "The pro forma's number, in a sequence of its own. Leave null for the next free one."
        )
    ]

  @doc "The fields a pro forma is entered with."
  @spec fields() :: [atom()]
  def fields, do: Keyword.keys(subtype_constraints()[:fields])
end
