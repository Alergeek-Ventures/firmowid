defmodule FirmowidWeb.Inbox.Components.CompanyCalendar do
  @moduledoc "The company's dates as weeks of a calendar, in place of the queue."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Tooltip
  import FirmowidWeb.Inbox.Components.CalendarMonthNavigation
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Timetracker.Utilities.LeavePresentation

  @doc """
  The weeks ahead or those of one month, under the dates or the month shown and the arrows to
  other months. An absence is a bar across its days, solid once accepted and dashed while it waits
  for a decision; a birthday is a grey one with a cake and a tax or ZUS payment a rust one, with a
  check once paid. Those that share days lie one under another, and a day that takes two or more
  people away says how many.
  """
  attr :calendar, :map, required: true, doc: "from `CompanyCalendar.build/3`"
  attr :today, Date, required: true

  attr :legend_above?, :boolean,
    required: true,
    doc: "false when the legend goes below the calendar"

  def company_calendar(assigns) do
    ~H"""
    <%!-- `data-period` puts the months and the weeks ahead in order of time, which gives the motion
         its direction. --%>
    <section
      id="inbox-calendar"
      class="@container relative flex flex-col gap-2"
      phx-hook="CompanyCalendar"
      data-period={period(@calendar)}
    >
      <%!-- The arrows' steps go out from here: LiveView drops a second click on a button that still
           waits for its answer, and holds back patches to the element an event is pushed from. --%>
      <span id="calendar-step" hidden></span>
      <%!-- The legend and the month's row share one line where 960px hold the whole legend (655px in
           Polish) and the longest range with its arrows (282px). --%>
      <div class={[
        "flex flex-col gap-6",
        @legend_above? &&
          "@min-[60rem]:mb-4 @min-[60rem]:flex-row @min-[60rem]:items-center @min-[60rem]:justify-between @min-[60rem]:gap-2"
      ]}>
        <.calendar_legend :if={@legend_above?} calendar={@calendar} />
        <.month_row calendar={@calendar} today={@today} shareable?={@legend_above?} />
      </div>
      <%!-- On phones edge to edge, as the queue's lists. --%>
      <div
        data-calendar-frame
        class="relative touch-pan-y touch-pinch-zoom overflow-clip rounded-sm bg-white max-md:-mx-4 max-md:rounded-none max-md:border-y max-md:border-grey-200"
      >
        <div class={["grid border-b border-grey-200", columns_styles()]} aria-hidden="true">
          <span
            :for={day <- hd(@calendar.weeks).days}
            class="px-2 py-1 text-sm role-secondary max-md:px-1"
          >
            {weekday(day.date)}
          </span>
        </div>
        <ol data-calendar-weeks>
          <li
            :for={{week, week_index} <- Enum.with_index(@calendar.weeks)}
            class="relative border-b border-grey-200 last:border-b-0"
          >
            <div class={["absolute inset-0 grid", columns_styles()]} aria-hidden="true">
              <span
                :for={day <- week.days}
                class={["border-r border-grey-200 last:border-r-0", day.off? && "bg-grey-50"]}
              />
            </div>
            <div class={[
              "relative grid min-h-24 auto-rows-min content-start gap-y-1 pb-2.5 max-md:min-h-20",
              columns_styles()
            ]}>
              <.day_header
                :for={{day, column} <- Enum.with_index(week.days, 1)}
                day={day}
                column={column}
                month?={day.date.day == 1 or (week_index == 0 and column == 1)}
                grey?={grey?(day.date, @calendar.month, @today)}
                today={@today}
              />
              <.bar :for={bar <- week.bars} :key={bar.entry.id} bar={bar} week={week_index} />
            </div>
          </li>
        </ol>
      </div>
      <p :if={@calendar.unshared_birthdays?} class="mt-1 text-sm role-secondary">
        {gettext("Birthdays show here for the people who share theirs in their settings.")}
      </p>
    </section>
    """
  end

  @doc """
  What the bars of the calendar mean, all kinds whatever is shown. It takes the place of the queue's
  filter and is as tall; without a filter it goes below the calendar.
  """
  attr :calendar, :map, required: true, doc: "from `CompanyCalendar.build/3`"
  attr :below?, :boolean, default: false, doc: "whether it goes below the calendar, 16px under it"

  def calendar_legend(assigns) do
    ~H"""
    <div class={[
      "flex items-center text-sm role-secondary max-md:text-xs",
      if(@below?, do: "mt-4", else: "min-h-9 max-md:h-12")
    ]}>
      <ul class="flex flex-wrap items-center gap-x-4 gap-y-1 max-md:grid max-md:grid-flow-col max-md:grid-rows-2">
        <li
          :for={{kinds, label} <- legend()}
          data-legend={hd(kinds)}
          class="flex items-center gap-1.5 whitespace-nowrap"
        >
          <span class={[
            "flex h-5 w-6 shrink-0 items-center justify-center rounded-xs",
            bar_styles(hd(kinds))
          ]}>
            <.kind_icon kind={hd(kinds)} />
          </span>
          {label}
        </li>
      </ul>
    </div>
    """
  end

  attr :day, :map, required: true
  attr :column, :integer, required: true
  attr :month?, :boolean, required: true, doc: "whether the day names its month too"
  attr :grey?, :boolean, required: true, doc: "see `grey?/3`"
  attr :today, Date, required: true

  defp day_header(assigns) do
    ~H"""
    <div
      class="@container row-start-1 flex h-8 items-center justify-between gap-1 px-2 text-xs max-md:px-1"
      style={"grid-column: #{@column}"}
    >
      <time
        datetime={Date.to_iso8601(@day.date)}
        aria-current={@day.date == @today && "date"}
        class={[
          "whitespace-nowrap tabular-nums",
          cond do
            @day.date == @today ->
              "-ml-1 flex size-6 items-center justify-center rounded-full bg-black text-white max-md:ml-0"

            @grey? ->
              "text-grey-500"

            @month? ->
              "font-semibold text-grey-900"

            true ->
              "text-grey-700"
          end
        ]}
      >
        {if @month? and @day.date != @today,
          do: TimeFormatter.format_date(@day.date, "d MMM"),
          else: @day.date.day}
      </time>
      <span
        :if={@day.away > 1}
        class="flex items-center gap-1 whitespace-nowrap text-grey-900 tabular-nums"
      >
        <%!-- The words where the day has room for them; on phones and in narrow cells, the icon. --%>
        <span class="max-md:sr-only @max-[4rem]:sr-only">
          {ngettext("%{count} person", "%{count} people", @day.away)}
        </span>
        <Lucideicons.users class="hidden size-3 max-md:block @max-[4rem]:block" aria-hidden="true" />
        <span class="hidden max-md:inline @max-[4rem]:inline" aria-hidden="true">{@day.away}</span>
      </span>
    </div>
    """
  end

  # The weeks ahead grey the past days, a month the days of its neighbours.
  defp grey?(date, nil, today), do: Date.before?(date, today)
  defp grey?(date, month, _today), do: date.month != month.month

  attr :bar, :map, required: true
  attr :week, :integer, required: true

  defp bar(assigns) do
    ~H"""
    <div
      class="flex min-w-0"
      style={"grid-area: #{@bar.lane + 1} / #{@bar.first} / auto / #{@bar.last + 1}"}
    >
      <.tooltip
        id={"calendar-bar-#{@week}-#{@bar.entry.id}"}
        title={@bar.entry.title}
        text={summary(@bar.entry)}
        class="w-full min-w-0"
      >
        <.link
          kind="unstyled"
          navigate={@bar.entry.href}
          aria-label={details(@bar.entry)}
          data-calendar-bar={legend_group(@bar.entry.kind)}
          data-entry={@bar.entry.id}
          class={[
            "relative flex h-6 w-full min-w-0 items-center gap-1 px-2 text-xs max-md:px-1",
            bar_styles(@bar.entry.kind),
            hover_styles(@bar.entry.kind),
            if(@bar.starts?, do: "ml-1 rounded-l-sm max-md:ml-0.5", else: "border-l-0!"),
            if(@bar.ends?, do: "mr-1 rounded-r-sm max-md:mr-0.5", else: "border-r-0!")
          ]}
        >
          <.kind_icon kind={@bar.entry.kind} />
          <%= if @bar.entry.amount do %>
            <%!-- An amount without room wraps to a second line, which is cut off: half of it would mislead. --%>
            <span class="flex h-4 min-w-0 flex-wrap gap-x-1 overflow-clip whitespace-nowrap">
              <span>{@bar.entry.title}</span>
              <span>{@bar.entry.amount}</span>
            </span>
          <% else %>
            <%!-- One day on a phone has room for the first name only. --%>
            <span class={["truncate", @bar.first == @bar.last && "max-md:hidden"]}>
              {@bar.entry.title}
            </span>
            <span
              :if={@bar.first == @bar.last}
              class="min-w-0 overflow-clip whitespace-nowrap md:hidden"
            >
              {@bar.entry.short_title}
            </span>
          <% end %>
        </.link>
      </.tooltip>
    </div>
    """
  end

  attr :kind, :atom, required: true

  defp kind_icon(%{kind: :birthday} = assigns), do: ~H'<.figma_icon name="tort" class="size-3.5 shrink-0" />'

  defp kind_icon(%{kind: :tax} = assigns), do: ~H'<.figma_icon name="konta_bankowe" class="size-3.5 shrink-0" />'

  defp kind_icon(%{kind: :paid_tax} = assigns), do: ~H'<.figma_icon name="check" class="size-3.5 shrink-0" />'

  defp kind_icon(assigns), do: ~H""

  # Compared as text. The weeks ahead are placed by their first day: after the month it falls in and
  # before the next one, also when they start in the month before today's.
  defp period(%{month: nil, from: from}), do: Date.to_iso8601(from) <> "-ahead"
  defp period(%{month: month}), do: Date.to_iso8601(month)

  # The weekend, when hardly anything starts, leaves more room to the working days.
  defp columns_styles, do: "grid-cols-[repeat(5,minmax(0,1fr))_repeat(2,minmax(0,0.65fr))]"

  defp bar_styles(:accepted), do: "bg-grey-300 text-grey-900"
  defp bar_styles(:pending), do: "border border-dashed border-grey-500 bg-white text-grey-900"
  defp bar_styles(:birthday), do: "bg-grey-200 text-grey-900"
  defp bar_styles(tax) when tax in [:tax, :paid_tax], do: "bg-rust-200 text-rust-900"

  # The hover colour, which every week of a lit entry takes too (`data-lit`, see the hook), and
  # one step darker while pressed.
  defp hover_styles(:accepted),
    do: "hover:bg-grey-400 data-lit:bg-grey-400 active:bg-grey-500 data-lit:active:bg-grey-500"

  defp hover_styles(:pending), do: "hover:bg-grey-200 data-lit:bg-grey-200 active:bg-grey-300 data-lit:active:bg-grey-300"

  defp hover_styles(:birthday),
    do: "hover:bg-grey-300 data-lit:bg-grey-300 active:bg-grey-400 data-lit:active:bg-grey-400"

  defp hover_styles(tax) when tax in [:tax, :paid_tax],
    do: "hover:bg-rust-300 data-lit:bg-rust-300 active:bg-rust-400 data-lit:active:bg-rust-400"

  # What a legend item answers for.
  defp legend_group(kind) when kind in [:tax, :paid_tax], do: :tax
  defp legend_group(kind), do: kind

  defp legend do
    [
      {[:accepted], gettext("Accepted absence")},
      {[:pending], gettext("Pending absence")},
      {[:birthday], gettext("Birthdays")},
      {[:tax, :paid_tax], gettext("Taxes and ZUS")}
    ]
  end

  defp details(%{kind: :birthday} = entry),
    do: gettext("%{name}, birthday on %{date}", name: entry.title, date: TimeFormatter.format_date(entry.from, "d MMMM"))

  defp details(%{kind: :tax} = entry),
    do:
      gettext("%{payment}, due on %{date}",
        payment: entry.description,
        date: TimeFormatter.format_date(entry.from, "d MMMM")
      )

  defp details(%{kind: :paid_tax} = entry), do: gettext("%{payment}, paid", payment: entry.description)

  defp details(entry),
    do:
      "#{entry.title}, #{LeavePresentation.format_range(entry.from, entry.to)}, #{LeavePresentation.status_label(entry.kind)}"

  # The tooltip's second line, under the name.
  defp summary(%{kind: :birthday} = entry), do: TimeFormatter.format_date(entry.from, "d MMMM")
  defp summary(%{kind: kind} = entry) when kind in [:tax, :paid_tax], do: details(entry)

  defp summary(entry),
    do: "#{LeavePresentation.format_range(entry.from, entry.to)}, #{LeavePresentation.status_label(entry.kind)}"

  defp weekday(date), do: date |> TimeFormatter.format_date("EEE") |> String.trim_trailing(".")
end
