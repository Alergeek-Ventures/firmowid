defmodule FirmowidWeb.Inbox.Components.PutAsideList do
  @moduledoc "The items the company put aside until a day."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Utilities.ButtonStyles, only: [phone_size_styles: 0]
  import FirmowidWeb.Inbox.Components.ItemActions, only: [size_styles: 1, tap_area_styles: 0]
  import FirmowidWeb.Inbox.Components.ItemRow, only: [icon_styles: 1]

  alias FirmowidWeb.Inbox.Utilities.Queue

  @doc """
  Items the company put aside until a day, in place of the queue: each says
  when it comes back and can be brought back right away or removed for good.
  """
  attr :entries, :list,
    required: true,
    doc: "`{item, snooze}` pairs from `Queue.split_put_aside/2` that come back on their own"

  attr :today, Date, required: true
  attr :timezone, :string, required: true
  attr :class, :any, default: nil

  attr :layer, :atom,
    default: :me,
    values: [:company, :me],
    doc: "the inbox's layer: the company's list is laid out as its queue"

  def put_aside_list(%{layer: :company} = assigns) do
    ~H"""
    <section id="inbox-put-aside" class={["flex flex-col gap-2", @class]}>
      <div class="flex h-5 items-center gap-3">
        <h2 class="flex shrink-0 items-center gap-2 text-sm font-medium text-grey-900">
          {pgettext("inbox section", "Put aside")}
          <span class="font-normal text-grey-600 tabular-nums">{length(@entries)}</span>
        </h2>
        <p class="truncate text-sm role-secondary max-md:hidden">
          {gettext("They will come back to the inbox on their own, on the chosen day.")}
        </p>
      </div>
      <ul class="flex flex-col gap-2">
        <.company_entry
          :for={{item, snooze} <- @entries}
          item={item}
          today={@today}
          back_on={
            gettext("comes back %{date}",
              date:
                snooze.until
                |> DateTime.shift_zone!(@timezone)
                |> DateTime.to_date()
                |> Queue.short_date(@today)
            )
          }
        />
      </ul>
    </section>
    """
  end

  def put_aside_list(assigns) do
    ~H"""
    <section id="inbox-put-aside" class={["flex flex-col gap-3", @class]}>
      <div class="flex items-baseline gap-2">
        <h2 class="role-caps">
          {pgettext("inbox section", "Put aside")}
        </h2>
        <span class="flex h-4.5 min-w-4.5 shrink-0 items-center justify-center rounded-full bg-grey-200 px-1.5 text-caps-sm font-semibold text-grey-700 tabular-nums">
          {length(@entries)}
        </span>
        <p class="truncate text-sm role-secondary max-md:hidden">
          {gettext("They will come back to the inbox on their own, on the chosen day.")}
        </p>
      </div>
      <%!-- On phones edge to edge, as the queue's lists. --%>
      <ul class="overflow-hidden rounded-sm bg-white max-md:-mx-4 max-md:rounded-none max-md:border-y max-md:border-grey-200">
        <li
          :for={{item, snooze} <- @entries}
          id={"put-aside-#{item.id}"}
          class="flex items-center gap-4 border-b border-grey-100 px-5 py-4 last:border-b-0 max-md:flex-wrap max-md:items-start max-md:gap-3 max-md:px-4 max-md:py-3"
        >
          <span class={[
            "flex h-5 w-7.5 shrink-0 items-center justify-center rounded-xs max-md:mt-0.5",
            icon_styles(item)
          ]}>
            <Lucideicons.render! name={item.icon} class="size-3.5" aria-hidden="true" />
          </span>
          <div class="flex min-w-0 flex-1 flex-col gap-1 max-md:basis-[calc(100%-2.625rem)] max-md:gap-0.5">
            <p class="truncate role-card-title max-md:whitespace-normal">
              {item.title}{if item[:date_range], do: " " <> item.date_range}
            </p>
            <p class="truncate text-sm role-secondary max-md:whitespace-normal">
              {[item.person, item[:amount] || (is_nil(item.person) && item.context)]
              |> Enum.filter(& &1)
              |> Enum.join(" · ")}
            </p>
          </div>
          <p class="shrink-0 text-sm role-secondary whitespace-nowrap max-md:-mt-2.5 max-md:basis-full max-md:pl-10.5">
            {gettext("comes back %{date}",
              date:
                snooze.until
                |> DateTime.shift_zone!(@timezone)
                |> DateTime.to_date()
                |> Queue.short_date(@today)
            )}
          </p>
          <div class="flex shrink-0 items-center gap-2 max-md:w-full max-md:pl-10.5">
            <.icon_button
              id={"put-aside-#{item.id}-remove"}
              label={gettext("Remove notification")}
              variant="destructive"
              class={["w-8 max-md:w-12", phone_size_styles()]}
              phx-click="remove_item"
              phx-value-id={item.id}
            >
              <Lucideicons.trash_2 aria-hidden="true" />
            </.icon_button>
            <.button
              id={"put-aside-#{item.id}-restore"}
              type="button"
              size="small"
              variant="tertiary"
              class={phone_action_styles()}
              phx-click="restore_item"
              phx-value-id={item.id}
            >
              {gettext("Bring back")}
            </.button>
          </div>
        </li>
      </ul>
    </section>
    """
  end

  attr :item, :map, required: true
  attr :today, Date, required: true
  attr :back_on, :string, required: true

  # A row of the queue (`ItemRow`), with the day it comes back in the deadline's place. Narrow,
  # that day and the amount go under the title; on phones the trash sits by the title's first
  # line and "Bring back" takes the card's width.
  defp company_entry(assigns) do
    assigns =
      assign(assigns,
        amount:
          assigns.item[:amount] &&
            if(assigns.item[:income?], do: "+", else: "") <> assigns.item.amount,
        full_text:
          [
            [assigns.item.title, assigns.item[:date_range]]
            |> Enum.filter(& &1)
            |> Enum.join(" "),
            assigns.item[:person] || assigns.item[:context]
          ]
          |> Enum.filter(& &1)
          |> Enum.join(" · ")
      )

    ~H"""
    <li id={"put-aside-#{@item.id}"} class="@container rounded-sm bg-white">
      <div class="grid min-h-11 grid-cols-[1.875rem_minmax(0,1fr)_max-content_var(--inbox-amount-lane,5.5rem)_max-content] items-center gap-x-3 px-4 @max-[40rem]:grid-cols-[1.875rem_minmax(0,1fr)_max-content] @max-[27.5rem]:grid-cols-[1.875rem_minmax(0,1fr)_1.25rem] @max-[27.5rem]:gap-y-3 @max-[27.5rem]:py-4">
        <span
          class={[
            "flex h-5 w-7.5 items-center justify-center rounded-xs @max-[27.5rem]:self-start",
            icon_styles(@item)
          ]}
          aria-hidden="true"
        >
          <Lucideicons.render! name={@item.icon} class="size-3.5" />
        </span>
        <%!-- A row here does not open, so a cut title or name is read in the tooltip. --%>
        <div
          id={"put-aside-#{@item.id}-text"}
          class="flex min-w-0 items-baseline gap-3 text-sm @max-[40rem]:flex-col @max-[40rem]:items-stretch @max-[40rem]:gap-0 @max-[40rem]:py-2 @max-[27.5rem]:py-0"
          phx-hook="TippyWhenTruncated"
          data-tippy-content={@full_text}
          data-tippy-placement="top-start"
          data-tippy-delay="[300, 0]"
          data-tippy-truncate-selector="[data-cut]"
          data-tippy-focus-within="li"
        >
          <p
            data-cut
            class="min-w-0 truncate font-medium wrap-anywhere text-grey-900 @max-[40rem]:whitespace-normal"
          >
            {@item.title}{if @item[:date_range], do: " " <> @item.date_range}
          </p>
          <p data-cut class="min-w-14 flex-1 truncate role-secondary @max-[40rem]:hidden">
            {@item.person || @item.context}
          </p>
          <p class="hidden truncate role-secondary @max-[40rem]:block @max-[27.5rem]:whitespace-normal">
            {[@item.person, @amount || (is_nil(@item.person) && @item.context)]
            |> Enum.filter(& &1)
            |> Enum.join(" · ")}
          </p>
          <p class="hidden role-secondary @max-[40rem]:block">{@back_on}</p>
        </div>
        <p class="text-right text-sm role-secondary whitespace-nowrap @max-[40rem]:hidden">
          {@back_on}
        </p>
        <p class={[
          "text-right text-sm font-medium whitespace-nowrap tabular-nums @max-[40rem]:hidden",
          if(@item[:income?], do: "text-teal-700", else: "text-grey-900")
        ]}>
          {@amount}
        </p>
        <div class="flex items-center gap-2 @max-[27.5rem]:contents">
          <.button
            id={"put-aside-#{@item.id}-restore"}
            type="button"
            size="small"
            variant="outline"
            class={[
              "w-24 @max-[27.5rem]:order-last @max-[27.5rem]:col-span-full @max-[27.5rem]:w-full",
              size_styles(:company)
            ]}
            phx-click="restore_item"
            phx-value-id={@item.id}
          >
            {gettext("Bring back")}
          </.button>
          <div class="flex @max-[27.5rem]:col-start-3 @max-[27.5rem]:row-start-1 @max-[27.5rem]:size-5 @max-[27.5rem]:items-center @max-[27.5rem]:justify-center @max-[27.5rem]:self-start">
            <.icon_button
              :if={!@item[:returns?]}
              id={"put-aside-#{@item.id}-remove"}
              label={gettext("Remove notification")}
              variant="destructive"
              size="small"
              class={[
                "@max-[27.5rem]:size-12 @max-[27.5rem]:border-transparent @max-[27.5rem]:bg-transparent @max-[27.5rem]:text-brick-700 @max-[27.5rem]:[&>svg]:size-5",
                tap_area_styles()
              ]}
              phx-click="remove_item"
              phx-value-id={@item.id}
            >
              <Lucideicons.trash_2 aria-hidden="true" />
            </.icon_button>
          </div>
        </div>
      </div>
    </li>
    """
  end

  defp phone_action_styles, do: [phone_size_styles(), "max-md:min-w-0 max-md:flex-1"]
end
