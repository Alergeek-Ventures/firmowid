defmodule FirmowidWeb.Invoicing.ProFormas.Components.ProFormaStatus do
  @moduledoc "Says what became of a pro forma: whether an invoice was made from it."
  use FirmowidWeb, :html

  alias FirmowidWeb.DesignSystem.Components.Badge

  attr :pro_forma, :map, required: true, doc: "with its `:sales_invoice` loaded"

  @doc "Renders the status as a badge."
  @spec pro_forma_status(map()) :: Phoenix.LiveView.Rendered.t()
  def pro_forma_status(assigns) do
    ~H"""
    <Badge.badge tone={if issued_invoice?(@pro_forma), do: "success", else: "neutral"}>
      <%= cond do %>
        <% is_nil(@pro_forma.sales_invoice) -> %>
          {pgettext("pro forma", "Issued")}
        <% issued_invoice?(@pro_forma) -> %>
          {gettext("Invoice issued")}
        <% true -> %>
          {gettext("Invoice draft")}
      <% end %>
    </Badge.badge>
    """
  end

  defp issued_invoice?(%{sales_invoice: nil}), do: false
  defp issued_invoice?(%{sales_invoice: invoice}), do: not is_nil(invoice.invoice_number)
end
