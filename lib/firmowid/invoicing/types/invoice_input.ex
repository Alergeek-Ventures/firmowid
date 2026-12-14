defmodule Firmowid.Invoicing.Types.InvoiceInput do
  @moduledoc "Editable invoice input. Seller identity is derived from the scoped organization."
  use Ash.Type.NewType,
    subtype_of: :map,
    constraints: [
      preserve_nil_values?: true,
      fields: [
        invoice_type: [type: :atom, constraints: [one_of: [:poland, :foreign]]],
        ksef_invoice_kind: [
          type: :atom,
          constraints: [one_of: [:vat, :advance]],
          description:
            "vat (default) for a regular invoice; advance for an advance invoice (KSeF ZAL) " <>
              "documenting a payment received in full before the sale, with sale_date as the payment date."
        ],
        invoice_number: [type: :string],
        issue_date: [type: :date],
        sale_date: [type: :date],
        due_date: [type: :date],
        paid_on: [
          type: :date,
          description:
            "The day a VAT invoice was paid in full, no later than its issue date. It is then issued as paid, " <>
              "with no due date. Leave null for an invoice the buyer still has to pay, and for an advance invoice."
        ],
        payment_method: [
          type: :atom,
          constraints: [one_of: [:cash, :card, :voucher, :check, :credit, :transfer, :mobile]]
        ],
        currency: [type: :string],
        is_cash_account: [
          type: :boolean,
          description:
            "Cash accounting of VAT (metoda kasowa). Leave null to use the organization's usual choice; set it only when the user asks."
        ],
        is_reverse_charge: [type: :boolean],
        related_parties: [
          type: :boolean,
          description: "Whether the buyer is related to the seller (KSeF marker TP)."
        ],
        receipt_invoice: [
          type: :boolean,
          description: "Whether the invoice documents a sale already rung up on a fiscal cash register (KSeF marker FP)."
        ],
        skip_invoicing: [type: :boolean],
        counterparty_id: [type: :uuid_v7],
        seller_account_number: [type: :string],
        vat_exemption_type: [
          type: :atom,
          constraints: [one_of: Firmowid.Invoicing.VatExemption.valid_types()]
        ],
        vat_exemption_basis: [type: :string],
        buyer_type: [type: :atom, constraints: [one_of: [:company, :individual]]],
        buyer_id: [type: :string],
        buyer_full_name: [type: :string],
        buyer_given_name: [type: :string],
        buyer_surname: [type: :string],
        buyer_pesel: [type: :string],
        buyer_display_name: [type: :string],
        buyer_address: [type: :string],
        buyer_country: [type: :string],
        buyer_address_country: [type: :string],
        buyer_other_tax_id: [
          type: :boolean,
          description:
            "True when buyer_id of a company in another EU country is a tax ID other than its EU VAT number " <>
              "(KSeF KodKraju+NrID), such as a company not registered for EU VAT. Leave null or false otherwise: " <>
              "an EU company's buyer_id is then its EU VAT number."
        ],
        buyer_is_different_mail_address: [type: :boolean],
        buyer_mail_address: [type: :string],
        buyer_mail_country: [type: :string],
        buyer_email: [type: :string],
        buyer_phone: [type: :string],
        buyer_description: [type: :string],
        should_send_emails: [type: :boolean],
        invoice_note: [type: :string],
        internal_note: [type: :string, constraints: [max_length: 10_000]],
        correction_reason: [type: :string, constraints: [max_length: 256]],
        correction_effect: [
          type: :atom,
          constraints: [one_of: [:original_date, :issue_date, :other_dates]],
          description:
            "The period a correction changes VAT in (FA(3) TypKorekty): on the corrected invoice's date " <>
              "(original_date, 1), on its own issue date (issue_date, 2) or on other dates (other_dates, 3). " <>
              "Leave null when the correction does not state it."
        ],
        sales_invoice_items: [type: {:array, Firmowid.Invoicing.Types.InvoiceItemInput}],
        settlement_entries: [
          type: {:array, Firmowid.Invoicing.Types.SettlementEntryInput},
          description:
            "Charges and deductions settled on the invoice (FA(3) Rozliczenie), such as a deposit charged " <>
              "or an advance already paid. They change only the amount due, never the invoice's totals. " <>
              "Leave null to keep a draft's saved entries."
        ],
        third_parties: [
          type: {:array, Firmowid.Invoicing.Types.ThirdPartyInput},
          description:
            "Third parties of the invoice (FA(3) Podmiot3) besides the seller and the buyer, such as a recipient, " <>
              "a payer or a municipality's school, at most 100. A party with a NIP or internal ID gets the invoice " <>
              "in KSeF. Leave null to keep a draft's saved parties; a correction then keeps the corrected " <>
              "invoice's, and its additional buyers cannot change. Firmowid issues no invoice naming a factor."
        ]
      ]
    ]
end
