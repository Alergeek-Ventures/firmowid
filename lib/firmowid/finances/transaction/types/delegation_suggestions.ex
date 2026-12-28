defmodule Firmowid.Finances.Transaction.Types.DelegationSuggestions do
  @moduledoc "Business trip parts one transfer may settle, apart from those another transfer already pays."
  use Ash.Type.NewType,
    subtype_of: :map,
    constraints: [
      fields: [
        suggestions: [
          type: {:array, Firmowid.Finances.Transaction.Types.DelegationSuggestion},
          allow_nil?: false,
          description: "Unpaid parts the transfer may pay, best match first."
        ],
        already_paid: [
          type: {:array, Firmowid.Finances.Transaction.Types.DelegationSuggestion},
          allow_nil?: false,
          description:
            "Parts that fit the transfer as well, left out of suggestions because another transfer already pays them."
        ]
      ]
    ]
end
