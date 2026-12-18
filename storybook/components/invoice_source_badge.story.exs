defmodule Storybook.Components.InvoiceSourceBadge do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation
  alias PhoenixStorybook.Stories.VariationGroup

  @variants ~w(cost_external cost_ksef sales sales_draft sales_ksef)

  # The views import InvoicingBadges, whose invoice_source_badge/1 delegates to
  # FirmowidUI.Components.InvoiceSourceBadge.
  def function, do: &FirmowidWeb.DesignSystem.Components.InvoicingBadges.invoice_source_badge/1

  def attributes, do: [%Attr{id: :variant, type: :string}, %Attr{id: :size, type: :string}]

  def variations do
    [
      %Variation{id: :default, attributes: %{variant: "cost_external", size: "small"}},
      %VariationGroup{
        id: :big,
        description: "Duże",
        variations:
          for variant <- @variants do
            %Variation{id: String.to_atom(variant), attributes: %{variant: variant, size: "big"}}
          end
      }
    ]
  end
end
