defmodule Storybook.Components.BankBadge do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias FirmowidWeb.DesignSystem.Components.InvoicingBadges
  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation
  alias PhoenixStorybook.Stories.VariationGroup

  def function, do: &InvoicingBadges.bank_badge/1

  def attributes do
    [
      %Attr{id: :bank, type: :string, values: InvoicingBadges.bank_badge_variants()},
      %Attr{id: :size, type: :string}
    ]
  end

  def variations do
    [
      %Variation{id: :default, attributes: %{bank: "PKO BP", size: "full"}},
      %VariationGroup{
        id: :banks,
        description: "Banki",
        variations:
          for {id, bank} <- [
                mbank: "mBank",
                ing: "ING",
                santander: "Santander",
                revolut: "Revolut",
                default: "Default"
              ] do
            %Variation{id: id, attributes: %{bank: bank, size: "full"}}
          end
      },
      %VariationGroup{
        id: :mini,
        description: "Mini",
        variations: [%Variation{id: :mini, attributes: %{bank: "PKO BP", size: "mini"}}]
      }
    ]
  end
end
