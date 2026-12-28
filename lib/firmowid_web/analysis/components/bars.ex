defmodule FirmowidWeb.Analysis.Components.Bars do
  @moduledoc """
  The bars of a chart. Upright ones stand around one zero line: values above it and losses
  below, both to one scale, so a negative value reads without its colour. The month chart of the
  analysis trends and the assistant's draw with them. Lying ones, which compare the items of an
  assistant chart, lie on tracks and do the same sideways: losses left of a common zero line,
  marked "0", and profits right of it. Without losses there is no line and every bar starts at the
  left edge. Decimal amounts remain authoritative; bar lengths are only a float projection.
  """
  use FirmowidWeb, :html

  alias Firmowid.Cldr.Number
  alias Phoenix.LiveView.Rendered

  @typedoc "The largest value on each side of zero and the percent of the chart each side takes."
  @type scale :: %{
          max_profit: Decimal.t(),
          max_loss: Decimal.t(),
          profit_share: number(),
          loss_share: number()
        }

  @typedoc "A bar: its side of zero, its percent of that side and the value rounded for its end."
  @type mark :: %{side: :profit | :loss, length: number(), label: String.t()}

  @doc "The common scale of the `amounts`."
  @spec scale([Decimal.t()]) :: scale()
  def scale(amounts) do
    max_profit = Enum.reduce(amounts, Decimal.new(0), &Decimal.max/2)
    max_loss = amounts |> Enum.reduce(Decimal.new(0), &Decimal.min/2) |> Decimal.abs()
    range = Decimal.add(max_profit, max_loss)

    %{
      max_profit: max_profit,
      max_loss: max_loss,
      profit_share: percent(max_profit, range),
      loss_share: percent(max_loss, range)
    }
  end

  # Not the share, which rounds a loss far smaller than the largest profit to nothing.
  @doc "Whether the scale has losses, so that its lying bars need the zero line and the \"0\"."
  @spec losses?(scale()) :: boolean()
  def losses?(scale), do: Decimal.positive?(scale.max_loss)

  @doc "The bar of an amount on the scale, or nil for zero."
  @spec mark(Decimal.t(), scale()) :: mark() | nil
  def mark(amount, scale) do
    label = Number.to_string!(amount, format: :short)

    cond do
      Decimal.negative?(amount) ->
        %{side: :loss, length: percent(Decimal.abs(amount), scale.max_loss), label: label}

      Decimal.positive?(amount) ->
        %{side: :profit, length: percent(amount, scale.max_profit), label: label}

      true ->
        nil
    end
  end

  attr :mark, :map, default: nil, doc: "`t:mark/0`, or nil for no bar"

  attr :scale, :map, required: true, doc: "`t:scale/0` of the whole chart"

  attr :tone, :atom,
    default: :result,
    values: [:result, :costs, :income, :neutral],
    doc: "what the values are; a loss has its own colour only among results"

  attr :labels, :string,
    default: "hidden @xl:block",
    doc: "when the rounded value shows at the bar's end"

  attr :align, :atom,
    default: :center,
    values: [:center, :start, :end, :narrow_start, :narrow_end],
    doc: "where the value sits: over the bar or from one of its edges, the `narrow_` ones only below the `@2xl` width"

  @doc """
  Renders one upright bar, as tall as its parent. The rounded value sits at the bar's free end,
  above a profit and below a loss; the parent leaves 34px for it on top. Inside a `group` the bar
  darkens while the group is hovered.
  """
  @spec column(map()) :: Rendered.t()
  def column(assigns) do
    ~H"""
    <span
      class={["flex h-full flex-col-reverse", @scale.loss_share > 0 && "pb-6.5"]}
      aria-hidden="true"
    >
      <span class="relative shrink-0 grow-0" style={"flex-basis: #{@scale.loss_share}%"}>
        <.bar
          :if={@mark && @mark.side == :loss}
          mark={@mark}
          tone={@tone}
          labels={@labels}
          align={@align}
        />
      </span>
      <span
        class="relative shrink-0 grow-0 border-be border-grey-200"
        style={"flex-basis: #{@scale.profit_share}%"}
      >
        <.bar
          :if={@mark && @mark.side == :profit}
          mark={@mark}
          tone={@tone}
          labels={@labels}
          align={@align}
        />
      </span>
    </span>
    """
  end

  attr :mark, :map, required: true
  attr :tone, :atom, required: true
  attr :labels, :string, required: true
  attr :align, :atom, required: true

  defp bar(assigns) do
    ~H"""
    <span
      style={"--bar: #{@mark.length}%"}
      class={[
        "absolute inset-x-0 mx-auto block h-(--bar) min-h-0.5 w-full max-w-8 motion-safe:transition-colors motion-safe:duration-150",
        bar_styles(@tone, @mark.side),
        if(@mark.side == :loss, do: "top-0 rounded-b-xs", else: "bottom-0 rounded-t-xs")
      ]}
    >
      <span class={[
        "absolute role-amount whitespace-nowrap",
        align_styles(@align),
        if(@mark.side == :loss, do: "-bottom-6.5", else: "-top-6.5"),
        if(@tone == :result and @mark.side == :loss, do: "text-brick-700", else: "text-grey-700"),
        @labels
      ]}>
        {@mark.label}
      </span>
    </span>
    """
  end

  attr :mark, :map, default: nil, doc: "`t:mark/0`, or nil for an empty track"
  attr :scale, :map, required: true, doc: "`t:scale/0` of the whole chart"

  attr :tone, :atom,
    default: :result,
    values: [:result, :costs, :income, :neutral],
    doc: "as for `column/1`; other than a loss among results, a negative amount is grey"

  @doc """
  Renders one lying bar on a track as wide as its parent. Where the chart has losses, the zero
  line crosses the track: a loss reaches left of it and a profit right of it, both to one scale.
  """
  @spec row(map()) :: Rendered.t()
  def row(assigns) do
    assigns = assign(assigns, :losses?, losses?(assigns.scale))

    ~H"""
    <span
      class={["flex h-2 rounded-e-xs bg-grey-200", @losses? && "rounded-s-xs"]}
      aria-hidden="true"
    >
      <.sides scale={@scale}>
        <:loss>
          <span
            :if={@mark && @mark.side == :loss}
            class={["min-w-0.5 rounded-s-xs", row_styles(@tone, :loss)]}
            style={"width: #{@mark.length}%"}
          />
        </:loss>
        <:zero>
          <span class="absolute -inset-y-0.75 inset-s-0 w-px bg-grey-400" />
        </:zero>
        <:profit>
          <span
            :if={@mark && @mark.side == :profit}
            class={["min-w-0.5 rounded-e-xs", row_styles(@tone, :profit)]}
            style={"width: #{@mark.length}%"}
          />
        </:profit>
      </.sides>
    </span>
    """
  end

  attr :scale, :map, required: true, doc: "`t:scale/0` of the whole chart"

  @doc """
  Renders the "0" centred over the zero line of the `row/1`s below it, for a chart with
  `losses?/1`.
  """
  @spec zero_label(map()) :: Rendered.t()
  def zero_label(assigns) do
    ~H"""
    <span class="flex h-4" aria-hidden="true">
      <.sides scale={@scale}>
        <:zero>
          <span class="absolute inset-s-1/2 -translate-x-1/2 text-xs role-secondary">0</span>
        </:zero>
      </.sides>
    </span>
    """
  end

  attr :scale, :map, required: true
  slot :loss
  slot :zero, required: true
  slot :profit

  # The two sides of a lying chart and the line between them, so the bars and the "0" share one
  # layout. The sides split the width the line leaves in proportion to their largest values, and
  # one that has a value keeps the 2px of the smallest bar.
  defp sides(assigns) do
    ~H"""
    <span
      :if={losses?(@scale)}
      class="flex min-w-0.5 basis-0 justify-end"
      style={"flex-grow: #{@scale.loss_share}"}
    >
      {render_slot(@loss)}
    </span>
    <span :if={losses?(@scale)} class="relative w-px shrink-0">{render_slot(@zero)}</span>
    <span
      class={["flex basis-0", Decimal.positive?(@scale.max_profit) && "min-w-0.5"]}
      style={"flex-grow: #{@scale.profit_share}"}
    >
      {render_slot(@profit)}
    </span>
    """
  end

  defp align_styles(:center), do: "inset-s-1/2 -translate-x-1/2"
  defp align_styles(:start), do: "inset-s-0"
  defp align_styles(:end), do: "inset-e-0"
  defp align_styles(:narrow_start), do: "inset-s-0 @2xl:inset-s-1/2 @2xl:-translate-x-1/2"

  defp align_styles(:narrow_end), do: "inset-e-0 @2xl:inset-s-1/2 @2xl:inset-e-auto @2xl:-translate-x-1/2"

  defp row_styles(:result, :loss), do: bar_styles(:result, :loss)
  defp row_styles(_tone, :loss), do: "bg-grey-400"
  defp row_styles(tone, :profit), do: bar_styles(tone, :profit)

  defp bar_styles(:result, :loss), do: "bg-brick-700 pointer-fine:group-hover:bg-brick-800"
  defp bar_styles(:costs, _side), do: "bg-rust-600 pointer-fine:group-hover:bg-rust-700"
  defp bar_styles(:neutral, _side), do: "bg-grey-700 pointer-fine:group-hover:bg-grey-800"

  defp bar_styles(_result_or_income, _side), do: "bg-teal-600 pointer-fine:group-hover:bg-teal-700"

  defp percent(amount, total) do
    if Decimal.eq?(total, 0),
      do: 0,
      else: amount |> Decimal.div(total) |> Decimal.to_float() |> Kernel.*(100) |> Float.round(2)
  end
end
