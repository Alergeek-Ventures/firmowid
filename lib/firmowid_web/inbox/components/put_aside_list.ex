defmodule FirmowidWeb.Inbox.Components.PutAsideList do
  @moduledoc "The items the company put aside until a day."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Utilities.ButtonStyles, only: [phone_size_styles: 0]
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

  defp phone_action_styles, do: [phone_size_styles(), "max-md:min-w-0 max-md:flex-1"]
end
