defmodule Firmowid.Finances.Transaction.Types.MissingInvoices do
  @moduledoc "The payments still without an invoice, summed up by who was paid."
  use Ash.Type.NewType,
    subtype_of: :map,
    constraints: [
      fields: [
        covered_until: [
          type: :date,
          allow_nil?: false,
          description:
            "Payments booked later are not here yet: for its first ten days a month still closes the previous one."
        ],
        count: [type: :integer, allow_nil?: false, description: "Payments that miss an invoice."],
        totals: [
          type: {:array, :map},
          allow_nil?: false,
          description: "One sum per currency. Never add up different currencies.",
          constraints: [
            items: [
              fields: [
                amount: [type: AshMoney.Types.Money, allow_nil?: false],
                count: [type: :integer, allow_nil?: false]
              ]
            ]
          ]
        ],
        payees: [
          type: {:array, :map},
          allow_nil?: false,
          description:
            "Who was paid, the largest sum first within a currency. Somebody paid in two currencies has a row for each.",
          constraints: [
            items: [
              fields: [
                payee: [type: :string, allow_nil?: false],
                amount: [type: AshMoney.Types.Money, allow_nil?: false],
                count: [type: :integer, allow_nil?: false],
                transfers: [
                  type: {:array, :map},
                  allow_nil?: false,
                  description: "The latest payments; fewer than count when there are more.",
                  constraints: [
                    items: [
                      fields: [
                        id: [type: :uuid, allow_nil?: false, description: "The transaction's ID."],
                        booked_on: [type: :date, allow_nil?: false],
                        amount: [type: AshMoney.Types.Money, allow_nil?: false]
                      ]
                    ]
                  ]
                ]
              ]
            ]
          ]
        ],
        payees_not_listed: [
          type: :integer,
          allow_nil?: false,
          description: "How many more payees there are; the totals include them."
        ],
        without_payee: [
          type: :map,
          allow_nil?: false,
          description:
            "Outgoing payments whose bank entry names no recipient, such as fees and some card payments. The inbox " <>
              "does not show them, and they are not in the counts and sums above.",
          constraints: [
            fields: [
              count: [type: :integer, allow_nil?: false],
              totals: [
                type: {:array, :map},
                allow_nil?: false,
                description: "One sum per currency. Never add up different currencies.",
                constraints: [
                  items: [
                    fields: [
                      amount: [type: AshMoney.Types.Money, allow_nil?: false],
                      count: [type: :integer, allow_nil?: false]
                    ]
                  ]
                ]
              ],
              transfers: [
                type: {:array, :map},
                allow_nil?: false,
                description: "The largest ones; fewer than count when there are more.",
                constraints: [
                  items: [
                    fields: [
                      id: [type: :uuid, allow_nil?: false, description: "The transaction's ID."],
                      booked_on: [type: :date, allow_nil?: false],
                      amount: [type: AshMoney.Types.Money, allow_nil?: false],
                      title: [type: :string]
                    ]
                  ]
                ]
              ]
            ]
          ]
        ]
      ]
    ]
end
