defmodule Firmowid.Invoicing.Types.SettlementEntryInput do
  @moduledoc """
  One charge or deduction entered for an invoice's settlement (FA(3) `Rozliczenie`), before the
  invoice saves it as a `Firmowid.Invoicing.SalesInvoiceSettlementEntry`.

  Embedded, so the browser wizard keeps the entries on its state and nested forms validate each row.
  """
  use Ash.Resource, data_layer: :embedded

  actions do
    defaults [
      :read,
      :destroy,
      create: [:kind, :amount, :reason],
      update: [:kind, :amount, :reason]
    ]
  end

  attributes do
    attribute :kind, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:charge, :deduction]],
      description: "charge adds to the invoice's gross total, deduction (e.g. an advance already paid) subtracts from it."

    # FA(3) amounts carry at most two decimal places.
    attribute :amount, :decimal,
      allow_nil?: false,
      public?: true,
      constraints: [greater_than: 0, scale: 2]

    attribute :reason, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 256, trim?: true, allow_empty?: false]
  end
end
