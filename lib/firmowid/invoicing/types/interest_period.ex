defmodule Firmowid.Invoicing.Types.InterestPeriod do
  @moduledoc "Days of a delay at one rate of the statutory interest (`Firmowid.Invoicing.LatePayment`)."
  use Ash.Type.NewType,
    subtype_of: :map,
    constraints: [
      fields: [
        from: [type: :date, allow_nil?: false],
        to: [type: :date, allow_nil?: false],
        days: [type: :integer, allow_nil?: false],
        annual_rate_percent: [type: :decimal, allow_nil?: false],
        source: [type: :string, allow_nil?: false, description: "Where the rate was announced."]
      ]
    ]
end
