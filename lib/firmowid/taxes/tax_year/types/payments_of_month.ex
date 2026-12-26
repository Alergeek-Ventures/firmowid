defmodule Firmowid.Taxes.TaxYear.Types.PaymentsOfMonth do
  @moduledoc "The tax and ZUS payments due in a month, each with the transfer that pays it."
  use Ash.Type.NewType,
    subtype_of: :map,
    constraints: [
      fields: [
        month: [type: :date, allow_nil?: false, description: "First day of the month."],
        payments: [
          type: {:array, :map},
          allow_nil?: false,
          description: "The forecast payments due in the month by due date, then those only a transfer shows.",
          constraints: [
            items: [
              fields: [
                expected_transaction_id: [type: :uuid],
                kind: [
                  type: :atom,
                  allow_nil?: false,
                  constraints: [one_of: [:vat, :cit, :pit, :zus]]
                ],
                period: [type: :string, allow_nil?: false, description: "`2026-11` or `2026-Q4`."],
                description: [type: :string],
                due_date: [type: :date],
                expected_amount: [
                  type: :decimal,
                  description: "Amount to pay, in PLN; null when a transfer was seen and it is no longer forecast."
                ],
                amount_from: [
                  type: :atom,
                  constraints: [one_of: [:documents, :past_payments, :entered_by_hand]],
                  description:
                    "What the forecast took the amount from, or entered_by_hand when a person gave it; null when the forecast no longer gives this amount."
                ],
                automatic_amount: [
                  type: :decimal,
                  description: "What Firmowid calculated before a person entered the amount, in PLN; null otherwise."
                ],
                transfer: [
                  type: :atom,
                  allow_nil?: false,
                  constraints: [one_of: [:seen, :not_seen, :unknown]],
                  description: "Whether a transfer paying it is in Firmowid; unknown when an account is behind."
                ],
                paid_amount: [
                  type: :decimal,
                  description: "What the transfer paid, in PLN; null without one."
                ],
                paid_on: [
                  type: :date,
                  description: "The transfer's booking date; null without one."
                ]
              ]
            ]
          ]
        ],
        other_transfers: [
          type: {:array, :map},
          allow_nil?: false,
          description: "Transfers to the tax office or ZUS booked in the month that pay none of `payments`.",
          constraints: [
            items: [
              fields: [
                transaction_id: [type: :uuid, allow_nil?: false],
                to: [type: :atom, allow_nil?: false, constraints: [one_of: [:tax_office, :zus]]],
                pays: [
                  type: :string,
                  description: "Kind and period, such as `vat:2026-10`; null when not told."
                ],
                amount: [type: :decimal, allow_nil?: false],
                booking_date: [type: :date, allow_nil?: false],
                title: [type: :string]
              ]
            ]
          ]
        ],
        bank_fetched_on: [
          type: :date,
          description: "The day until which every connected PLN account is fetched; null when one never was or none is."
        ],
        accounts_behind: [
          type: {:array, :string},
          allow_nil?: false,
          description: "Connected PLN accounts not fetched for more than three days or no longer synchronizing."
        ]
      ]
    ]
end
