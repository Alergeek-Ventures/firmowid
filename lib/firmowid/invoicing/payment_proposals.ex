defmodule Firmowid.Invoicing.PaymentProposals do
  @moduledoc """
  The transfers the company's inbox asks to confirm as payments of invoices, all at once: which
  invoice each fits and what agrees. Automatic matching was not sure enough of them to connect them.

  They are the inbox's own pairs, so those a person refused or put aside are not among them. A pair
  can be refused here too, and allowed again.
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    authorizers: [Ash.Policy.Authorizer]

  alias AshMoney.Types.Money
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Invoicing.Actions.ListPaymentProposals
  alias Firmowid.Invoicing.Actions.PaymentMatchRefusal

  @pair_fields [
    side: [
      type: :atom,
      allow_nil?: false,
      constraints: [one_of: [:sales, :cost]],
      description: "Whether the invoice is a sales or a cost one."
    ],
    invoice_id: [type: :uuid, allow_nil?: false],
    transaction_id: [type: :uuid, allow_nil?: false]
  ]

  actions do
    action :list, :map do
      description "List the transfers that fit an unpaid invoice and wait to be confirmed, with what agrees."
      allow_nil? false

      argument :month, :date,
        description: "Any day of the month the transfers were booked in, e.g. 2026-01-01. Without it, all that wait."

      constraints fields: [
                    has_bank_account: [
                      type: :boolean,
                      allow_nil?: false,
                      description:
                        "false when the company has no bank account in Firmowid, so there are no transfers to match."
                    ],
                    count: [type: :integer, allow_nil?: false],
                    proposals: [
                      type: {:array, :map},
                      allow_nil?: false,
                      description:
                        "Those with the most in agreement first, at most 100. When count is higher, call again once these are settled.",
                      constraints: [
                        items: [
                          fields: [
                            side: [
                              type: :atom,
                              allow_nil?: false,
                              constraints: [one_of: [:sales, :cost]],
                              description:
                                "sales: connect it with connect_sales_invoice_transactions; cost: with connect_cost_invoice_transactions."
                            ],
                            refund: [
                              type: :boolean,
                              allow_nil?: false,
                              description: "The seller gives money back: an incoming transfer for a cost invoice."
                            ],
                            agrees: [
                              type: {:array, :atom},
                              allow_nil?: false,
                              constraints: [items: [one_of: [:number, :party, :total]]],
                              description:
                                "What the transfer shares with the invoice: its number in the title, the other party's name, the amount."
                            ],
                            invoice_id: [type: :uuid, allow_nil?: false],
                            invoice_number: [type: :string, allow_nil?: false],
                            invoice_party: [type: :string],
                            invoice_amount: [type: Money, allow_nil?: false],
                            invoice_due_on: [type: :date],
                            transaction_id: [type: :uuid, allow_nil?: false],
                            transfer_party: [type: :string],
                            transfer_amount: [type: Money, allow_nil?: false],
                            transfer_title: [type: :string],
                            booked_on: [type: :date, allow_nil?: false]
                          ]
                        ]
                      ]
                    ]
                  ]

      run ListPaymentProposals
    end

    action :refuse, :map do
      description "Remember that a transfer does not pay an invoice, so the pair is neither linked nor proposed."
      allow_nil? false
      constraints fields: @pair_fields

      argument :invoice_id, :uuid,
        allow_nil?: false,
        description: "ID of the sales or cost invoice of the pair."

      argument :transaction_id, :uuid,
        allow_nil?: false,
        description: "ID of the bank transaction of the pair."

      run {PaymentMatchRefusal, operation: :refuse}
    end

    action :allow_again, :map do
      description "Forget that a transfer does not pay an invoice, so the pair may be linked and proposed again."
      allow_nil? false

      constraints fields:
                    @pair_fields ++
                      [
                        can_be_proposed: [
                          type: :boolean,
                          allow_nil?: false,
                          description:
                            "false when a person unlinked the pair: it can only be linked by hand or with a connect tool."
                        ]
                      ]

      argument :invoice_id, :uuid,
        allow_nil?: false,
        description: "ID of the sales or cost invoice of the pair."

      argument :transaction_id, :uuid,
        allow_nil?: false,
        description: "ID of the bank transaction of the pair."

      run {PaymentMatchRefusal, operation: :allow_again}
    end
  end

  policies do
    # Those whose inbox shows the pairs.
    policy action([:list, :refuse, :allow_again]) do
      authorize_if {AtLeastRole, role: :accountant}
    end
  end
end
