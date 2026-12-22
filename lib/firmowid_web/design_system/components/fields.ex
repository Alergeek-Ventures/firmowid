defmodule FirmowidWeb.DesignSystem.Components.Fields do
  @moduledoc """
  Layout pieces around form controls and read-only values: a labelled row and a search field.
  """

  use FirmowidUI, :html
  use FirmowidUI.Primitive

  alias Phoenix.LiveView.Rendered

  @doc """
  Renders a label with its value or control. `stacked` puts the label above;
  `inline` puts a right-aligned label beside the value (detail and settings panels).
  Pass `for` when the content is a form control so the label targets it.
  """
  @spec field_row(map()) :: Rendered.t()
  attr :label, :string, required: true
  attr :for, :string, default: nil
  variant :layout, ~w(stacked inline), default: "stacked"
  attr :class, :any, default: nil
  slot :inner_block, required: true

  styles :layout,
    stacked: "flex flex-col gap-1",
    inline: "grid grid-cols-2 items-baseline gap-x-5"

  styles :layout, [inline: "text-right"], part: "label"

  def field_row(assigns) do
    ~H"""
    <div data-layout={@layout} class={["fw-field-row", @class]}>
      <label
        :if={@for}
        for={@for}
        class="fw-field-row-label text-sm text-grey-700 in-data-invoice-screen:leading-snug"
      >{@label}</label>
      <span
        :if={!@for}
        class="fw-field-row-label text-sm text-grey-700 in-data-invoice-screen:leading-snug"
      >{@label}</span>
      <div class="min-w-0 text-base text-grey-900 in-data-invoice-screen:leading-snug">
        {render_slot(@inner_block)}
      </div>
    </div>
    """
  end

  @doc """
  Renders a search input with a leading magnifier icon in the small (32px), medium (36px, beside
  big buttons) or big (40px) size.
  The placeholder doubles as the accessible name.
  """
  @spec search_field(map()) :: Rendered.t()
  attr :name, :string, required: true
  attr :value, :string, default: ""
  attr :placeholder, :string, required: true
  variant :size, ~w(small medium big), default: "big"
  attr :class, :any, default: nil
  attr :rest, :global, include: ~w(form autofocus autocomplete maxlength)

  styles :size, [small: "h-8 pr-1 pl-8.5", medium: "h-9 pr-2 pl-9", big: "h-10 pr-2 pl-10"], part: "input"

  # Figma "Search bar": the magnifier sits 6px (8px big) from the edge, 8px before the text.
  styles :size, [small: "left-1.5 size-5", medium: "left-2 size-5", big: "left-2 size-6"], part: "icon"

  def search_field(assigns) do
    ~H"""
    <div data-size={@size} class={["fw-search-field relative", @class]}>
      <.search_icon class="fw-search-field-icon pointer-events-none absolute top-1/2 -translate-y-1/2 text-grey-500 transition-colors" />
      <input
        type="search"
        name={@name}
        value={@value}
        placeholder={@placeholder}
        aria-label={@placeholder}
        class="fw-search-field-input w-full rounded-sm border border-grey-200 bg-grey-100 text-sm text-grey-700 transition-colors placeholder:text-grey-400 hover:placeholder:text-grey-500 focus:border-teal-300 focus:shadow-[inset_0_0_0_1px_var(--color-teal-300)] focus:ring-0 focus:outline-none"
        {@rest}
      />
    </div>
    """
  end

  @doc """
  Renders the magnifier of the Figma "Search bar" and of the search buttons, a smaller lens
  than Lucide's `search`. At 20px its stroke is Figma's 1.67px; a button thickens it to 2px
  with `[stroke-width:2.4]`.
  """
  @spec search_icon(map()) :: Rendered.t()
  attr :class, :any, default: nil
  attr :rest, :global

  def search_icon(assigns) do
    ~H"""
    <svg
      xmlns="http://www.w3.org/2000/svg"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      stroke-width="2"
      stroke-linecap="round"
      stroke-linejoin="round"
      aria-hidden="true"
      class={@class}
      {@rest}
    >
      <circle cx="10" cy="10" r="7" />
      <path d="m21 21-6-6" />
    </svg>
    """
  end
end
