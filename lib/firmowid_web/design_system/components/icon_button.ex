defmodule FirmowidWeb.DesignSystem.Components.IconButton do
  @moduledoc """
  Square button that shows only an icon; its label is required and becomes the accessible name.
  """

  use FirmowidUI, :html

  @doc """
  Renders an icon-only button in the small (30px) or big (36px) control size.
  """
  @spec icon_button(map()) :: Phoenix.LiveView.Rendered.t()
  attr :label, :string, required: true, doc: "Accessible name, also shown as the native tooltip."
  attr :size, :string, values: ~w(small big), default: "small"

  attr :variant, :string,
    values: ~w(ghost outline tertiary destructive menu bare),
    default: "ghost"

  attr :native_title, :boolean,
    default: true,
    doc: "false drops the native tooltip, for a button that sits in a `tooltip/1`"

  attr :type, :string, default: "button"
  attr :class, :any, default: nil
  attr :rest, :global, include: ~w(disabled form name value)
  slot :inner_block, required: true

  def icon_button(assigns) do
    ~H"""
    <button
      type={@type}
      aria-label={@label}
      title={@native_title && @label}
      data-variant={@variant}
      class={[
        "fw-button-variant inline-flex shrink-0 cursor-pointer items-center justify-center border transition duration-100 ease-out select-none active:scale-97 disabled:pointer-events-none disabled:opacity-50 phx-click-loading:opacity-75",
        icon_button_size_styles(@size),
        icon_button_variant_styles(@variant),
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  defp icon_button_size_styles("small"), do: "size-7.5 rounded-sm [&>svg]:size-4"
  defp icon_button_size_styles("big"), do: "size-9 rounded-sm [&>svg]:size-6"

  # The menu trigger rests grey, darkens while its row (`group`) is hovered and
  # sits on a grey background while hovered itself, focused or open
  # (`aria-expanded`, set by the Popover hook). Touch screens have no hover.
  defp icon_button_variant_styles("menu"),
    do: [
      "border-transparent text-grey-600 group-hover:text-grey-900",
      "hover:bg-grey-200 hover:text-grey-900 focus-visible:bg-grey-200 focus-visible:text-grey-900",
      "aria-expanded:bg-grey-200 aria-expanded:text-grey-900 disabled:text-grey-400"
    ]

  # No colours of its own: the caller's classes paint it, as for a coloured tile.
  defp icon_button_variant_styles("bare"), do: "border-transparent"

  # The shared button variants come from data-variant (FirmowidUI.Utilities.ButtonStyles).
  defp icon_button_variant_styles(_variant), do: nil
end
