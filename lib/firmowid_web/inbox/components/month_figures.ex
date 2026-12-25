defmodule FirmowidWeb.Inbox.Components.MonthFigures do
  @moduledoc "This month in numbers: the member's hours, or the company's income and costs."

  use FirmowidWeb, :html

  @doc """
  The member's recorded time this month, as one large figure next to the icon
  of the calendar season, in the season's colours.
  """
  attr :duration, :integer, required: true, doc: "session seconds from Session.month_duration/2"
  attr :today, Date, required: true

  def personal_month(assigns) do
    {icon, color, icon_color} = season(assigns.today)
    assigns = assign(assigns, icon: icon, color: color, icon_color: icon_color)

    ~H"""
    <section
      id="inbox-personal-month"
      class="relative flex flex-col gap-2 rounded-sm bg-white p-5 pr-18"
    >
      <h2 class={["role-caps", @color]}>
        {Firmowid.Cldr.Date.to_string!(@today, format: "LLLL")} · {gettext("Hours worked")}
      </h2>
      <p class="role-figure">
        {hours_and_minutes(@duration)}
      </p>
      <Lucideicons.render!
        name={@icon}
        class={["absolute top-1/2 right-5 size-10 -translate-y-1/2 stroke-[0.9]", @icon_color]}
        aria-hidden="true"
      />
    </section>
    """
  end

  # Calendar seasons as counted in Poland: spring from 21 March, summer from
  # 22 June, autumn from 23 September, winter from 22 December.
  defp season(%Date{month: month, day: day}) do
    case {month, day} do
      day_of_year when day_of_year >= {12, 22} or day_of_year < {3, 21} ->
        {"snowflake", "text-teal-700", "text-teal-700"}

      day_of_year when day_of_year < {6, 22} ->
        {"sprout", "text-moss-700", "text-moss-700"}

      day_of_year when day_of_year < {9, 23} ->
        {"sun", "text-rust-700", "text-rust-500"}

      _autumn ->
        {"leaf", "text-rust-700", "text-rust-700"}
    end
  end

  # Whole hours read better without "0 min".
  defp hours_and_minutes(seconds) do
    case {div(seconds, 3600), rem(div(seconds, 60), 60)} do
      {hours, 0} -> pgettext("duration", "%{hours} h", hours: hours)
      {hours, minutes} -> gettext("%{hours} h %{minutes} min", hours: hours, minutes: minutes)
    end
  end

  @doc "The month in numbers as quiet label and value rows, for a side column."
  attr :month, :list, required: true

  def month_list(assigns) do
    ~H"""
    <%!-- On phones (Figma "Ten miesiąc") each number is a tile of its own, two to a row. --%>
    <section class="flex flex-col gap-2.5 rounded-sm bg-white p-5 max-md:gap-2 max-md:rounded-none max-md:bg-transparent max-md:p-0">
      <h2 class="role-caps">
        {gettext("This month")}
      </h2>
      <dl class="flex flex-col gap-2.5 max-md:grid max-md:grid-cols-2 max-md:gap-2">
        <div
          :for={kpi <- @month}
          class="relative flex items-baseline justify-between gap-3 text-sm max-md:min-w-0 max-md:flex-col max-md:items-start max-md:justify-start max-md:gap-1 max-md:rounded-sm max-md:bg-white max-md:px-4 max-md:py-3"
        >
          <dt class="truncate text-grey-700 max-md:max-w-full max-md:text-grey-600">
            <.link
              :if={kpi[:href]}
              navigate={kpi.href}
              class="underline decoration-grey-300 underline-offset-[.2em] after:absolute after:inset-0 hover:decoration-current"
            >{kpi.label}</.link>
            <span :if={!kpi[:href]}>{kpi.label}</span>
          </dt>
          <dd class={[
            "shrink-0 font-medium tabular-nums max-md:text-lg max-md:font-semibold",
            kpi.side == :sales && "text-teal-700",
            kpi.side == :cost && "text-rust-700",
            is_nil(kpi.side) && "text-grey-900"
          ]}>
            {kpi.value}
          </dd>
        </div>
      </dl>
    </section>
    """
  end
end
