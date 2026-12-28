defmodule FirmowidWeb.Invoicing.Components.MatchingComponents do
  @moduledoc "The assistant button and subject shared by the matching panels of invoices and transactions."

  use FirmowidWeb, :html

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Phoenix.LiveView.Rendered

  attr :id, :string, required: true
  attr :accent, :string, required: true
  attr :class, :any, default: nil
  attr :subject, :map, required: true
  attr :question, :string, required: true, doc: "sent right away as the user's first message"
  attr :variant, :string, default: "primary"
  slot :inner_block, required: true

  @doc "Asks the assistant the question in a new conversation about the current invoice or transaction."
  @spec assistant_button(map()) :: Rendered.t()
  def assistant_button(assigns) do
    ~H"""
    <FirmowidUI.Components.Button.button
      id={@id}
      type="button"
      phx-click={
        Phoenix.LiveView.JS.push("ask",
          target: "#firmowid-assistant",
          value: Map.put(@subject, :question, @question)
        )
      }
      class={@class}
      variant={@variant}
      accent={@accent}
      size="small"
    >
      {render_slot(@inner_block)}
    </FirmowidUI.Components.Button.button>
    """
  end

  @doc "Identifies the selected record without putting its internal ID into a chat message."
  @spec subject(Transaction.t() | SalesInvoice.t() | CostInvoice.t()) :: map()
  def subject(%Transaction{id: id}), do: %{subject_type: "transaction", subject_id: id}
  def subject(%SalesInvoice{id: id}), do: %{subject_type: "sales_invoice", subject_id: id}
  def subject(%CostInvoice{id: id}), do: %{subject_type: "cost_invoice", subject_id: id}
end
