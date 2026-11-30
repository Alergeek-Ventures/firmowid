defmodule FirmowidWeb.Inventory.Views.EquipmentList do
  @moduledoc "The company's equipment with who holds each piece, narrowed to the available or the issued."

  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Link
  import FirmowidWeb.Inventory.Components.Equipment

  import FirmowidWeb.Management.Components.ListToolbar,
    only: [expanding_search: 1, scope_switch: 1]

  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Inventory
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
    equipment = Inventory.list_equipment!(%{status: status, search: search}, scope: scope)

    zero_state? =
      equipment == [] and
        ((is_nil(status) and search == "") or Inventory.list_equipment!(%{}, scope: scope) == [])

    {:noreply,
     socket
     |> assign(:status, status)
     |> assign(:sort, sort)
     |> assign(:search, search)
     |> assign(:equipment, sort_equipment(equipment, sort))
     |> assign(:zero_state?, zero_state?)}
  end

  @impl true
  def handle_event("search", %{"szukaj" => search}, socket) do
    %{status: status, sort: sort} = socket.assigns
    {:noreply, push_patch(socket, to: Navigation.list_path(status, sort, String.trim(search)))}
  end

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

  attr :column, :atom, required: true
  attr :sort, :any, required: true
  attr :status, :atom, required: true
  attr :search, :string, required: true
  attr :class, :string, default: nil
  slot :inner_block, required: true

  # The column that sorts the list now toggles its order; another starts from A to Z.
  defp sort_header(assigns) do
    assigns =
      assign(assigns,
        order: if(elem(assigns.sort, 0) == assigns.column, do: elem(assigns.sort, 1)),
        next_order: if(assigns.sort == {assigns.column, :asc}, do: :desc, else: :asc)
      )

    ~H"""
    <.link
      kind="unstyled"
      patch={Navigation.list_path(@status, {@column, @next_order}, @search)}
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

      <%!-- 24px around the toolbar, as between the title, the toolbar and the list. --%>
      <form
        class="sticky top-0 z-10 flex items-center gap-4 bg-grey-100 py-6 max-md:static max-md:z-auto max-md:flex-wrap max-md:gap-3"
        phx-submit="search"
      >
        <.scope_switch label={gettext("Equipment scope")}>
          <:option patch={Navigation.list_path(nil, @sort, @search)} active={is_nil(@status)}>
            {pgettext("equipment filter", "All in stock")}
          </:option>
          <:option
            patch={Navigation.list_path(:available, @sort, @search)}
            active={@status == :available}
          >
            {pgettext("equipment filter", "Available")}
          </:option>
          <:option patch={Navigation.list_path(:issued, @sort, @search)} active={@status == :issued}>
            {pgettext("equipment filter", "Issued")}
          </:option>
          <:option
            patch={Navigation.list_path(:liquidated, @sort, @search)}
            active={@status == :liquidated}
          >
            {pgettext("equipment filter", "Liquidated")}
          </:option>
        </.scope_switch>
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

      <div
        :if={@equipment != []}
        id="equipment-list"
        class="grid grid-cols-[minmax(0,1fr)_7rem_9rem_6rem_minmax(0,12rem)_6rem_min-content] gap-x-6 gap-y-2 max-xl:grid-cols-[minmax(0,1fr)_7rem_6rem_minmax(0,12rem)_6rem_min-content] max-lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)_6rem_min-content] max-md:grid-cols-[minmax(0,1fr)_min-content]"
      >
        <%!-- Sticks below the toolbar like the projects list's heading. --%>
        <div
          id="equipment-list-header"
          class="sticky top-21 z-1 col-span-full grid grid-cols-subgrid bg-grey-100 px-4 py-1 text-sm/[1.35] text-grey-500 transition-all duration-75 max-md:static"
          phx-hook="ScrollStyle"
          data-classes="border-b-4 border-solid border-grey-700/40 pt-3"
          data-scroll-offset="90"
        >
          <.sort_header column={:name} sort={@sort} status={@status} search={@search}>
            {gettext("Name")}
          </.sort_header>
          <.sort_header
            column={:kind}
            sort={@sort}
            status={@status}
            search={@search}
            class="max-lg:hidden"
          >
            {gettext("Category")}
          </.sort_header>
          <.sort_header
            column={:serial_number}
            sort={@sort}
            status={@status}
            search={@search}
            class="max-xl:hidden"
          >
            {gettext("Serial number")}
          </.sort_header>
          <.sort_header
            column={:status}
            sort={@sort}
            status={@status}
            search={@search}
            class="max-lg:hidden"
          >
            {gettext("Status")}
          </.sort_header>
          <%!-- Liquidated equipment is held by nobody, so its date replaces the holder's columns. --%>
          <.sort_header
            :if={@status != :liquidated}
            column={:holder}
            sort={@sort}
            status={@status}
            search={@search}
            class="max-md:hidden"
          >
            {gettext("Held by")}
          </.sort_header>
          <.sort_header
            :if={@status != :liquidated}
            column={:issued_on}
            sort={@sort}
            status={@status}
            search={@search}
            class="max-md:hidden"
          >
            {pgettext("equipment", "Issue date")}
          </.sort_header>
          <p :if={@status == :liquidated} class="max-md:hidden">{gettext("Reason")}</p>
          <.sort_header
            :if={@status == :liquidated}
            column={:liquidated_on}
            sort={@sort}
            status={@status}
            search={@search}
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
