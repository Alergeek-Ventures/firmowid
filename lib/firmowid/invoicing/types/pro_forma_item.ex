defmodule Firmowid.Invoicing.Types.ProFormaItem do
  @moduledoc """
  One line of a pro forma, as it was issued.

  Embedded: a pro forma never changes after it is issued, so its lines need no table of their own.
  Their amounts come from `Firmowid.Invoicing.SalesInvoiceItem`, like an invoice's.
  """
  use Ash.Resource, data_layer: :embedded

  @fields [:index, :name, :quantity, :unit, :unit_price, :discount, :vat_rate]

  @doc "The fields a line is saved with."
  @spec fields() :: [atom()]
  def fields, do: @fields

  actions do
    defaults [:read, :destroy, create: @fields, update: @fields]
  end

  attributes do
    attribute :index, :integer, allow_nil?: false, public?: true
    attribute :name, :string, allow_nil?: false, public?: true
    attribute :quantity, :decimal, allow_nil?: false, public?: true
    attribute :unit, :string, allow_nil?: false, public?: true
    attribute :unit_price, :decimal, allow_nil?: false, public?: true
    attribute :discount, :decimal, public?: true
    attribute :vat_rate, :string, public?: true
  end
end
