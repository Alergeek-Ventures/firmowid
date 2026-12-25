defmodule Firmowid.Invoicing.Types.GuestProFormaItem do
  @moduledoc "One line of a `Firmowid.Invoicing.Types.GuestProForma`."
  use Ash.Resource, data_layer: :embedded

  alias Firmowid.Ksef.VatRate

  @fields [:name, :quantity, :unit, :unit_price, :vat_rate]
  {:select, rates, default_rate} = VatRate.available_rates("PL", :nip)
  @rates rates
  @default_rate default_rate

  @doc "The fields a line is stated with."
  @spec fields() :: [atom()]
  def fields, do: @fields

  actions do
    defaults [:read, :destroy, create: @fields, update: @fields]
  end

  validations do
    validate attribute_in(:vat_rate, @rates), message: "must be one of: #{Enum.join(rates, ", ")}"
  end

  attributes do
    attribute :name, :string, allow_nil?: false, public?: true, constraints: [max_length: 256]

    attribute :quantity, :decimal,
      allow_nil?: false,
      public?: true,
      constraints: [greater_than: 0, less_than: 1_000_000_000, scale: 6]

    attribute :unit, :string,
      allow_nil?: false,
      public?: true,
      default: "szt.",
      constraints: [max_length: 16]

    attribute :unit_price, :decimal,
      allow_nil?: false,
      public?: true,
      constraints: [min: 0, less_than: 1_000_000_000, scale: 6],
      description: "Net price of one unit. Ask whether a stated price is net or gross when it is unclear."

    attribute :vat_rate, :string,
      allow_nil?: false,
      public?: true,
      default: @default_rate,
      description: "One of: #{Enum.join(@rates, ", ")}."
  end
end
