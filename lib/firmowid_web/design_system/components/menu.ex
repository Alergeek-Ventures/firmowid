defmodule FirmowidWeb.DesignSystem.Components.Menu do
  @moduledoc """
  Action menu opened from a trigger (by default a "more" icon button, or a button with
  text and a chevron when `trigger_text` is given), built on the
  design-system popover: it opens 4px under the trigger, traps focus and closes on
  Escape or a click outside.

  Its dropdown variant lists the options of a select field: `dropdown_panel_styles/0`
  for the panel and `dropdown_option/1` for each option.

  The trigger darkens while the nearest `group` around it is hovered, so a list
  row marks itself `group` once to light up its menu.
  """

  use FirmowidUI, :html
  use FirmowidUI.Primitive

  import FirmowidWeb.DesignSystem.Components.CoreComponents, only: [popover: 1, show_popover: 1]
  import FirmowidWeb.DesignSystem.Components.IconButton
  import FirmowidWeb.DesignSystem.Components.Tooltip

  alias FirmowidUI.Components.Button
  alias FirmowidUI.Components.FigmaIcon
  alias Phoenix.LiveView.Rendered

  @doc """
  Renders a menu. Put `menu_item/1` entries in the inner block.
  """
  @spec menu(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :label, :string, required: true, doc: "Accessible name of the trigger and the menu."
  attr :placement, :string, default: "bottom-end"
  attr :class, :any, default: nil

  attr :panel_class, :any,
    default: nil,
    doc: "Extra classes of the menu panel, for example its width."

  attr :trigger_class, :any,
    default: nil,
    doc: "Extra classes of the trigger, for example a larger size for a custom trigger."

  attr :trigger_variant, :string,
    values: ~w(menu bare tertiary),
    default: "menu",
    doc: "`bare` leaves the trigger's colours to `trigger_class`; `tertiary` is the grey button of a toolbar."

  attr :trigger_size, :string,
    values: ~w(small big),
    default: "small",
    doc: "Control size of the trigger: 30px or 36px."

  attr :trigger_text, :string,
    default: nil,
    doc: "Makes the trigger a tertiary button with this text and a chevron, instead of an icon."

  attr :tooltip, :string,
    default: nil,
    doc: "Shown beside the trigger (the light hint, on its left) instead of the native tooltip."

  slot :trigger, doc: "Custom trigger content; defaults to a vertical ellipsis icon."

  slot :trigger_badge,
    doc: "Drawn on the trigger's corner (see `UploadBadge`), which needs the trigger as its sibling."

  slot :inner_block, required: true

  def menu(assigns) do
    ~H"""
    <div class={["inline-flex", @class]}>
      <.tooltip
        :if={@tooltip}
        id={"#{@id}-tooltip"}
        text={@tooltip}
        placement="left"
        variant="hint"
        hide_on_click
      >
        <.menu_trigger
          id={@id}
          label={@label}
          class={@trigger_class}
          variant={@trigger_variant}
          size={@trigger_size}
          trigger={@trigger}
          native_title={false}
        />
      </.tooltip>
      <Button.button
        :if={@trigger_text}
        id={"#{@id}-trigger"}
        type="button"
        variant="tertiary"
        size={@trigger_size}
        class={@trigger_class}
        aria-haspopup="menu"
        aria-expanded="false"
        phx-click={show_popover("#{@id}-menu")}
      >
        {@trigger_text}
        <FigmaIcon.figma_icon name="chevron_down" />
      </Button.button>
      <.menu_trigger
        :if={!@tooltip and !@trigger_text and @trigger_badge == []}
        id={@id}
        label={@label}
        class={@trigger_class}
        variant={@trigger_variant}
        size={@trigger_size}
        trigger={@trigger}
      />
      <span :if={@trigger_badge != []} class="relative flex">
        <.menu_trigger
          id={@id}
          label={@label}
          class={@trigger_class}
          variant={@trigger_variant}
          size={@trigger_size}
          trigger={@trigger}
        />
        {render_slot(@trigger_badge)}
      </span>
      <.popover
        id={"#{@id}-menu"}
        reference_id={"#{@id}-trigger"}
        placement={@placement}
        data-offset="4"
      >
        <%!-- Dropdown entrance (DESIGN.md, Motion): it unfolds from the trigger's corner. --%>
        <div
          role="menu"
          aria-label={@label}
          class={[
            "flex min-w-48 flex-col rounded-sm border border-grey-200 bg-white p-1 shadow-small transition-[opacity,scale] duration-150 ease-out motion-reduce:transition-none starting:scale-95 starting:opacity-0",
            if(String.ends_with?(@placement, "-start"),
              do: "origin-top-left",
              else: "origin-top-right"
            ),
            @panel_class
          ]}
        >
          {render_slot(@inner_block)}
        </div>
      </.popover>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :class, :any, default: nil
  attr :variant, :string, required: true
  attr :size, :string, required: true
  attr :native_title, :boolean, default: true
  attr :trigger, :list, required: true

  defp menu_trigger(assigns) do
    ~H"""
    <.icon_button
      id={"#{@id}-trigger"}
      label={@label}
      variant={@variant}
      size={@size}
      native_title={@native_title}
      class={@class}
      aria-haspopup="menu"
      aria-expanded="false"
      phx-click={show_popover("#{@id}-menu")}
    >
      <%= if @trigger != [] do %>
        {render_slot(@trigger)}
      <% else %>
        <Lucideicons.ellipsis_vertical />
      <% end %>
    </.icon_button>
    """
  end

  @doc """
  Renders a menu entry: a link when `navigate` or `patch` is given, an external link
  opened in a new tab when `href` is (a file to save when `download` is too, in the same
  tab), otherwise a button (pass `phx-click` and friends
  through `rest`). `danger` marks destructive actions. A `description` goes under the
  label in grey (Figma "Menu / Pozycja" with a description).
  """
  @spec menu_item(map()) :: Rendered.t()
  attr :navigate, :string, default: nil
  attr :patch, :string, default: nil
  attr :href, :string, default: nil
  attr :download, :boolean, default: false, doc: "the `href` is a file to save"
  variant :tone, ~w(default danger), default: "default"
  attr :description, :string, default: nil
  attr :class, :any, default: nil
  attr :rest, :global, include: ~w(disabled)
  slot :inner_block, required: true

  styles :tone, default: "text-grey-900", danger: "text-brick-700"

  def menu_item(%{href: href} = assigns) when is_binary(href) do
    ~H"""
    <a
      role="menuitem"
      href={@href}
      download={@download}
      target={!@download && "_blank"}
      rel={!@download && "noopener noreferrer"}
      data-tone={@tone}
      class={[
        "fw-menu-item",
        menu_item_base_styles(),
        menu_item_layout_styles(@description),
        menu_item_hover_styles(),
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
      <span :if={@description} class="text-grey-600">{@description}</span>
    </a>
    """
  end

  def menu_item(%{navigate: nil, patch: nil} = assigns) do
    ~H"""
    <button
      type="button"
      role="menuitem"
      data-tone={@tone}
      class={[
        "fw-menu-item",
        menu_item_base_styles(),
        menu_item_layout_styles(@description),
        menu_item_hover_styles(),
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
      <span :if={@description} class="text-grey-600">{@description}</span>
    </button>
    """
  end

  def menu_item(assigns) do
    ~H"""
    <.link
      role="menuitem"
      navigate={@navigate}
      patch={@patch}
      data-tone={@tone}
      class={[
        "fw-menu-item",
        menu_item_base_styles(),
        menu_item_layout_styles(@description),
        menu_item_hover_styles(),
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
      <span :if={@description} class="text-grey-600">{@description}</span>
    </.link>
    """
  end

  @doc "Renders a line between groups of menu entries (Figma \"Menu / Separator\")."
  @spec menu_separator(map()) :: Rendered.t()
  def menu_separator(assigns) do
    ~H"""
    <div role="separator" class="pt-1 pb-[3px]">
      <div class="h-px bg-grey-200"></div>
    </div>
    """
  end

  @doc """
  Classes of a dropdown panel: field paper (grey-50) with the overlay shadow and the
  dropdown entrance. The caller sets the display (`flex flex-col`, or `hidden` toggled
  to flex), the width (the field's) and the 4px gap under the field. A panel never grows past
  the screen: option text beyond it is cut with an ellipsis.
  """
  @spec dropdown_panel_styles() :: String.t()
  def dropdown_panel_styles do
    "max-w-[calc(100vw-2rem)] rounded-sm border border-grey-200 bg-grey-50 p-1 shadow-small transition-[opacity,scale] duration-150 ease-out motion-reduce:transition-none starting:scale-95 starting:opacity-0"
  end

  @doc """
  Renders an option of a dropdown: a button (pass `phx-click` and friends through
  `rest`) with a check on the right while it is `selected`.
  """
  @spec dropdown_option(map()) :: Rendered.t()
  attr :selected, :boolean, required: true
  attr :class, :any, default: nil
  attr :rest, :global
  slot :inner_block, required: true

  def dropdown_option(assigns) do
    ~H"""
    <button
      type="button"
      role="option"
      aria-selected={to_string(@selected)}
      class={[
        "group/option items-center justify-between gap-3",
        menu_item_base_styles(),
        dropdown_option_tone_styles(),
        @class
      ]}
      {@rest}
    >
      <span class="min-w-0 truncate">{render_slot(@inner_block)}</span>
      <%!-- The check from the design, not Lucide's; shown through aria-selected, which a
      client-side pick may switch without the server. --%>
      <svg
        viewBox="0 0 16 16"
        fill="none"
        stroke="currentColor"
        stroke-width="1.33"
        stroke-linecap="round"
        stroke-linejoin="round"
        aria-hidden="true"
        class="hidden group-aria-selected/option:block"
      >
        <path d="M3 8.5L7 12.5L13 3.5" />
      </svg>
    </button>
    """
  end

  defp menu_item_base_styles,
    do:
      "flex min-h-9 w-full cursor-pointer rounded-sm px-3 text-left text-sm/[1.35] disabled:pointer-events-none disabled:opacity-50 [&>svg]:size-4 [&>svg]:shrink-0"

  defp menu_item_layout_styles(nil), do: "items-center gap-2 whitespace-nowrap"
  defp menu_item_layout_styles(_description), do: "flex-col gap-1 py-2"

  # A neutral badge is as grey as the item's fill, so it goes a step darker while the item is
  # hovered, focused from the keyboard or pressed. The two fills fade in step.
  defp menu_item_hover_styles,
    do:
      "transition-[background-color] duration-100 ease-out [&_.fw-badge[data-tone=neutral]]:transition-[background-color] [&_.fw-badge[data-tone=neutral]]:duration-100 [&_.fw-badge[data-tone=neutral]]:ease-out hover:bg-grey-200 max-md:focus-visible:bg-grey-200 max-md:focus-visible:outline-none hover:[&_.fw-badge[data-tone=neutral]]:bg-grey-300 focus-visible:[&_.fw-badge[data-tone=neutral]]:bg-grey-300 active:[&_.fw-badge[data-tone=neutral]]:bg-grey-300"

  # An option takes the default menu item tone, which menu_item/1 keys on data-tone.
  defp dropdown_option_tone_styles, do: "text-grey-900 " <> menu_item_hover_styles()
end
