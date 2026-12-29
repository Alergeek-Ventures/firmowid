defmodule FirmowidWeb.Inbox.Components.CalendarMonthNavigation do
  @moduledoc """
  What says which dates the company calendar shows and leads to other months: at the end of the
  legend's line, or on a line of its own where the two do not fit.
  """

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button

  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Inbox.Utilities.CompanyCalendar
  alias FirmowidWeb.Inbox.Utilities.Navigation

  # An invisible box that takes the taps on phones and does not move the layout. It ends at the
  # grid below: 11px above the 30px control, 3px under it.
  @tap_area "max-md:relative max-md:before:absolute max-md:before:-top-3 max-md:before:-bottom-1"

  @doc """
  On its own line 20px tall, the dates on the left and the controls on the right, the 30px buttons
  overflowing it. Sharing the legend's line, 36px tall with the dates between "Dzisiaj" and the arrows.
  """
  attr :calendar, :map, required: true, doc: "from `CompanyCalendar.build/3`"
  attr :today, Date, required: true
  attr :shareable?, :boolean, required: true, doc: "whether the legend is beside or above it"

  def month_row(assigns) do
    {previous, next} = CompanyCalendar.neighbours(assigns.calendar.month, assigns.today)
    assigns = assign(assigns, previous: previous, next: next)

    ~H"""
    <div class={[
      "flex h-5 items-center gap-1",
      @shareable? && "@min-[60rem]:h-9 @min-[60rem]:shrink-0 @min-[60rem]:gap-2"
    ]}>
      <%!-- Not there in the weeks ahead: nothing stands before it, so nothing moves. Its box stays,
           so that the patch does not take the arrows out of the page and their focus with them. --%>
      <div id="calendar-today-slot" class="contents">
        <.button
          :if={@calendar.month}
          id="calendar-today"
          type="button"
          variant="tertiary"
          size="small"
          class={[
            "max-md:before:inset-x-0",
            tap_area_styles(),
            @shareable? && "@min-[60rem]:mr-1"
          ]}
          phx-click={Navigation.calendar_path() |> JS.patch() |> JS.focus(to: "#calendar-previous")}
        >
          {gettext("Today")}
        </.button>
      </div>
      <%!-- Written after "Dzisiaj", as the shared line shows it; on its own line it comes first. --%>
      <%!-- The ids keep these in place when "Dzisiaj" comes or goes, so an arrow keeps the focus. --%>
      <div
        id="calendar-title"
        class={[
          "order-first mr-auto min-w-0",
          @shareable? && "@min-[60rem]:order-0 @min-[60rem]:mr-0"
        ]}
        aria-live="polite"
        aria-atomic="true"
      >
        <h2 class="truncate text-sm font-medium text-grey-900">{title(@calendar)}</h2>
      </div>
      <div id="calendar-arrows" class="flex shrink-0 items-center gap-1">
        <.arrow direction={:previous} month={@previous} today={@today} />
        <.arrow direction={:next} month={@next} today={@today} />
      </div>
    </div>
    """
  end

  attr :direction, :atom, required: true
  attr :month, Date, required: true, doc: "where the arrow leads"
  attr :today, Date, required: true

  defp arrow(assigns) do
    limit? = not CompanyCalendar.reachable?(assigns.month, assigns.today)

    {limit_label, tap_area} =
      case assigns.direction do
        :previous -> {gettext("Previous month"), "max-md:before:-inset-x-0.75"}
        # The next arrow has the page's margin beside it, the previous one only its neighbours.
        :next -> {gettext("Next month"), "max-md:before:-left-0.75 max-md:before:-right-3.5"}
      end

    assigns =
      assign(assigns,
        limit?: limit?,
        label:
          if(limit?,
            do: limit_label,
            else: gettext("Show %{month}", month: month_name(assigns.month))
          ),
        extra_tap_area: tap_area
      )

    # aria-disabled, not disabled, keeps the focus at a limit. The primitive styles only
    # `disabled`, so its ghost disabled look (grey-600 text, no fill) is repeated here.
    ~H"""
    <.icon_button
      id={"calendar-#{@direction}"}
      label={@label}
      size="small"
      variant="ghost"
      aria-disabled={@limit? && "true"}
      data-step={@direction}
      class={[
        "aria-disabled:cursor-default aria-disabled:text-grey-600 aria-disabled:hover:bg-transparent aria-disabled:active:scale-100 aria-disabled:active:bg-transparent aria-disabled:active:text-grey-600",
        tap_area_styles(),
        @extra_tap_area
      ]}
    >
      <Lucideicons.chevron_left :if={@direction == :previous} aria-hidden="true" />
      <Lucideicons.chevron_right :if={@direction == :next} aria-hidden="true" />
    </.icon_button>
    """
  end

  defp tap_area_styles, do: @tap_area

  # The weeks ahead are named by their first and last day, a month by its name.
  defp title(%{month: nil, from: from, to: to}),
    do: "#{TimeFormatter.format_date(from, "d MMMM")} – #{TimeFormatter.format_date(to, "d MMMM")}"

  defp title(%{month: month}) do
    {initial, rest} = month |> month_name() |> String.split_at(1)
    String.upcase(initial) <> rest
  end

  defp month_name(month), do: TimeFormatter.format_date(month, "LLLL y")
end
