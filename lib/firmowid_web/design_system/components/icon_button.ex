defmodule FirmowidWeb.DesignSystem.Components.IconButton do
  @moduledoc """
  Square button that shows only an icon; its label is required and becomes the accessible name.
  """

  use FirmowidUI, :html
  use FirmowidUI.Primitive

  # Another size has no clause, as when its classes came from a helper.
  @sizes ~w(small big)

  @doc """
  Renders an icon-only button in the small (30px) or big (36px) control size.
  """
  @spec icon_button(map()) :: Phoenix.LiveView.Rendered.t()
  attr :label, :string, required: true, doc: "Accessible name, also shown as the native tooltip."
  variant :size, ~w(small big), default: "small"

  # The shared button variants come from data-variant (FirmowidUI.Utilities.ButtonStyles); menu
  # has its own colours, and bare none (the caller's classes paint it), so it is not exported.
  variant :variant, ~w(ghost outline tertiary destructive menu),
    default: "ghost",
    unexported: ~w(bare)

  attr :native_title, :boolean,
    default: true,
    doc: "false drops the native tooltip, for a button that sits in a `tooltip/1`"

  attr :type, :string, default: "button"
  attr :class, :any, default: nil
  attr :rest, :global, include: ~w(disabled form name value)
  slot :inner_block, required: true

  styles :size, small: "size-7.5 [&>svg]:size-4", big: "size-9 [&>svg]:size-6"

  # The menu trigger rests grey, darkens while its row (`group`) is hovered and
  # sits on a grey background while hovered itself, focused or open
  # (`aria-expanded`, set by the Popover hook). Touch screens have no hover.
  styles :variant,
    menu:
      "border-transparent text-grey-600 group-hover:text-grey-900 hover:bg-grey-200 hover:text-grey-900 focus-visible:bg-grey-200 focus-visible:text-grey-900 aria-expanded:bg-grey-200 aria-expanded:text-grey-900 disabled:text-grey-400"

  # No colours of its own, as for a coloured tile: only the size's rules and a transparent border.
  def icon_button(%{variant: "bare", size: size} = assigns) when size in @sizes do
    ~H"""
    <button
      type={@type}
      aria-label={@label}
      title={@native_title && @label}
      data-size={@size}
      data-variant="bare"
      class={[
        "fw-button-variant fw-icon-button inline-flex shrink-0 cursor-pointer items-center justify-center rounded-sm border border-transparent transition duration-100 ease-out select-none active:scale-97 disabled:pointer-events-none disabled:opacity-50 phx-click-loading:opacity-75",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  def icon_button(%{size: size} = assigns) when size in @sizes do
    ~H"""
    <button
      type={@type}
      aria-label={@label}
      title={@native_title && @label}
      data-size={@size}
      data-variant={@variant}
      class={[
        "fw-button-variant fw-icon-button inline-flex shrink-0 cursor-pointer items-center justify-center rounded-sm border transition duration-100 ease-out select-none active:scale-97 disabled:pointer-events-none disabled:opacity-50 phx-click-loading:opacity-75",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end
end
