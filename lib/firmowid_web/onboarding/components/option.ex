defmodule FirmowidWeb.Onboarding.Components.Option do
  @moduledoc """
  A choice of the sign-up flow (Figma "Onboarding / Opcja"): an icon, a title and a short
  description in a bordered tile. The large size opens the flow, the small one fills the form
  steps (industry, billing by the hour), where the icon is optional. The selected tile has a
  teal border, and so has the one the pointer or the keyboard is on.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Phoenix.LiveView.Rendered

  @doc "Renders the tile as a link when it has a `navigate`, otherwise as a button."
  @spec option(map()) :: Rendered.t()
  attr :icon, :string, default: nil, doc: "the name of a `figma_icon`"
  attr :title, :string, required: true
  attr :description, :string, required: true

  attr :note, :string,
    default: nil,
    doc: "a short remark under the description, such as the PKD an industry matches"

  attr :selected, :boolean, default: false
  attr :size, :atom, default: :large, values: [:large, :small]
  attr :navigate, :string, default: nil
  attr :patch, :string, default: nil
  attr :rest, :global, include: ~w(phx-click)

  def option(%{navigate: nil, patch: nil} = assigns) do
    ~H"""
    <.button
      variant="unstyled"
      type="button"
      data-roving-item
      class={tile_styles(@size, @selected)}
      {@rest}
    >
      <.tile_content icon={@icon} title={@title} description={@description} note={@note} size={@size} />
    </.button>
    """
  end

  def option(assigns) do
    ~H"""
    <.link
      kind="unstyled"
      navigate={@navigate}
      patch={@patch}
      data-roving-item
      class={tile_styles(@size, @selected)}
      {@rest}
    >
      <.tile_content icon={@icon} title={@title} description={@description} note={@note} size={@size} />
    </.link>
    """
  end

  attr :icon, :string, default: nil
  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :note, :string, default: nil
  attr :size, :atom, required: true

  defp tile_content(assigns) do
    ~H"""
    <span
      :if={@icon}
      class={[
        "flex shrink-0 items-center justify-center rounded-sm bg-grey-100 text-grey-900",
        if(@size == :large, do: "size-11", else: "size-9")
      ]}
    >
      <.figma_icon name={@icon} class="size-5" />
    </span>
    <span class={["flex min-w-0 flex-1 flex-col", @size == :small && "gap-0.5"]}>
      <span class={[
        "text-grey-900",
        if(@size == :large, do: "text-lg/[1.4] font-semibold", else: "text-base/6 font-medium")
      ]}>
        {@title}
      </span>
      <span class={[
        "text-grey-600",
        if(@size == :large, do: "pt-0.5 text-sm/[21px]", else: "text-sm/5")
      ]}>
        {@description}
      </span>
      <span :if={@note} class="text-xs font-medium text-moss-700">{@note}</span>
    </span>
    """
  end

  defp tile_styles(size, selected) do
    [
      "flex w-full cursor-pointer items-center rounded-sm border-2 bg-white text-left transition-colors duration-100 ease-out hover:border-teal-400 focus-visible:border-teal-400",
      if(size == :large, do: "gap-4 px-6 py-8 max-md:px-4", else: "gap-3 p-4"),
      if(selected, do: "border-teal-400", else: "border-grey-200")
    ]
  end

  @doc """
  Groups tiles the way a native radio group behaves: one tab stop, and the arrow keys move
  between the tiles. Tiles with `role="radio"` are also selected as the focus reaches them.
  """
  @spec tile_group(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :label, :string, default: nil, doc: "the accessible name, when no element labels the group"
  attr :labelledby, :string, default: nil
  attr :role, :string, default: "radiogroup", values: ["radiogroup", "group"]
  attr :class, :any, default: nil
  slot :inner_block, required: true

  def tile_group(assigns) do
    ~H"""
    <div
      id={@id}
      role={@role}
      aria-label={@label}
      aria-labelledby={@labelledby}
      phx-hook=".RadioGroup"
      class={@class}
    >
      {render_slot(@inner_block)}
      <script :type={Phoenix.LiveView.ColocatedHook} name=".RadioGroup">
        export default {
          mounted() {
            this.current = null;
            this.el.addEventListener("keydown", (event) => this.onKey(event));
            this.el.addEventListener("focusin", (event) => {
              const item = event.target.closest("[data-roving-item]");
              if (item) { this.current = item; this.sync(); }
            });
            this.sync();
          },
          updated() { this.sync(); },
          items() { return [...this.el.querySelectorAll("[data-roving-item]")]; },
          // One tab stop: the checked tile, else the one last focused, else the first.
          sync() {
            const items = this.items();
            const checked = items.find((item) => item.getAttribute("aria-checked") === "true");
            const current = checked || (items.includes(this.current) ? this.current : items[0]);
            items.forEach((item) => { item.tabIndex = item === current ? 0 : -1; });
          },
          onKey(event) {
            const keys = { ArrowDown: 1, ArrowRight: 1, ArrowUp: -1, ArrowLeft: -1 };
            const items = this.items();
            const index = items.indexOf(event.target.closest("[data-roving-item]"));
            if (index < 0) return;
            let next;
            if (event.key in keys) next = items[(index + keys[event.key] + items.length) % items.length];
            else if (event.key === "Home") next = items[0];
            else if (event.key === "End") next = items[items.length - 1];
            else return;
            event.preventDefault();
            this.current = next;
            next.focus();
            if (next.getAttribute("role") === "radio") next.click();
          },
        };
      </script>
    </div>
    """
  end
end
