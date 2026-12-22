defmodule FirmowidWeb.DesignSystem.Components.EmptyState do
  @moduledoc """
  Placeholder for a region with no data: what belongs here and the action that fills it.
  """

  use FirmowidUI, :html
  use FirmowidUI.Primitive

  @doc """
  Renders an empty state inside a dashed placeholder. `big` suits a page or a
  section of its own; `small` (24px icon, 14px text) a panel or a list.
  """
  @spec empty_state(map()) :: Phoenix.LiveView.Rendered.t()
  attr :title, :string, required: true
  variant :size, ~w(big small), default: "big"
  attr :class, :any, default: nil
  attr :rest, :global
  slot :icon
  slot :inner_block, doc: "Optional description below the title."
  slot :action

  styles :size,
    big: "gap-3 border-grey-200 px-6 py-10",
    small: "gap-2.5 border-grey-300 px-5 py-4"

  styles :size, [big: "text-grey-500 [&>svg]:size-10", small: "text-grey-600 [&>svg]:size-6"], part: "icon"

  styles :size, [big: "gap-3", small: "gap-0.5"], part: "content"
  styles :size, [big: "text-base text-grey-900", small: "text-sm text-black"], part: "title"

  def empty_state(assigns) do
    ~H"""
    <div
      data-size={@size}
      class={[
        "fw-empty-state flex flex-col items-center rounded-sm border border-dashed text-center",
        @class
      ]}
      {@rest}
    >
      <div :if={@icon != []} class="fw-empty-state-icon flex">{render_slot(@icon)}</div>
      <div class="fw-empty-state-content flex flex-col items-center">
        <p class="fw-empty-state-title font-medium">{@title}</p>
        <div
          :if={@inner_block != []}
          class="max-w-md text-sm text-balance text-grey-600 in-data-invoice-screen:leading-snug"
        >
          {render_slot(@inner_block)}
        </div>
      </div>
      <div :if={@action != []} class="mt-3 flex flex-wrap justify-center gap-2">
        {render_slot(@action)}
      </div>
    </div>
    """
  end
end
