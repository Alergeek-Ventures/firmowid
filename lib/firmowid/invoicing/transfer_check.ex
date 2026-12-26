defmodule Firmowid.Invoicing.TransferCheck do
  @moduledoc """
  The titles of transfers that pay invoices, with what to check before paying. It works on what the
  caller read from the invoices and on the public VAT white list, so it needs no account.
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    authorizers: [Ash.Policy.Authorizer]

  actions do
    action :prepare, :map do
      description "Return the title of the transfer that pays each invoice and what to check before paying."
      allow_nil? false

      argument :payer_nip, :string,
        description:
          "NIP of the company that pays, usually the buyer on the invoice. Leave it out to use the signed-in user's company."

      argument :invoices, {:array, :map} do
        allow_nil? false
        description "The invoices to pay, copied character by character from the documents."

        constraints min_length: 1,
                    max_length: 10,
                    items: [
                      fields: [
                        seller_nip: [type: :string, allow_nil?: false],
                        invoice_number: [
                          type: :string,
                          allow_nil?: false,
                          description: "The number the seller gave the invoice."
                        ],
                        ksef_number: [
                          type: :string,
                          description:
                            "The KSeF number exactly as the invoice shows it, with every hyphen, if it shows one."
                        ]
                      ]
                    ]
      end

      constraints fields: [
                    checked_on: [type: :date, allow_nil?: false],
                    payer_vat_status: [type: :string, allow_nil?: false],
                    payer_note: [type: :string],
                    transfers: [type: {:array, :map}, allow_nil?: false],
                    caution: [type: :string, allow_nil?: false]
                  ]

      run Firmowid.Invoicing.Actions.PrepareTransfers
    end
  end

  policies do
    policy action(:prepare) do
      description "Public registers only, also for people without an account (FirmowidMcp.Guest)"
      authorize_if always()
    end
  end
end
