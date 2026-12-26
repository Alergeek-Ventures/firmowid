defmodule FirmowidWeb.Analysis.Components.Bars do
  @moduledoc """
  The bars of a chart around one zero line: values above it and losses below, both to one scale,
  so a negative value reads without its colour. The month chart of the analysis trends and the
  charts of the assistant draw with it. Decimal amounts remain authoritative; bar lengths are
  only a float projection.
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
        <.bar :if={@mark && @mark.side == :loss} mark={@mark} tone={@tone} labels={@labels} />
      </span>
      <span
        class="relative shrink-0 grow-0 border-be border-grey-200"
        style={"flex-basis: #{@scale.profit_share}%"}
      >
        <.bar :if={@mark && @mark.side == :profit} mark={@mark} tone={@tone} labels={@labels} />
      </span>
    </span>
    """
  end

  attr :mark, :map, required: true
  attr :tone, :atom, required: true
  attr :labels, :string, required: true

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
        "absolute inset-s-1/2 -translate-x-1/2 role-amount whitespace-nowrap",
        if(@mark.side == :loss, do: "-bottom-6.5", else: "-top-6.5"),
        if(@tone == :result and @mark.side == :loss, do: "text-brick-700", else: "text-grey-700"),
        @labels
      ]}>
        {@mark.label}
      </span>
    </span>
    """
  end

  attr :mark, :map, default: nil, doc: "`t:mark/0`, or nil for no bar"
  attr :scale, :map, required: true, doc: "`t:scale/0` of the whole chart"

  attr :tone, :atom,
    default: :result,
    values: [:result, :costs, :income, :neutral],
    doc: "as for `column/1`"

  @doc "Renders one lying bar across its parent, a loss to the left of the zero line."
  @spec row(map()) :: Rendered.t()
  def row(assigns) do
    ~H"""
    <span class="flex h-2" aria-hidden="true">
      <span
        :if={@scale.loss_share > 0}
        class="-my-1 flex shrink-0 justify-end border-e border-grey-400 py-1"
        style={"width: #{@scale.loss_share}%"}
      >
        <span
          :if={@mark && @mark.side == :loss}
          class={["min-w-0.5 rounded-s-xs", bar_styles(@tone, :loss)]}
          style={"width: #{@mark.length}%"}
        />
      </span>
      <span class="flex shrink-0" style={"width: #{@scale.profit_share}%"}>
        <span
          :if={@mark && @mark.side == :profit}
          class={["min-w-0.5 rounded-e-xs", bar_styles(@tone, :profit)]}
          style={"width: #{@mark.length}%"}
        />
      </span>
    </span>
    """
  end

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
