defmodule FirmowidWeb.Inventory.Views.EquipmentList do
  @moduledoc "The company's equipment with who holds each piece, narrowed to the available or the issued."

  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Link
  import FirmowidWeb.Inventory.Components.Equipment

  import FirmowidWeb.Management.Components.ListToolbar,
    only: [expanding_search: 1, scope_switch: 1]

  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Inventory
  alias Firmowid.Inventory.Equipment
  alias Firmowid.PolishSort
  alias FirmowidWeb.Inventory.Utilities.Navigation

  on_mount {FirmowidWeb.Infrastructure.Hooks.RequireAdmin, :default}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: pgettext("sidebar", "Equipment"), no_padding: true)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    scope = socket.assigns.ash_scope
    status = Navigation.parse_status(params)
    sort = Navigation.parse_sort(params)
    search = Navigation.parse_search(params)
    kinds = Navigation.parse_kinds(params)

    # No kind chosen lists all of them; the action would read an empty list as none.
    equipment =
      Inventory.list_equipment!(
        %{status: status, kinds: if(kinds != [], do: kinds), search: search},
        scope: scope
      )

    zero_state? =
      equipment == [] and
        ((is_nil(status) and kinds == [] and search == "") or
           Inventory.list_equipment!(%{}, scope: scope) == [])

    {:noreply,
     socket
     |> assign(:status, status)
     |> assign(:kinds, kinds)
     |> assign(:search, search)
     |> assign(:list_query, status: status, kinds: kinds, search: search, sort: sort)
     |> assign(:equipment, sort_equipment(equipment, sort))
     |> assign(:zero_state?, zero_state?)}
  end

  @impl true
  def handle_event("search", %{"szukaj" => search}, socket) do
    {:noreply, push_patch(socket, to: list_path(socket.assigns.list_query, search: String.trim(search)))}
  end

  # A pill adds its kind to the chosen ones, or takes it away when chosen.
  defp toggle(kinds, kind), do: if(kind in kinds, do: List.delete(kinds, kind), else: [kind | kinds])

  # The list address with the current filters, search and sort, changed by `changes`.
  defp list_path(list_query, changes), do: list_query |> Keyword.merge(changes) |> Navigation.list_path()

  # Sorted here rather than in the query: the list is not paginated, and the
  # category is ordered by its translated name and the holder by a calculation.
  # Empty values stay last in both orders; ties keep the order by name.
  defp sort_equipment(equipment, {column, order}) do
    {filled, empty} =
      equipment
      |> Enum.sort_by(&PolishSort.key(&1.name))
      |> Enum.split_with(&(sort_value(&1, column) != nil))

    Enum.sort_by(filled, &sort_value(&1, column), sorter(column, order)) ++ empty
  end

  defp sort_value(equipment, :name), do: PolishSort.key(equipment.name)
  defp sort_value(equipment, :kind), do: PolishSort.key(kind_label(equipment.kind))
  defp sort_value(equipment, :liquidated_on), do: equipment.liquidated_on
  defp sort_value(%{serial_number: nil}, :serial_number), do: nil
  defp sort_value(equipment, :serial_number), do: PolishSort.key(equipment.serial_number)
  defp sort_value(%{current_assignment: nil}, :status), do: 0
  defp sort_value(_equipment, :status), do: 1
  defp sort_value(%{current_assignment: nil}, _column), do: nil

  defp sort_value(%{current_assignment: assignment}, :holder), do: PolishSort.key(assignment.member.display_name)

  defp sort_value(%{current_assignment: assignment}, :issued_on), do: assignment.issued_on

  defp sorter(column, order) when column in [:issued_on, :liquidated_on], do: {order, Date}
  defp sorter(_column, order), do: order

  attr :kind, :atom, required: true

  # Hidden on phones, where the four pills fit in one row only without them.
  defp kind_icon(assigns) do
    ~H"""
    <Lucideicons.laptop :if={@kind == :laptop} class="max-md:hidden" />
    <Lucideicons.smartphone :if={@kind == :phone} class="max-md:hidden" />
    <Lucideicons.monitor :if={@kind == :monitor} class="max-md:hidden" />
    <Lucideicons.package :if={@kind == :other} class="max-md:hidden" />
    """
  end

  attr :column, :atom, required: true
  attr :list_query, :list, required: true, doc: "the current filters, search and sort"
  attr :class, :string, default: nil
  slot :inner_block, required: true

  # The column that sorts the list now toggles its order; another starts from A to Z.
  defp sort_header(assigns) do
    {column, order} = assigns.list_query[:sort]

    assigns =
      assign(assigns,
        order: if(column == assigns.column, do: order),
        next_order: if({column, order} == {assigns.column, :asc}, do: :desc, else: :asc)
      )

    ~H"""
    <.link
      kind="unstyled"
      patch={list_path(@list_query, sort: {@column, @next_order})}
      class={["inline-flex items-center gap-1 justify-self-start hover:text-grey-900", @class]}
    >
      {render_slot(@inner_block)}
      <Lucideicons.arrow_up :if={@order == :asc} class="size-3.5" aria-hidden="true" />
      <Lucideicons.arrow_down :if={@order == :desc} class="size-3.5" aria-hidden="true" />
    </.link>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex w-full flex-col px-4 py-6 md:px-10 md:pt-8 md:pb-12">
      <header class="flex items-end justify-between gap-4">
        <h1 class="text-3xl/[1.3] font-bold text-grey-900">{pgettext("sidebar", "Equipment")}</h1>
        <.page_actions>
          <:action>
            <.link navigate={Navigation.new_path()} kind="button" variant="special" data-fab>
              <.icon name="hero-plus-mini" class="size-6" />
              <span class="max-md:sr-only">{gettext("Add equipment")}</span>
            </.link>
          </:action>
        </.page_actions>
      </header>

      <%!-- 24px around the toolbar, as between the title, the toolbar and the list. As in the
           counterparties' toolbar, the category pills follow the scopes and wrap with the search
           to the next row when they do not fit. --%>
      <form
        class="sticky top-0 z-10 flex flex-wrap items-center gap-4 bg-grey-100 py-6 max-md:static max-md:z-auto max-md:gap-3"
        phx-submit="search"
      >
        <.scope_switch label={gettext("Equipment scope")}>
          <:option patch={list_path(@list_query, status: nil)} active={is_nil(@status)}>
            {pgettext("equipment filter", "All in stock")}
          </:option>
          <:option
            patch={list_path(@list_query, status: :available)}
            active={@status == :available}
          >
            {pgettext("equipment filter", "Available")}
          </:option>
          <:option patch={list_path(@list_query, status: :issued)} active={@status == :issued}>
            {pgettext("equipment filter", "Issued")}
          </:option>
          <:option
            patch={list_path(@list_query, status: :liquidated)}
            active={@status == :liquidated}
          >
            {pgettext("equipment filter", "Liquidated")}
          </:option>
        </.scope_switch>
        <.filter_pills label={nil} class="w-auto shrink-0">
          <:pill
            :for={kind <- Equipment.kinds()}
            patch={list_path(@list_query, kinds: toggle(@kinds, kind))}
            active={kind in @kinds}
          >
            <.kind_icon kind={kind} /> {kind_label(kind)}
          </:pill>
        </.filter_pills>
        <.expanding_search search={@search} search_label={gettext("Search equipment")} />
      </form>

      <.empty_state
        :if={@equipment == []}
        size="small"
        title={
          cond do
            @search != "" -> gettext("We could not find the equipment you are looking for.")
            @zero_state? -> gettext("You have no equipment yet")
            true -> gettext("No equipment matches the filter.")
          end
        }
        class="py-16!"
      >
        <:icon><Lucideicons.laptop class="text-grey-400" /></:icon>
        <p :if={@zero_state?} class="text-sm/[1.35] text-grey-600">
          {gettext("Add laptops, phones and other equipment to know who holds them and since when.")}
        </p>
      </.empty_state>

      <%!-- The category, status and dates take their content's width, the serial number and the
           holder or the reason up to a limit, and the name the rest, but at least 12rem. --%>
      <div
        :if={@equipment != []}
        id="equipment-list"
        class="grid grid-cols-[minmax(12rem,1fr)_max-content_fit-content(14rem)_max-content_fit-content(32rem)_max-content_min-content] gap-x-6 gap-y-2 max-xl:grid-cols-[minmax(12rem,1fr)_max-content_max-content_fit-content(32rem)_max-content_min-content] max-lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)_max-content_min-content] max-md:grid-cols-[minmax(0,1fr)_min-content]"
      >
        <%!-- Sticks below the toolbar's two rows (136px), or its one row (84px) from where the
             closed search fits beside the pills, like the counterparties list's heading. --%>
        <div
          id="equipment-list-header"
          class="sticky top-34 z-1 col-span-full grid grid-cols-subgrid bg-grey-100 px-4 py-1 text-sm/[1.35] text-grey-500 transition-all duration-75 max-md:static xl:top-21"
          phx-hook="ScrollStyle"
          data-classes="border-b-4 border-solid border-grey-700/40 pt-3"
          data-scroll-offset="90"
        >
          <.sort_header column={:name} list_query={@list_query}>
            {gettext("Name")}
          </.sort_header>
          <.sort_header
            column={:kind}
            list_query={@list_query}
            class="max-lg:hidden"
          >
            {gettext("Category")}
          </.sort_header>
          <.sort_header
            column={:serial_number}
            list_query={@list_query}
            class="max-xl:hidden"
          >
            {gettext("Serial number")}
          </.sort_header>
          <.sort_header
            column={:status}
            list_query={@list_query}
            class="max-lg:hidden"
          >
            {gettext("Status")}
          </.sort_header>
          <%!-- Liquidated equipment is held by nobody, so its date replaces the holder's columns. --%>
          <.sort_header
            :if={@status != :liquidated}
            column={:holder}
            list_query={@list_query}
            class="max-md:hidden"
          >
            {gettext("Held by")}
          </.sort_header>
          <.sort_header
            :if={@status != :liquidated}
            column={:issued_on}
            list_query={@list_query}
            class="max-md:hidden"
          >
            {pgettext("equipment", "Issue date")}
          </.sort_header>
          <p :if={@status == :liquidated} class="max-md:hidden">{gettext("Reason")}</p>
          <.sort_header
            :if={@status == :liquidated}
            column={:liquidated_on}
            list_query={@list_query}
            class="max-md:hidden"
          >
            {gettext("Liquidation date")}
          </.sort_header>
          <span />
        </div>

        <div
          :for={equipment <- @equipment}
          :key={equipment.id}
          class="col-span-full grid grid-cols-subgrid items-center rounded-sm bg-white px-4 text-grey-900 max-md:py-3 md:h-[57px]"
        >
          <div class="min-w-0">
            <.link
              kind="unstyled"
              navigate={Navigation.equipment_path(equipment.id)}
              class="block truncate text-base/[1.35] hover:underline"
              title={equipment.name}
            >
              {equipment.name}
            </.link>
            <div class="mt-1 flex flex-wrap items-center gap-2 md:hidden">
              <.status_badge equipment={equipment} />
              <.holder :if={equipment.current_assignment} assignment={equipment.current_assignment} />
              <span :if={equipment.liquidated_on} class="text-sm/[1.35] text-grey-900">
                {gettext("on %{date}", date: format_date(equipment.liquidated_on))}
              </span>
              <span
                :if={equipment.liquidation_note}
                class="min-w-0 basis-full truncate text-sm/[1.35] text-grey-700"
              >
                {equipment.liquidation_note}
              </span>
            </div>
          </div>
          <p class="text-sm/[1.35] text-grey-700 max-lg:hidden">{kind_label(equipment.kind)}</p>
          <p class="truncate text-sm/[1.35] text-grey-700 max-xl:hidden">
            {equipment.serial_number || "–"}
          </p>
          <div class="max-lg:hidden"><.status_badge equipment={equipment} /></div>
          <p
            :if={@status != :liquidated}
            class="min-w-0 truncate text-sm/[1.35] text-grey-900 max-md:hidden"
          >
            {if equipment.current_assignment,
              do: equipment.current_assignment.member.display_name,
              else: "–"}
          </p>
          <p
            :if={@status != :liquidated}
            class="text-sm/[1.35] text-grey-700 tabular-nums max-md:hidden"
          >
            {if equipment.current_assignment,
              do: format_date(equipment.current_assignment.issued_on),
              else: "–"}
          </p>
          <p
            :if={@status == :liquidated}
            class="min-w-0 truncate text-sm/[1.35] text-grey-700 max-md:hidden"
            title={equipment.liquidation_note}
          >
            {equipment.liquidation_note || "–"}
          </p>
          <p
            :if={@status == :liquidated}
            class="text-sm/[1.35] text-grey-700 tabular-nums max-md:hidden"
          >
            {format_date(equipment.liquidated_on)}
          </p>
          <.link
            kind="unstyled"
            navigate={Navigation.equipment_path(equipment.id)}
            class="flex items-center"
            aria-label={gettext("Open equipment %{name}", name: equipment.name)}
          >
            <Lucideicons.chevron_right class="size-4 shrink-0 text-black" />
          </.link>
        </div>
      </div>
    </div>
    """
  end
end
