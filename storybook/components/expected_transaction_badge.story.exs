defmodule Storybook.Components.ExpectedTransactionBadge do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  def function, do: &FirmowidWeb.DesignSystem.Components.InvoicingBadges.expected_transaction_badge/1

  def attributes, do: [%Attr{id: :direction, type: :string}]

  def variations do
    [
      %Variation{id: :default, attributes: %{direction: "expense"}},
      %Variation{id: :income, description: "Wpływ", attributes: %{direction: "income"}}
    ]
  end
end
