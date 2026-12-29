defmodule FirmowidWeb.Inbox.Components.CompanyCalendar do
  @moduledoc "The company's dates ahead as weeks of a calendar, in place of the queue."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Inbox.Utilities.Navigation
  alias FirmowidWeb.Timetracker.Utilities.LeavePresentation

  @doc """
  The weeks from the current one on, under the dates they span. An absence is a bar across its
  days, solid once accepted and dashed while it waits for a decision; a birthday is a grey one with
  a cake and a tax or ZUS payment a rust one, with a check once paid. Those that share days lie one
  under another, and a day that takes two or more people away says how many.
  """
  attr :calendar, :map, required: true, doc: "from `CompanyCalendar.build/3`"
  attr :today, Date, required: true

  def company_calendar(assigns) do
    ~H"""
    <section id="inbox-calendar" class="flex flex-col gap-2">
      <%!-- As tall as a section's header of the queue, whose first card starts where the weeks do. --%>
      <h2 class="flex h-5 items-center text-sm font-medium text-grey-900">
        {TimeFormatter.format_date(@calendar.from, "d MMMM")} – {TimeFormatter.format_date(
          @calendar.to,
          "d MMMM"
        )}
      </h2>
      <%!-- On phones edge to edge, as the queue's lists. --%>
      <div class="overflow-clip rounded-sm bg-white max-md:-mx-4 max-md:rounded-none max-md:border-y max-md:border-grey-200">
        <div class={["grid border-b border-grey-200", columns_styles()]} aria-hidden="true">
          <span
            :for={day <- hd(@calendar.weeks).days}
            class="px-2 py-1 text-sm role-secondary max-md:px-1"
          >
            {weekday(day.date)}
          </span>
        </div>
        <ol>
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
                today={@today}
              />
              <.bar :for={bar <- week.bars} :key={bar.entry.id} bar={bar} />
            </div>
          </li>
        </ol>
      </div>
      <.link
        :if={Date.before?(@calendar.until, Navigation.last_calendar_month(@today))}
        kind="button"
        patch={Navigation.calendar_path(Date.shift(@calendar.until, month: 1))}
        variant="outline"
        size="small"
        class="mt-1 self-center"
      >
        {gettext("Show %{month}",
          month: TimeFormatter.format_date(Date.shift(@calendar.until, month: 1), "LLLL")
        )}
        <Lucideicons.chevron_down aria-hidden="true" />
      </.link>
      <p :if={@calendar.unshared_birthdays?} class="mt-1 text-sm role-secondary">
        {gettext("Birthdays show here for the people who share theirs in their settings.")}
      </p>
    </section>
    """
  end

  @doc """
  What the bars of the calendar mean, for the kinds it has. It takes the place of the queue's
  filter and is as tall.
  """
  attr :calendar, :map, required: true, doc: "from `CompanyCalendar.build/3`"

  def calendar_legend(assigns) do
    ~H"""
    <div class="flex min-h-9 items-center text-sm role-secondary max-md:h-12 max-md:text-xs">
      <p :if={@calendar.kinds == []}>
        {gettext("No absences, birthdays or taxes in these weeks.")}
      </p>
      <ul
        :if={@calendar.kinds != []}
        class="flex flex-wrap items-center gap-x-4 gap-y-1 max-md:grid max-md:grid-flow-col max-md:grid-rows-2"
      >
        <li
          :for={{kinds, label} <- legend()}
          :if={Enum.any?(kinds, &(&1 in @calendar.kinds))}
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

            Date.before?(@day.date, @today) ->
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

  attr :bar, :map, required: true

  defp bar(assigns) do
    ~H"""
    <.link
      kind="unstyled"
      navigate={@bar.entry.href}
      title={details(@bar.entry)}
      aria-label={details(@bar.entry)}
      style={"grid-area: #{@bar.lane + 1} / #{@bar.first} / auto / #{@bar.last + 1}"}
      class={[
        "relative flex h-6 min-w-0 items-center gap-1 px-2 text-xs transition-colors max-md:px-1",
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
        <span :if={@bar.first == @bar.last} class="min-w-0 overflow-clip whitespace-nowrap md:hidden">
          {@bar.entry.short_title}
        </span>
      <% end %>
    </.link>
    """
  end

  attr :kind, :atom, required: true

  defp kind_icon(%{kind: :birthday} = assigns), do: ~H'<.figma_icon name="tort" class="size-3.5 shrink-0" />'

  defp kind_icon(%{kind: :tax} = assigns), do: ~H'<.figma_icon name="konta_bankowe" class="size-3.5 shrink-0" />'

  defp kind_icon(%{kind: :paid_tax} = assigns), do: ~H'<.figma_icon name="check" class="size-3.5 shrink-0" />'

  defp kind_icon(assigns), do: ~H""

  # The weekend, when hardly anything starts, leaves more room to the working days.
  defp columns_styles, do: "grid-cols-[repeat(5,minmax(0,1fr))_repeat(2,minmax(0,0.65fr))]"

  defp bar_styles(:accepted), do: "bg-moss-200 text-moss-900"
  defp bar_styles(:pending), do: "border border-dashed border-grey-500 bg-white text-grey-900"
  defp bar_styles(:birthday), do: "bg-grey-200 text-grey-900"
  defp bar_styles(tax) when tax in [:tax, :paid_tax], do: "bg-rust-200 text-rust-900"

  defp hover_styles(:accepted), do: "hover:bg-moss-300"
  defp hover_styles(:pending), do: "hover:bg-grey-100"
  defp hover_styles(:birthday), do: "hover:bg-grey-300"
  defp hover_styles(tax) when tax in [:tax, :paid_tax], do: "hover:bg-rust-300"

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

  defp weekday(date), do: date |> TimeFormatter.format_date("EEE") |> String.trim_trailing(".")
end
