defmodule FirmowidWeb.Assistant.Components.Chart do
  @moduledoc """
  A bar chart the assistant drew from numbers it has read (`Firmowid.Assistant.Chart`): upright
  bars by month, as in the analysis trends, or lying bars that compare items, on tracks as wide as
  the card, with losses left of a common zero line marked "0". The numbers are a table, which is
  all a screen reader gets: the items' table holds their bars, the months' table opens under
  their bars with "Show the numbers".
  """
  use FirmowidWeb, :html

  alias Firmowid.Cldr.Number
  alias FirmowidUI.Components.Button
  alias FirmowidWeb.Analysis.Components.Bars
  alias FirmowidWeb.Analysis.Utilities.Periods
  alias Phoenix.LiveView.Rendered

  # The characters of all the values over the bars, each as long as the longest one and with a
  # space, that fit side by side on a phone and in the conversation's full width.
  @phone_characters 48
  @wide_characters 108

  # The names of more months than this would run into each other on a phone.
  @named_months 12

  # The pixels the month chart and a character of its labels take on a phone, for telling whether
  # a label at the first or the last column would leave the card.
  @phone_width 326
  @label_character 8

  # The pixels of the card's padding a label may reach into.
  @card_room 12

  attr :id, :string, required: true, doc: "The tool call that drew the chart."
  attr :chart, :map, required: true, doc: "`t:Firmowid.Assistant.Chart.t/0`"

  @doc "Renders the chart as a card in the conversation."
  @spec card(map()) :: Rendered.t()
  def card(assigns) do
    ~H"""
    <figure
      id={"assistant-chart-#{@id}"}
      class="@container flex flex-col gap-3 rounded-lg border border-grey-200 bg-white px-4 pbs-3 pbe-4"
      aria-labelledby={"assistant-chart-#{@id}-title"}
    >
      <figcaption>
        <span
          id={"assistant-chart-#{@id}-title"}
          class="block role-card-title-dense wrap-anywhere text-grey-900"
        >{@chart.title}</span>
        <span class="block text-xs role-secondary">{value_label(@chart)}</span>
      </figcaption>
      <.months :if={@chart.kind == :months} id={"assistant-chart-#{@id}"} chart={@chart} />
      <.items :if={@chart.kind == :items} chart={@chart} />
    </figure>
    """
  end

  attr :id, :string, required: true
  attr :chart, :map, required: true

  defp months(assigns) do
    scale = scale(assigns.chart)
    years = assigns.chart.bars |> Enum.map(& &1.label.year) |> Enum.uniq()

    bars =
      for {%{label: month, value: value}, index} <- Enum.with_index(assigns.chart.bars) do
        %{
          name: Periods.month_name(month, "LLL"),
          year: length(years) > 1 && year(month, index),
          value: value,
          mark: value && Bars.mark(value, scale),
          open?: is_nil(value),
          named?: length(assigns.chart.bars) <= @named_months or rem(month.month, 3) == 1,
          align: :center
        }
      end

    assigns = assign(assigns, scale: scale, bars: label_bars(bars))

    ~H"""
    <div
      style={"grid-template-columns: repeat(#{length(@bars)}, minmax(0, 1fr))"}
      class={["grid h-56 @2xl:gap-2", if(length(@bars) <= 12, do: "gap-1.5", else: "gap-0.5")]}
      aria-hidden="true"
    >
      <span
        :for={bar <- @bars}
        class="grid min-w-0 grid-cols-[minmax(0,1fr)] grid-rows-[minmax(0,1fr)_auto] gap-2 pt-6.5"
      >
        <Bars.column
          mark={bar.mark}
          scale={@scale}
          tone={tone(@chart.measure)}
          labels={bar.labels}
          align={bar.align}
        />
        <span class={[
          "flex flex-col items-center text-xs whitespace-nowrap",
          if(bar.open?, do: "text-grey-400", else: "text-grey-700")
        ]}>
          <span class={[!bar.named? && "@max-xl:invisible"]}>{bar.name}</span>
          <span :if={bar.year} class="role-secondary">
            {if bar.year != :none, do: bar.year, else: raw("&nbsp;")}
          </span>
        </span>
      </span>
    </div>
    <p :if={open_months(@chart) != []} class="text-xs role-secondary" aria-hidden="true">
      {gettext("Not closed yet, amounts may change: %{months}",
        months:
          @chart
          |> open_months()
          |> Enum.map_join(", ", &Firmowid.Cldr.Date.to_string!(&1, format: "LLLL y"))
      )}
    </p>
    <%!-- Above the table it opens, so it stays where it was clicked. The negative margins leave
    the card's padding under the closed button's text, whatever the height of its target. --%>
    <Button.button
      type="button"
      variant="unstyled"
      class="group flex cursor-pointer items-center gap-1 self-start text-sm font-medium text-grey-700 min-block-6 pointer-coarse:min-block-11 pointer-coarse:aria-[expanded=false]:-mbe-3 pointer-fine:hover:text-grey-900 pointer-fine:aria-[expanded=false]:-mbe-0.5"
      aria-expanded="false"
      aria-controls={"#{@id}-numbers"}
      data-holds-scroll
      phx-click={
        JS.toggle_class("sr-only", to: "##{@id}-numbers")
        |> JS.toggle_attribute({"aria-expanded", "true", "false"})
      }
    >
      <span class="underline-offset-[.2em] group-aria-expanded:hidden pointer-fine:group-hover:underline">
        {gettext("Show the numbers")}
      </span>
      <span class="hidden underline-offset-[.2em] group-aria-expanded:inline pointer-fine:group-hover:underline">
        {gettext("Hide the numbers")}
      </span>
      <Lucideicons.chevron_down
        class="size-3.5 group-aria-expanded:rotate-180 motion-safe:transition-transform motion-safe:duration-200 motion-safe:ease-out"
        aria-hidden="true"
      />
    </Button.button>
    <div id={"#{@id}-numbers"} class="sr-only">
      <table class="text-sm inline-full">
        <.head label={gettext("Month")} value={value_label(@chart)} />
        <tbody class="divide-y divide-grey-200">
          <tr :for={bar <- @chart.bars}>
            <th scope="row" class="py-1.5 text-start font-normal text-grey-700">
              {Periods.month_name(bar.label, "LLLL y")}
            </th>
            <td class={["py-1.5 text-end", value_styles(bar.value)]}>
              {if bar.value, do: value(bar.value, @chart.unit), else: pgettext("month", "Not closed")}
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  # The first bar and each January say their year, but close together they would run into each other.
  defp year(%{month: 1, year: year}, _index), do: year
  defp year(%{month: month, year: year}, 0) when month < 11, do: year
  defp year(_month, _index), do: :none

  # Every amount where all fit side by side; elsewhere only the highest one, if it is a gain, and
  # the lowest one, if it is a loss. No neighbour reaches past either, and they stand on opposite
  # sides of the zero line, so nothing covers them.
  defp label_bars(bars) do
    longest = Enum.max(for %{mark: %{label: label}} <- bars, do: String.length(label))
    characters = (longest + 1) * length(bars)

    all =
      cond do
        characters <= @phone_characters -> "block"
        characters <= @wide_characters -> "hidden @2xl:block"
        true -> "hidden"
      end

    bars = Enum.map(bars, &Map.put(&1, :labels, all))

    if all == "block", do: bars, else: label_extremes(bars)
  end

  defp label_extremes(bars) do
    closed = for {%{value: value}, index} <- Enum.with_index(bars), value, do: {value, index}
    {highest, top} = Enum.max_by(closed, &elem(&1, 0), Decimal)
    {lowest, bottom} = Enum.min_by(closed, &elem(&1, 0), Decimal)

    [Decimal.positive?(highest) && top, Decimal.negative?(lowest) && bottom]
    |> Enum.filter(& &1)
    |> Enum.reduce(bars, fn index, bars ->
      List.update_at(bars, index, &extreme(&1, index, length(bars)))
    end)
  end

  # A label much wider than its column would leave the card near either end. Where it has no room
  # to stand centred, it starts or ends with its column: only on a phone where the wide chart
  # has the room, as it does past its first and last column and where it shows every amount.
  defp extreme(bar, index, count) do
    gap = if count <= 12, do: 6, else: 2
    column = (@phone_width - (count - 1) * gap) / count
    overhang = (String.length(bar.mark.label) * @label_character - column) / 2
    room = fn columns -> columns * (column + gap) + @card_room end
    narrow? = bar.labels != "hidden" or (index > 0 and index < count - 1)

    align =
      cond do
        overhang > room.(index) -> if narrow?, do: :narrow_start, else: :start
        overhang > room.(count - 1 - index) -> if narrow?, do: :narrow_end, else: :end
        true -> :center
      end

    %{bar | align: align, labels: "block"}
  end

  attr :chart, :map, required: true

  # The bars lie under the names in the table itself, in rows of their own that only the eye
  # reads, so nothing is said twice.
  defp items(assigns) do
    assigns = assign(assigns, :scale, scale(assigns.chart))

    ~H"""
    <table class="text-sm inline-full">
      <.head label={gettext("Name")} value={value_label(@chart)} class="sr-only" />
      <tbody :if={Bars.losses?(@scale)} aria-hidden="true">
        <tr>
          <td colspan="2">
            <Bars.zero_label scale={@scale} />
          </td>
        </tr>
      </tbody>
      <tbody :for={{bar, index} <- Enum.with_index(@chart.bars)}>
        <tr class="align-top">
          <th
            scope="row"
            class={[
              "w-full text-start align-top font-normal wrap-anywhere text-grey-700",
              if(index == 0, do: "pt-1.5", else: "pt-5")
            ]}
          >
            {bar.label}
          </th>
          <td class={[
            "ps-4 text-end align-top role-amount whitespace-nowrap",
            amount_styles(@chart.measure, bar.value),
            if(index == 0, do: "pt-1.5", else: "pt-5")
          ]}>
            {value(bar.value, @chart.unit)}
          </td>
        </tr>
        <tr aria-hidden="true">
          <td colspan="2" class="pt-1.5">
            <Bars.row mark={Bars.mark(bar.value, @scale)} scale={@scale} tone={tone(@chart.measure)} />
          </td>
        </tr>
      </tbody>
    </table>
    """
  end

  attr :label, :string, required: true
  attr :value, :string, required: true
  attr :class, :string, default: nil

  defp head(assigns) do
    ~H"""
    <thead class={@class}>
      <tr class="role-table-header">
        <th scope="col" class="py-1.5 text-start font-normal">{@label}</th>
        <th scope="col" class="py-1.5 text-end font-normal">{@value}</th>
      </tr>
    </thead>
    """
  end

  defp scale(chart), do: Bars.scale(for %{value: %Decimal{} = value} <- chart.bars, do: value)

  defp open_months(chart), do: for(%{label: month, value: nil} <- chart.bars, do: month)

  # What the values are and their unit, as the chart's caption and the table's heading.
  defp value_label(%{unit: :hours}), do: gettext("Hours")

  defp value_label(%{measure: :costs, unit: {:currency, code}}), do: gettext("Costs, %{currency}", currency: code)

  defp value_label(%{measure: :income, unit: {:currency, code}}), do: gettext("Income, %{currency}", currency: code)

  defp value_label(%{measure: :result, unit: {:currency, code}}), do: gettext("Result, %{currency}", currency: code)

  defp value_label(%{unit: {:currency, code}}), do: gettext("Amount, %{currency}", currency: code)

  defp value(value, :hours), do: gettext("%{hours} h", hours: Number.to_string!(value, format: "#,##0.##"))

  defp value(value, {:currency, code}), do: Money.to_string!(Money.new(code, value))

  defp amount_styles(:result, value), do: if(Decimal.negative?(value), do: "text-brick-700", else: "text-grey-900")

  defp amount_styles(_measure, _value), do: "text-grey-900"

  defp value_styles(nil), do: "text-grey-600"
  defp value_styles(_value), do: "role-amount whitespace-nowrap text-grey-900"

  defp tone(:other), do: :neutral
  defp tone(measure), do: measure
end
