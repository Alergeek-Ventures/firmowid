defmodule Firmowid.Finances.Transaction.Types.RefundSuggestion do
  @moduledoc "An overpaid incoming transfer that one outgoing transfer may give back."
  use Ash.Type.NewType,
    subtype_of: :map,
    constraints: [
      fields: [
        transaction_id: [type: :uuid, allow_nil?: false],
        booking_date: [type: :date, allow_nil?: false],
        counterparty_name: [type: :string, allow_nil?: true, description: "Who overpaid."],
        title: [
          type: :string,
          allow_nil?: true,
          description: "The title of the overpaid transfer."
        ],
        amount: [
          type: AshMoney.Types.Money,
          allow_nil?: false,
          description: "The whole overpaid transfer."
        ],
        overpayment: [
          type: AshMoney.Types.Money,
          allow_nil?: false,
          description: "What it has left after the invoices it pays and earlier refunds."
        ]
      ]
    ]
end
