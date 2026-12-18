defmodule FirmowidUI.Components.Button do
  @moduledoc """
  App-owned button primitive for the design system.

  Its API is aligned with the Figma button taxonomy; the classes it shares with
  button-styled links live in `FirmowidUI.Utilities.ButtonStyles`.
  """

  use FirmowidUI, :html
  use FirmowidUI.Primitive

  alias FirmowidUI.Utilities.ButtonStyles

  @doc """
  Renders a design-system button.

  ## Examples

      <.button variant="primary">Save</.button>
      <.button variant="outline" size="small" type="button">Cancel</.button>
      <.button variant="primary" accent="teal">Continue</.button>
      <.button as="label" for="upload-input" variant="tertiary">Upload</.button>
      <.button variant="unstyled" type="button" class="w-full text-left">Open row</.button>
  """
  @spec button(map()) :: Phoenix.LiveView.Rendered.t()
  attr :class, :any, default: nil, doc: "Additional classes merged into the component."

  attr :rest, :global, include: ~w(disabled form name value aria-label phx-click phx-disable-with for)

  attr :as, :string,
    default: "button",
    values: ["button", "label"],
    doc: "Underlying HTML element used to render the component."

  variant :accent,
    from: ButtonStyles,
    doc: "Accent of the variants that have several colourways."

  variant :size, from: ButtonStyles, doc: "Figma-aligned size modifier."

  attr :type, :string,
    default: "submit",
    values: ["submit", "button", "reset"],
    doc: "Native HTML button type."

  variant :variant,
    from: ButtonStyles,
    unexported: ~w(unstyled icon filter),
    doc: "Figma-aligned button variant."

  slot :inner_block, required: true

  # Not design variants, so not exported to Doop: no classes of its own (the caller's paint it),
  # Figma's filter chip and a bare icon. Each would be its own component.
  def button(%{variant: "unstyled"} = assigns) do
    ~H"""
    <.dynamic_tag tag_name={@as} {tag_type(@as, @type)} class={@class} {@rest}>
      {render_slot(@inner_block)}
    </.dynamic_tag>
    """
  end

  def button(%{variant: "filter"} = assigns) do
    ~H"""
    <.dynamic_tag
      tag_name={@as}
      {tag_type(@as, @type)}
      class={[
        "inline-flex h-fit items-center justify-center gap-2 rounded-full border border-grey-200 bg-grey-100 px-2 py-1 text-sm/tight font-medium text-grey-700 transition-colors hover:bg-grey-200 data-active:border-grey-700 data-active:bg-grey-700 data-active:text-white data-active:hover:bg-grey-700",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </.dynamic_tag>
    """
  end

  # A label keeps a label's base classes and the shared size (data-size), as before the DSL.
  def button(%{variant: "icon", as: "label"} = assigns) do
    ~H"""
    <label
      data-size={@size}
      class={[
        "fw-button-size inline-flex cursor-pointer items-center justify-center rounded-sm border border-transparent bg-transparent whitespace-nowrap text-grey-700 transition-colors duration-100 ease-out select-none hover:border-grey-700 active:scale-97 active:bg-grey-700 active:text-grey-100 phx-click-loading:cursor-default phx-click-loading:opacity-75",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </label>
    """
  end

  def button(%{variant: "icon"} = assigns) do
    ~H"""
    <.dynamic_tag
      tag_name={@as}
      {tag_type(@as, @type)}
      class={[
        "inline-flex items-center justify-center rounded-sm border border-transparent bg-transparent text-grey-700 transition-colors hover:border-grey-700 active:bg-grey-700 active:text-grey-100",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </.dynamic_tag>
    """
  end

  # The design variants: the root reflects size, variant and accent, which the shared styles key
  # on. A label is never disabled nor submitted.
  def button(%{as: "button"} = assigns) do
    ~H"""
    <button
      type={@type}
      data-size={@size}
      data-variant={@variant}
      data-accent={@accent}
      class={[
        "fw-button fw-button-size fw-button-variant inline-flex cursor-pointer items-center justify-center border whitespace-nowrap transition duration-100 ease-out select-none active:scale-97 disabled:pointer-events-none disabled:cursor-default phx-click-loading:cursor-default phx-click-loading:opacity-75 phx-submit-loading:opacity-75",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  def button(%{as: "label"} = assigns) do
    ~H"""
    <label
      data-size={@size}
      data-variant={@variant}
      data-accent={@accent}
      class={[
        "fw-button fw-button-size fw-button-variant inline-flex cursor-pointer items-center justify-center border whitespace-nowrap transition duration-100 ease-out select-none active:scale-97 phx-click-loading:cursor-default phx-click-loading:opacity-75",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </label>
    """
  end

  # A label has no type.
  defp tag_type("button", type), do: [type: type]
  defp tag_type("label", _type), do: []
end
