defmodule FirmowidWeb.Assistant.Components.SidePanel do
  @moduledoc "The panel an invoice card opens: beside the chat on the page, over it when narrow."
  use FirmowidWeb, :html

  alias FirmowidUI.Components.Button

  attr :title, :string, required: true
  attr :class, :any, default: nil, doc: "Where the panel sits: beside the chat or over it."
  slot :actions, doc: "Buttons before the closing one."
  slot :inner_block, required: true

  @doc "Renders the panel's bar with the title and the closing button above its scrolled content."
  @spec side_panel(map()) :: Phoenix.LiveView.Rendered.t()
  def side_panel(assigns) do
    ~H"""
    <aside
      id="assistant-invoice-panel"
      class={[
        "grid grid-cols-[minmax(0,1fr)] grid-rows-[auto_minmax(0,1fr)] bg-grey-50 min-block-0",
        @class
      ]}
      aria-label={@title}
    >
      <div class="flex items-center gap-1 ps-4 pe-2 min-block-13">
        <span class="flex-1 truncate leading-normal font-medium text-grey-900">{@title}</span>
        {render_slot(@actions)}
        <Button.button
          type="button"
          variant="ghost"
          size="small"
          class="min-block-9 min-inline-9 pointer-coarse:min-block-11 pointer-coarse:min-inline-11"
          phx-click="invoice_close"
          aria-label={gettext("Close the invoice preview")}
        >
          <Lucideicons.x class="size-5" aria-hidden="true" />
        </Button.button>
      </div>
      <div class="@container overflow-y-auto overscroll-contain px-4 pbs-1 pbe-8 md:px-6">
        {render_slot(@inner_block)}
      </div>
    </aside>
    """
  end
end
