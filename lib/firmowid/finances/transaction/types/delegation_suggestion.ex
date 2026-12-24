defmodule Firmowid.Finances.Transaction.Types.DelegationSuggestion do
  @moduledoc "An unpaid part of a business trip that one transfer may settle."
  use Ash.Type.NewType,
    subtype_of: :map,
    constraints: [
      fields: [
        delegation_id: [type: :uuid, allow_nil?: false],
        payment: [
          type: :atom,
          allow_nil?: false,
          constraints: [one_of: [:advance, :settlement]],
          description: "advance is paid before the trip, settlement evens out its costs afterwards."
        ],
        title: [type: :string, allow_nil?: false, description: "The trip's title."],
        start_date: [type: :date, allow_nil?: false, description: "The first day of the trip."],
        end_date: [type: :date, allow_nil?: false, description: "The last day of the trip."],
        name: [
          type: :string,
          allow_nil?: false,
          description: "The travelling employee's name or email."
        ],
        expected_amount: [
          type: AshMoney.Types.Money,
          allow_nil?: false,
          description: "The amount this part of the trip calls for, positive in both directions."
        ],
        difference: [
          type: AshMoney.Types.Money,
          allow_nil?: false,
          description: "Absolute difference between the transfer and the expected amount."
        ]
      ]
    ]
end
