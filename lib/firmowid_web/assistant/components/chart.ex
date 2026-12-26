defmodule FirmowidWeb.Assistant.Components.Chart do
  @moduledoc """
  A bar chart the assistant drew from numbers it has read (`Firmowid.Assistant.Chart`): upright
  bars by month, as in the analysis trends, or lying bars that compare items. The numbers are a
  table, which is all a screen reader gets: under the items' bars at once, under the months'
  bars after "Show the numbers".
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

  attr :id, :string, required: true, doc: "The tool call that drew the chart."
  attr :chart, :map, required: true, doc: "`t:Firmowid.Assistant.Chart.t/0`"

  # TODO(design-review): a bordered card like the other cards in the conversation, with the
  # colours of Analiza (rust costs, teal income, graphite for the rest). Alternative: bars
  # straight on the page background, without a frame.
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
          mark: value && Bars.mark(value, scale),
          open?: is_nil(value),
          named?: length(assigns.chart.bars) <= @named_months or rem(month.month, 3) == 1
        }
      end

    assigns = assign(assigns, scale: scale, bars: bars, labels: label_styles(bars))

    ~H"""
    <div
      style={"grid-template-columns: repeat(#{length(@bars)}, minmax(0, 1fr))"}
      class="grid h-56 gap-0.5 @2xl:gap-2"
      aria-hidden="true"
    >
      <span
        :for={bar <- @bars}
        class="grid min-w-0 grid-cols-[minmax(0,1fr)] grid-rows-[minmax(0,1fr)_auto] gap-2 pt-6.5"
      >
        <Bars.column mark={bar.mark} scale={@scale} tone={tone(@chart.measure)} labels={@labels} />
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
        months: @chart |> open_months() |> Enum.map_join(", ", &Periods.month_name(&1, "LLLL y"))
      )}
    </p>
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
    <Button.button
      type="button"
      variant="unstyled"
      class="group flex cursor-pointer items-center gap-1 self-start text-sm font-medium text-grey-700 min-block-6 pointer-coarse:min-block-11 pointer-fine:hover:text-grey-900"
      aria-expanded="false"
      aria-controls={"#{@id}-numbers"}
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
    """
  end

  # The first bar and each January say their year, but close together they would run into each other.
  defp year(%{month: 1, year: year}, _index), do: year
  defp year(%{month: month, year: year}, 0) when month < 11, do: year
  defp year(_month, _index), do: :none

  defp label_styles(bars) do
    longest = Enum.max(for %{mark: %{label: label}} <- bars, do: String.length(label))
    characters = (longest + 1) * length(bars)

    cond do
      characters <= @phone_characters -> "block"
      characters <= @wide_characters -> "hidden @2xl:block"
      true -> "hidden"
    end
  end

  attr :chart, :map, required: true

  # The bars lie under the names in the table itself, so nothing is said twice.
  defp items(assigns) do
    assigns = assign(assigns, :scale, scale(assigns.chart))

    ~H"""
    <table class="text-sm inline-full">
      <.head label={gettext("Name")} value={value_label(@chart)} class="sr-only" />
      <tbody>
        <tr :for={bar <- @chart.bars}>
          <th scope="row" class="w-full py-1.5 text-start font-normal text-grey-700">
            <span class="mbe-1 block wrap-anywhere">{bar.label}</span>
            <Bars.row
              mark={Bars.mark(bar.value, @scale)}
              scale={@scale}
              tone={tone(@chart.measure)}
            />
          </th>
          <td class={["py-1.5 ps-4 text-end align-bottom leading-none", value_styles(bar.value)]}>
            {value(bar.value, @chart.unit)}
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

  defp value_styles(nil), do: "text-grey-600"
  defp value_styles(_value), do: "role-amount whitespace-nowrap text-grey-900"

  defp tone(:other), do: :neutral
  defp tone(measure), do: measure
end
