defmodule FirmowidWeb.Inventory.Views.EquipmentList do
  @moduledoc "The company's equipment with who holds each piece, narrowed to the available or the issued."

  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Link
  import FirmowidWeb.Inventory.Components.Equipment
  import FirmowidWeb.Management.Components.ListToolbar, only: [scope_switch: 1]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Inventory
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
    equipment = Inventory.list_equipment!(%{status: status}, scope: scope)

    zero_state? =
      equipment == [] and (is_nil(status) or Inventory.list_equipment!(%{}, scope: scope) == [])

    {:noreply,
     socket
     |> assign(:status, status)
     |> assign(:equipment, equipment)
     |> assign(:zero_state?, zero_state?)}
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
      <div class="sticky top-0 z-10 flex bg-grey-100 py-6 max-md:static max-md:z-auto">
        <.scope_switch label={gettext("Equipment scope")}>
          <:option patch={Navigation.list_path()} active={is_nil(@status)}>
            {pgettext("equipment filter", "All")}
          </:option>
          <:option patch={Navigation.list_path(:available)} active={@status == :available}>
            {pgettext("equipment filter", "Available")}
          </:option>
          <:option patch={Navigation.list_path(:issued)} active={@status == :issued}>
            {pgettext("equipment filter", "Issued")}
          </:option>
        </.scope_switch>
      </div>

      <.empty_state
        :if={@equipment == []}
        size="small"
        title={
          if @zero_state?,
            do: gettext("You have no equipment yet"),
            else: gettext("No equipment matches the filter.")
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
        <div class="col-span-full grid grid-cols-subgrid px-4 py-1 text-sm/[1.35] text-grey-500">
          <p>{gettext("Name")}</p>
          <p class="max-lg:hidden">{gettext("Category")}</p>
          <p class="max-xl:hidden">{gettext("Serial number")}</p>
          <p class="max-lg:hidden">{gettext("Status")}</p>
          <p class="max-md:hidden">{gettext("Held by")}</p>
          <p class="max-md:hidden">{pgettext("equipment", "Issue date")}</p>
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
              <.status_badge assignment={equipment.current_assignment} />
              <.holder :if={equipment.current_assignment} assignment={equipment.current_assignment} />
            </div>
          </div>
          <p class="text-sm/[1.35] text-grey-700 max-lg:hidden">{kind_label(equipment.kind)}</p>
          <p class="truncate text-sm/[1.35] text-grey-700 max-xl:hidden">
            {equipment.serial_number || "–"}
          </p>
          <div class="max-lg:hidden"><.status_badge assignment={equipment.current_assignment} /></div>
          <p class="min-w-0 truncate text-sm/[1.35] text-grey-900 max-md:hidden">
            {if equipment.current_assignment,
              do: equipment.current_assignment.member.display_name,
              else: "–"}
          </p>
          <p class="text-sm/[1.35] text-grey-700 tabular-nums max-md:hidden">
            {if equipment.current_assignment,
              do: format_date(equipment.current_assignment.issued_on),
              else: "–"}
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
