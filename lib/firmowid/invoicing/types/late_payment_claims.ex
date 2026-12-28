defmodule Firmowid.Invoicing.Types.LatePaymentClaims do
  @moduledoc "The interest and compensation the law lets the company claim for overdue sales invoices."
  use Ash.Type.NewType,
    subtype_of: :map,
    constraints: [
      fields: [
        calculated_on: [
          type: :date,
          allow_nil?: false,
          description: "The interest counts every day of the delay up to this one."
        ],
        invoices: [
          type: {:array, :map},
          allow_nil?: false,
          constraints: [
            items: [
              fields: [
                invoice_id: [type: :uuid, allow_nil?: false],
                invoice_number: [type: :string, allow_nil?: false],
                buyer: [type: :string],
                amount_due: [type: AshMoney.Types.Money, allow_nil?: false],
                due_date: [
                  type: :date,
                  allow_nil?: false,
                  description: "The date on the invoice."
                ],
                last_day_to_pay: [
                  type: :date,
                  allow_nil?: false,
                  description: "due_date, or the next working day when it falls on a day off."
                ],
                days_late: [type: :integer, allow_nil?: false],
                interest: [type: AshMoney.Types.Money, allow_nil?: false],
                interest_periods: [
                  type: {:array, :map},
                  allow_nil?: false,
                  constraints: [
                    items: [
                      fields: [
                        from: [type: :date, allow_nil?: false],
                        to: [type: :date, allow_nil?: false],
                        days: [type: :integer, allow_nil?: false],
                        annual_rate_percent: [type: :decimal, allow_nil?: false],
                        source: [
                          type: :string,
                          allow_nil?: false,
                          description: "Where the rate was announced."
                        ]
                      ]
                    ]
                  ]
                ],
                compensation_eur: [type: :integer, allow_nil?: false],
                compensation: [
                  type: AshMoney.Types.Money,
                  allow_nil?: false,
                  description: "compensation_eur in PLN."
                ],
                euro_rate: [type: :decimal, allow_nil?: false],
                euro_rate_table: [type: :string, allow_nil?: false]
              ]
            ]
          ]
        ],
        total_amount_due: [type: AshMoney.Types.Money, allow_nil?: false],
        total_interest: [type: AshMoney.Types.Money, allow_nil?: false],
        total_compensation: [type: AshMoney.Types.Money, allow_nil?: false],
        not_calculated: [
          type: {:array, :map},
          allow_nil?: false,
          constraints: [
            items: [
              fields: [
                invoice_id: [type: :uuid, allow_nil?: false],
                reason: [
                  type: :atom,
                  allow_nil?: false,
                  constraints: [
                    one_of: [
                      :nothing_overdue,
                      :partially_paid,
                      :payment_term_unclear,
                      :private_buyer,
                      :foreign_buyer,
                      :foreign_currency,
                      :rate_unknown
                    ]
                  ]
                ]
              ]
            ]
          ]
        ],
        bank_accounts: [
          type: {:array, :map},
          allow_nil?: false,
          description:
            "The company's connected PLN accounts and when each was last synced; empty for one that never was.",
          constraints: [
            items: [
              fields: [name: [type: :string], last_synced_at: [type: :utc_datetime_usec]]
            ]
          ]
        ]
      ]
    ]
end
