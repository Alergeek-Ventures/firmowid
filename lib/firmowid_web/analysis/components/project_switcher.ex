defmodule FirmowidWeb.Analysis.Components.ProjectSwitcher do
  @moduledoc """
  Narrows the analysis to a project, the company's own costs or taxes: a menu of links to the same
  view and period with one filter instead of the current ones, the selected ones checked. A link from a
  transaction can select several, and the button then names the first and counts the rest.
  """
  use FirmowidWeb, :html

  import FirmowidWeb.DesignSystem.Components.FigmaIcon, only: [figma_icon: 1]

  import FirmowidWeb.DesignSystem.Components.Menu,
    only: [dropdown_panel_styles: 0, menu_separator: 1]

  attr :id, :string, required: true

  attr :selected, :list,
    required: true,
    doc: "`%{name, color}` of each selected filter, first the one the button names; none for the whole company"

  attr :options, :list,
    required: true,
    doc:
      "`%{name, color, patch, selected?}` for the whole company (no colour) and each filter, with `:separator` between groups"

  @doc "Renders the filter switcher."
  @spec switcher(map()) :: Phoenix.LiveView.Rendered.t()
  def switcher(assigns) do
    assigns = assign(assigns, :names, Enum.map_join(assigns.selected, ", ", & &1.name))

    ~H"""
    <div class="inline-flex">
      <FirmowidUI.Components.Button.button
        id={"#{@id}-trigger"}
        type="button"
        variant="tertiary"
        size="big"
        aria-haspopup="menu"
        aria-label={
          gettext("Show: %{slice}",
            slice: if(@selected == [], do: gettext("Whole company"), else: @names)
          )
        }
        phx-click={show_popover("#{@id}-menu")}
      >
        <.figma_icon :if={@selected == []} name="projekty" />
        <span
          :if={@selected != []}
          class="size-2.5 shrink-0 rounded-full"
          style={"background-color: #{hd(@selected).color}"}
          aria-hidden="true"
        />
        <span class="max-w-48 truncate">
          {if @selected == [], do: gettext("Whole company"), else: hd(@selected).name}
        </span>
        <span :if={length(@selected) > 1} class="tabular-nums">+{length(@selected) - 1}</span>
        <.figma_icon name="chevron_down" />
      </FirmowidUI.Components.Button.button>
      <.popover id={"#{@id}-menu"} reference_id={"#{@id}-trigger"} placement="bottom-start">
        <div
          role="menu"
          aria-label={gettext("Show")}
          class={[
            "flex max-h-(--popover-available-height) w-60 flex-col overflow-y-auto overscroll-contain",
            dropdown_panel_styles()
          ]}
        >
          <%= for option <- @options do %>
            <.menu_separator :if={option == :separator} />
            <FirmowidUI.Components.Link.link
              :if={option != :separator}
              kind="unstyled"
              role="menuitem"
              patch={option.patch}
              phx-click={hide_popover("#{@id}-menu")}
              aria-current={option.selected? && "true"}
              class="flex min-h-9 w-full cursor-pointer items-center justify-between gap-2 rounded-sm px-3 text-start text-sm/[1.35] text-black hover:bg-grey-200 active:bg-grey-300"
            >
              <span class="flex min-w-0 items-center gap-2">
                <span
                  :if={option.color}
                  class="size-2 shrink-0 rounded-full"
                  style={"background-color: #{option.color}"}
                  aria-hidden="true"
                />
                <span class="truncate">{option.name}</span>
              </span>
              <.figma_icon :if={option.selected?} name="check" class="size-4" />
            </FirmowidUI.Components.Link.link>
          <% end %>
        </div>
      </.popover>
    </div>
    """
  end
end
