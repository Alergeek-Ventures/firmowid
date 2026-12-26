defmodule Firmowid.Invoicing.Types.PayeeCheck do
  @moduledoc "What the VAT white list and the seller's earlier invoices say about an account to pay."
  use Ash.Type.NewType,
    subtype_of: :map,
    constraints: [
      fields: [
        seller: [type: :string, description: "The seller's name when an invoice was given."],
        nip: [type: :string, allow_nil?: false],
        account_number: [type: :string, allow_nil?: false],
        vat_status: [
          type: :atom,
          allow_nil?: false,
          constraints: [one_of: [:active, :exempt, :not_registered, :invalid_nip, :unavailable]],
          description:
            "The NIP in the VAT register today. exempt: registered as exempt from VAT. " <>
              "not_registered: the register does not have it, as with many small businesses. " <>
              "invalid_nip: no taxpayer has this number. " <>
              "unavailable: the register does not answer now."
        ],
        account_in_register: [
          type: :atom,
          allow_nil?: false,
          constraints: [
            one_of: [
              :listed,
              :not_listed,
              :not_an_active_vat_payer,
              :not_a_polish_account,
              :daily_limit,
              :unavailable
            ]
          ],
          description:
            "Whether the register has the account under this NIP today. not_an_active_vat_payer: it did not " <>
              "confirm it, but it need not have the accounts of others than active VAT payers. not_a_polish_account: it " <>
              "has only Polish ones. Neither means that the account is wrong. daily_limit: Firmowid's " <>
              "questions to the register for today are used up."
        ],
        register_answered_at: [
          type: :string,
          description: "When the register answered about the account, Polish time."
        ],
        register_confirmation: [
          type: :string,
          description: "The register's confirmation number (identyfikator zapytania) of that answer."
        ],
        earlier_invoices: [
          type: :atom,
          allow_nil?: false,
          constraints: [
            one_of: [:same_account, :same_account_unpaid, :other_account, :no_earlier_invoices]
          ],
          description:
            "The account against the seller's earlier invoices in Firmowid. same_account_unpaid: they give " <>
              "it, but no transfer is linked to any of them, so they do not confirm it. other_account: they gave " <>
              "previous_account."
        ],
        previous_account: [type: :string],
        previous_account_on: [
          type: :date,
          description: "The date of the newest invoice with previous_account."
        ]
      ]
    ]
end
