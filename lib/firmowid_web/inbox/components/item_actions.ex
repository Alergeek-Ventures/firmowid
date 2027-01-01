defmodule FirmowidWeb.Inbox.Components.ItemActions do
  @moduledoc "What can be done with an item right from the inbox: decide on it or put it aside."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Utilities.ButtonStyles, only: [phone_size_styles: 0]

  import FirmowidWeb.DesignSystem.Components.CoreComponents,
    only: [hide_modal: 2, modal: 1, modal_footer: 1, modal_heading: 1, show_modal: 2]

  alias FirmowidWeb.Inbox.Utilities.Queue
  alias FirmowidWeb.Inbox.Utilities.Queue.Item

  # Below 768px an invisible box 44px high takes the taps of a button that stays 30px.
  @tap_area "max-md:relative max-md:before:absolute max-md:before:inset-x-0 max-md:before:top-1/2 max-md:before:h-11 max-md:before:-translate-y-1/2 max-md:@max-[27.5rem]:before:hidden"

  @doc """
  The size of an inbox button. "Ty" (`:me`) is 48px below 768px. The company inbox is 48px only on
  the stacked phone card (a row up to 27.5rem); a wider row keeps the desktop button.
  """
  @spec size_styles(:company | :me) :: String.t() | [String.t()]
  def size_styles(:me), do: phone_size_styles()

  def size_styles(:company) do
    [
      "max-md:@max-[27.5rem]:h-12 max-md:@max-[27.5rem]:gap-2 max-md:@max-[27.5rem]:p-2.75 max-md:@max-[27.5rem]:text-base/[normal] max-md:@max-[27.5rem]:[&>svg]:size-5",
      @tap_area
    ]
  end

  @doc "The 44px tap area alone, for a button that sizes itself."
  @spec tap_area_styles() :: String.t()
  def tap_area_styles, do: @tap_area

  @doc """
  Hands `event` for the item to the list's `.SmoothHeight` hook (`QueueSection`): the row dissolves
  first, then the hook sends the event and the rows under it glide up once the answer takes it off.
  """
  @spec leave(String.t(), String.t(), map()) :: JS.t()
  def leave(id, event, value \\ %{}) do
    JS.dispatch("inbox:leave",
      to: "#item-#{id}",
      detail: %{event: event, value: Map.put(value, :id, id)}
    )
  end

  @doc "Takes the decision; one that cannot be undone is asked about first (`decision_confirmation/1`)."
  @spec decide(String.t(), Item.decision()) :: JS.t()
  def decide(id, %{confirm: _question}), do: show_modal(JS.push_focus(), confirmation_id(id))
  def decide(id, decision), do: leave(id, "decide_item", %{decision: decision.action})

  @doc """
  Opens the file picker for a better file in place of the one that could not be read; the page sends
  it at once (`better_file_form/1`).
  """
  attr :item, :map, required: true
  attr :variant, :string, required: true
  attr :label, :any, default: nil, doc: "a shorter label than \"Add a better file\", or false"
  attr :layer, :atom, default: :me, values: [:company, :me], doc: "see `size_styles/1`"

  def better_file_button(assigns) do
    ~H"""
    <.button
      id={"item-#{@item.id}-better-file"}
      type="button"
      size="small"
      variant={@variant}
      class={size_styles(@layer)}
      aria-describedby={"item-#{@item.id}-toggle"}
      phx-click={
        JS.push("choose_better_file", value: %{id: @item.id})
        |> JS.dispatch("click", to: "#inbox-better-file-form input[type=file]")
      }
    >
      {@label || gettext("Add a better file")}
    </.button>
    """
  end

  @doc "The one file picker all rows share (`better_file_button/1`)."
  attr :upload, Phoenix.LiveView.UploadConfig, required: true

  def better_file_form(assigns) do
    ~H"""
    <form id="inbox-better-file-form" class="hidden" phx-change="upload" phx-submit="upload">
      <.live_file_input upload={@upload} />
    </form>
    """
  end

  @doc "The question the item's main button asks before its decision, when it has one."
  attr :item, :map, required: true

  def decision_confirmation(assigns) do
    assigns =
      assign(assigns,
        id: confirmation_id(assigns.item.id),
        decision: Queue.primary_decision(assigns.item)
      )

    ~H"""
    <.modal :if={@decision[:confirm]} id={@id} size="large" on_cancel={hide_modal(%JS{}, @id)}>
      <:header>
        <.modal_heading id={@id} title={@decision.confirm}>
          {[@item.person, @item[:amount]] |> Enum.filter(& &1) |> Enum.join(" · ")}
        </.modal_heading>
      </:header>
      <.modal_footer class="mt-0">
        <.button
          type="button"
          variant="outline"
          size="small"
          phx-click={JS.exec("data-cancel", to: "##{@id}")}
        >
          {gettext("Back")}
        </.button>
        <.button
          type="button"
          variant="destructive"
          size="small"
          phx-click={
            @item.id |> leave("decide_item", %{decision: @decision.action}) |> hide_modal(@id)
          }
        >
          {@decision.label}
        </.button>
      </.modal_footer>
    </.modal>
    """
  end

  defp confirmation_id(id), do: "item-#{id}-confirmation"

  @doc """
  Puts the item aside for the whole company (`Firmowid.Core.InboxSnooze`). Each option shows the
  day the item comes back. On phones the button opens a sheet with the same options
  (`snooze_sheet/1`).
  """
  attr :item, :map, required: true
  attr :today, Date, required: true
  attr :phone_class, :any, default: nil, doc: "classes of the button shown on phones"
  attr :layer, :atom, default: :me, values: [:company, :me], doc: "see `size_styles/1`"

  def snooze_menu(assigns) do
    ~H"""
    <.menu
      id={"item-#{@item.id}-snooze"}
      label={gettext("Put aside")}
      placement="bottom-start"
      panel_class="w-70"
      class="max-md:hidden"
      trigger_variant="bare"
      trigger_class="h-7.5! w-auto! border-grey-200! px-1.75 text-sm/none font-medium text-grey-900 hover:bg-grey-200 aria-expanded:bg-grey-200"
    >
      <:trigger>{gettext("Put aside")}</:trigger>
      <p class="px-3 pt-2 pb-1 role-caps" aria-hidden="true">
        {gettext("Put aside until")}
      </p>
      <.menu_item
        :for={{days, label} <- snooze_options()}
        class="justify-between gap-4"
        phx-click={leave(@item.id, "snooze_item", %{days: to_string(days)})}
      >
        <span class="text-black">{label}</span>
        <span class="text-grey-600">{Queue.short_date(Date.add(@today, days), @today)}</span>
      </.menu_item>
      <div :if={removable?(@item)} class="pt-1 pb-0.75" role="separator">
        <div class="h-px bg-grey-200"></div>
      </div>
      <.menu_item
        :if={removable?(@item)}
        tone="danger"
        class="flex-col items-start gap-y-1 py-2"
        phx-click={leave(@item.id, "snooze_item")}
      >
        <span>{gettext("Remove notification")}</span>
        <span class="text-sm role-secondary whitespace-normal">{hide_for_good_note(@item)}</span>
      </.menu_item>
    </.menu>
    <.button
      id={"item-#{@item.id}-snooze-phone"}
      type="button"
      size="small"
      variant="outline"
      phx-click={show_snooze_sheet(@item.id)}
      class={["md:hidden", size_styles(@layer), @phone_class]}
    >
      {gettext("Put aside")}
    </.button>
    """
  end

  @doc """
  On phones, the ways to put an item aside in a sheet from the bottom (Figma
  "Bottom sheet / Odłóż sprawę"), opened from its panel. The same options as the menu
  (`snooze_menu/1`).
  """
  attr :item, :map, required: true
  attr :today, Date, required: true

  def snooze_sheet(assigns) do
    ~H"""
    <div
      id={"item-#{@item.id}-sheet"}
      class="fixed inset-0 z-50 hidden md:hidden"
      phx-window-keydown={hide_snooze_sheet(@item.id)}
      phx-key="escape"
      phx-remove={JS.remove_class("overflow-hidden", to: "body")}
    >
      <div
        id={"item-#{@item.id}-sheet-bg"}
        class="absolute inset-0 bg-black/60"
        phx-click={hide_snooze_sheet(@item.id)}
        aria-hidden="true"
      >
      </div>
      <.focus_wrap
        id={"item-#{@item.id}-sheet-panel"}
        role="dialog"
        aria-modal="true"
        aria-labelledby={"item-#{@item.id}-sheet-title"}
        class="absolute inset-x-0 bottom-0 flex flex-col rounded-t-sm bg-white pt-2 pb-[calc(2rem+env(safe-area-inset-bottom))] after:absolute after:inset-x-0 after:top-full after:h-[50vh] after:bg-white"
      >
        <div class="flex justify-center pb-2" aria-hidden="true">
          <div class="h-1 w-8 rounded-xs bg-grey-300"></div>
        </div>
        <div class="flex flex-col gap-0.5 px-4 pt-2 pb-4">
          <h2 id={"item-#{@item.id}-sheet-title"} class="role-tile-title">
            {gettext("Put the item aside")}
          </h2>
          <p class="truncate text-sm role-secondary">
            {@item.title}<span :if={@item.person}> · {@item.person}</span>
          </p>
        </div>
        <p class="px-4 pb-1 role-caps" aria-hidden="true">
          {gettext("Put aside until")}
        </p>
        <.button
          :for={{days, label} <- snooze_options()}
          type="button"
          variant="unstyled"
          phx-click={
            leave(@item.id, "snooze_item", %{days: to_string(days)}) |> hide_snooze_sheet(@item.id)
          }
          class="flex h-12 cursor-pointer items-center gap-3 border-t border-grey-100 px-4 text-left active:bg-grey-50"
        >
          <span class="min-w-0 flex-1 role-body text-grey-900">{label}</span>
          <span class="shrink-0 text-sm role-secondary whitespace-nowrap">
            {Queue.short_date(Date.add(@today, days), @today)}
          </span>
        </.button>
        <.button
          :if={removable?(@item)}
          type="button"
          variant="unstyled"
          phx-click={leave(@item.id, "snooze_item") |> hide_snooze_sheet(@item.id)}
          class="flex cursor-pointer flex-col items-start gap-0.5 border-t border-grey-100 px-4 py-3 text-left active:bg-grey-50"
        >
          <span class="role-card-title text-brick-700">{gettext("Remove notification")}</span>
          <span class="text-sm role-secondary">{hide_for_good_note(@item)}</span>
        </.button>
      </.focus_wrap>
    </div>
    """
  end

  defp snooze_options, do: [{7, gettext("In a week")}, {30, gettext("In a month")}, {90, gettext("In 3 months")}]

  # Of a payment that does not match, "Not this invoice" says the same.
  defp removable?(item), do: !item[:not_this] and !item[:returns?]

  defp hide_for_good_note(%{id: "expected-invoice-" <> _id}), do: gettext("It will not come back to the inbox.")

  defp hide_for_good_note(%{id: "expected-" <> _id}),
    do: gettext("It will not come back to the inbox, even if the payment still has not arrived.")

  # Once overdue it is a new item (see `Queue`).
  defp hide_for_good_note(%{id: "due-" <> _id}), do: gettext("It will come back only if it is not paid on time.")

  defp hide_for_good_note(%{id: "overdue-" <> _id}),
    do: gettext("It will not come back to the inbox, even if the invoice is still overdue.")

  defp hide_for_good_note(_item), do: gettext("It will not come back to the inbox.")

  defp show_snooze_sheet(id) do
    [to: "#item-#{id}-sheet"]
    |> JS.show()
    |> JS.show(
      to: "#item-#{id}-sheet-bg",
      time: 250,
      transition: {"transition-opacity ease-out duration-250", "opacity-0", "opacity-100"}
    )
    |> JS.show(
      to: "#item-#{id}-sheet-panel",
      time: 300,
      display: "flex",
      transition: {"transition-transform ease-out duration-300", "translate-y-full", "translate-y-0"}
    )
    |> JS.add_class("overflow-hidden", to: "body")
    |> JS.focus_first(to: "#item-#{id}-sheet-panel")
  end

  defp hide_snooze_sheet(js \\ %JS{}, id) do
    js
    |> JS.hide(
      to: "#item-#{id}-sheet-bg",
      time: 200,
      transition: {"transition-opacity ease-out duration-200", "opacity-100", "opacity-0"}
    )
    |> JS.hide(
      to: "#item-#{id}-sheet-panel",
      time: 200,
      transition: {"transition-transform ease-out duration-200", "translate-y-0", "translate-y-full"}
    )
    |> JS.hide(to: "#item-#{id}-sheet", time: 200, transition: {"block", "block", "hidden"})
    |> JS.remove_class("overflow-hidden", to: "body")
    |> JS.focus(to: "#item-#{id}-snooze-phone")
  end
end
