defmodule FirmowidWeb.Inventory.Components.Equipment do
  @moduledoc "Presentation of equipment shared by the inventory, the employee profile and the member's settings."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Inventory.Utilities.Navigation
  alias Phoenix.LiveView.Rendered

  @doc "The name of an equipment kind."
  @spec kind_label(atom()) :: String.t()
  def kind_label(:laptop), do: pgettext("equipment kind", "Laptop")
  def kind_label(:phone), do: pgettext("equipment kind", "Phone")
  def kind_label(:monitor), do: pgettext("equipment kind", "Monitor")
  def kind_label(:other), do: pgettext("equipment kind", "Other")

  @doc "Formats a date of the inventory, such as 12.03.2026."
  @spec format_date(Date.t() | nil) :: String.t() | nil
  def format_date(nil), do: nil
  def format_date(date), do: TimeFormatter.format_date(date)

  @doc "Renders whether the equipment is available, issued or liquidated, given it with its open assignment."
  @spec status_badge(map()) :: Rendered.t()
  attr :equipment, :any, required: true, doc: "the equipment with `current_assignment` loaded"

  def status_badge(%{equipment: %{liquidated_on: %Date{}}} = assigns) do
    ~H"""
    <.badge tone="danger">{pgettext("equipment status", "Liquidated")}</.badge>
    """
  end

  def status_badge(%{equipment: %{current_assignment: nil}} = assigns) do
    ~H"""
    <.badge tone="success">{pgettext("equipment status", "Available")}</.badge>
    """
  end

  def status_badge(assigns) do
    ~H"""
    <.badge>{pgettext("equipment status", "Issued")}</.badge>
    """
  end

  @doc "Renders who holds the equipment and since when, or that it is available."
  @spec holder(map()) :: Rendered.t()
  attr :assignment, :any, required: true, doc: "the open assignment with its member, or nil"

  def holder(%{assignment: nil} = assigns) do
    ~H"""
    <.badge tone="success">{pgettext("equipment status", "Available")}</.badge>
    """
  end

  def holder(assigns) do
    ~H"""
    <span class="text-sm/[1.35] text-grey-900">
      {gettext("%{name}, since %{date}",
        name: @assignment.member.display_name,
        date: format_date(@assignment.issued_on)
      )}
    </span>
    """
  end

  @doc """
  Renders the equipment a member holds as white rows on a grey page, like the
  inventory list: its open assignments with the equipment loaded.
  """
  @spec my_equipment(map()) :: Rendered.t()
  attr :assignments, :list, required: true

  def my_equipment(assigns) do
    ~H"""
    <div
      :if={@assignments != []}
      id="my-equipment"
      class="grid grid-cols-[minmax(0,1fr)_7rem_9rem_6rem] gap-x-6 gap-y-2 max-lg:grid-cols-[minmax(0,1fr)_7rem_6rem] max-md:grid-cols-[minmax(0,1fr)_max-content]"
    >
      <div class="col-span-full grid grid-cols-subgrid px-4 py-1 text-sm/[1.35] text-grey-500">
        <p>{gettext("Name")}</p>
        <p class="max-md:hidden">{gettext("Category")}</p>
        <p class="max-lg:hidden">{gettext("Serial number")}</p>
        <p>{pgettext("equipment", "Issue date")}</p>
      </div>

      <div
        :for={assignment <- @assignments}
        class="col-span-full grid grid-cols-subgrid items-center rounded-sm bg-white px-4 py-3 text-grey-900 md:min-h-[57px]"
      >
        <div class="min-w-0">
          <p class="truncate text-base/[1.35]">{assignment.equipment.name}</p>
          <p class="mt-1 text-sm/[1.35] text-grey-500 md:hidden">
            {kind_label(assignment.equipment.kind)}
            <span :if={assignment.equipment.serial_number}>
              · {gettext("S/N %{serial_number}", serial_number: assignment.equipment.serial_number)}
            </span>
          </p>
          <p :if={assignment.issue_note} class="mt-1 text-sm/[1.35] text-grey-700">
            {assignment.issue_note}
          </p>
        </div>
        <p class="text-sm/[1.35] text-grey-700 max-md:hidden">
          {kind_label(assignment.equipment.kind)}
        </p>
        <p class="truncate text-sm/[1.35] text-grey-700 max-lg:hidden">
          {assignment.equipment.serial_number || "–"}
        </p>
        <p class="text-sm/[1.35] text-grey-700 tabular-nums">{format_date(assignment.issued_on)}</p>
      </div>
    </div>
    <p :if={@assignments == []} class="text-sm text-grey-500">
      {gettext("You have no company equipment.")}
    </p>
    """
  end

  @doc """
  Renders the equipment an employee holds, each opening its page in the
  inventory: its open assignments with the equipment loaded.
  """
  @spec held_equipment(map()) :: Rendered.t()
  attr :assignments, :list, required: true
  attr :empty_text, :string, required: true

  def held_equipment(assigns) do
    ~H"""
    <ul :if={@assignments != []} class="divide-y divide-grey-100">
      <li :for={assignment <- @assignments} class="flex items-start gap-4 py-3 first:pt-0 last:pb-0">
        <div class="min-w-0 flex-1">
          <.link
            kind="unstyled"
            navigate={Navigation.equipment_path(assignment.equipment.id)}
            class="block truncate text-base hover:underline"
          >
            {assignment.equipment.name}
          </.link>
          <p class="text-sm/[1.35] text-grey-500">
            {kind_label(assignment.equipment.kind)}
            <span :if={assignment.equipment.serial_number}>
              · {gettext("S/N %{serial_number}", serial_number: assignment.equipment.serial_number)}
            </span>
          </p>
          <p :if={assignment.issue_note} class="mt-1 text-sm/[1.35] text-grey-700">
            {assignment.issue_note}
          </p>
        </div>
        <p class="shrink-0 text-sm/[1.35] text-grey-700 tabular-nums">
          {gettext("since %{date}", date: format_date(assignment.issued_on))}
        </p>
      </li>
    </ul>
    <p :if={@assignments == []} class="text-sm text-grey-500">{@empty_text}</p>
    """
  end
end
