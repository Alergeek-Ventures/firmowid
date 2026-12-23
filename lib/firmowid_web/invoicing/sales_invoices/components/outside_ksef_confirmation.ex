defmodule FirmowidWeb.Invoicing.SalesInvoices.Components.OutsideKsefConfirmation do
  @moduledoc """
  The question asked before an invoice or a correction is issued outside KSeF: that the buyer buys
  for their own use, and that the document is final at once.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidWeb.DesignSystem.Components.CoreComponents

  alias FirmowidUI.Invoicing.Issuance

  attr :number, :string, required: true
  attr :buyer, :string, required: true
  attr :correction?, :boolean, default: false

  slot :confirm, required: true, doc: "the button that issues the document"

  @doc "Renders the modal; open it with `show_modal(\"outside-ksef-confirmation\")`."
  @spec confirmation(map()) :: Phoenix.LiveView.Rendered.t()
  def confirmation(assigns) do
    ~H"""
    <.modal
      id="outside-ksef-confirmation"
      size="large"
      on_cancel={hide_modal("outside-ksef-confirmation")}
    >
      <:header>
        <.modal_heading
          id="outside-ksef-confirmation"
          title={
            if(@correction?,
              do: gettext("Issue correction %{number} outside KSeF?", number: @number),
              else: gettext("Issue invoice %{number} outside KSeF?", number: @number)
            )
          }
        >
          {Issuance.private_purpose(@buyer)}
        </.modal_heading>
      </:header>
      <p class="text-base/[1.35] text-black">
        {Issuance.outside_ksef_notice(if(@correction?, do: :correction, else: :invoice))}
      </p>
      <.modal_footer>
        <.button
          type="button"
          variant="outline"
          size="small"
          phx-click={JS.exec("data-cancel", to: "#outside-ksef-confirmation")}
        >
          {gettext("Back")}
        </.button>
        {render_slot(@confirm)}
      </.modal_footer>
    </.modal>
    """
  end
end
