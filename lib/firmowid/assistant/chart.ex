defmodule Firmowid.Assistant.Chart do
  @moduledoc """
  The assistant's `show_chart` tool: shows the user a bar chart of numbers the model has read, by
  month or by category, project or another item. The model gives the numbers and the application
  draws them. The chart is stored only as the call's arguments, so the page reads them with the
  same `parse/1` that accepted the call.
  """

  alias Firmowid.Currencies.NbpApiClient

  @name "show_chart"
  @measures %{"costs" => :costs, "income" => :income, "result" => :result, "other" => :other}
  @hours "h"
  @units ["PLN" | NbpApiClient.supported_currencies()] ++ [@hours]

  # More bars than this are unreadable on a phone.
  @max_months 24
  @max_items 12

  # Past any company's books; a longer number is a mistake and would not fit the chart.
  @max_value 1_000_000_000_000

  @typedoc "A bar: its month or name, and its value, nil in a month whose figure is not final yet."
  @type bar :: %{label: Date.t() | String.t(), value: Decimal.t() | nil}

  @type t :: %{
          title: String.t(),
          kind: :months | :items,
          measure: :costs | :income | :result | :other,
          unit: {:currency, String.t()} | :hours,
          bars: [bar()]
        }

  @doc "The name of the tool. It only draws, so it needs no approval."
  @spec name() :: String.t()
  def name, do: @name

  @doc "Returns the tool with its callback."
  @spec tool() :: {ReqLLM.Tool.t(), (map(), map() -> {:ok, String.t()})}
  def tool do
    tool =
      ReqLLM.Tool.new!(
        name: @name,
        description: """
        Shows the user a bar chart below your reply, with the same numbers as a table. Use it when
        the answer is a change over at least two months or a comparison of at least two categories,
        projects or other items. Answer with text when there is one number or one month. Every value
        must come from a tool result; add values up with run_script first. One chart shows one
        measure in one unit: call the tool again for another one.
        """,
        parameter_schema: %{
          "type" => "object",
          "properties" => %{
            "title" => %{
              "type" => "string",
              "description" => "What the chart shows and for which period, a few words in the conversation's language"
            },
            "kind" => %{
              "type" => "string",
              "enum" => ["months", "items"],
              "description" =>
                "months: a bar for each month, at most #{@max_months}; items: a bar for each category, project or other item, at most #{@max_items}, the largest first"
            },
            "measure" => %{
              "type" => "string",
              "enum" => Map.keys(@measures),
              "description" =>
                "What the values are. Costs are positive, a refund larger than the costs negative; a loss is a negative result."
            },
            "unit" => %{
              "type" => "string",
              "enum" => @units,
              "description" => "The currency of the amounts, or h for hours"
            },
            "bars" => %{
              "type" => "array",
              "items" => %{
                "type" => "object",
                "properties" => %{
                  "label" => %{
                    "type" => "string",
                    "description" => "The month as YYYY-MM, or the item's name as the user knows it"
                  },
                  "value" => %{
                    "type" => ["number", "null"],
                    "description" => "null only for a month that is not closed yet, whose amounts may still change"
                  }
                },
                "required" => ["label", "value"],
                "additionalProperties" => false
              }
            }
          },
          "required" => ["title", "kind", "measure", "unit", "bars"],
          "additionalProperties" => false
        },
        callback: fn _arguments -> {:error, "Not run."} end
      )

    {tool, fn arguments, _context -> {:ok, Jason.encode!(show(arguments))} end}
  end

  defp show(arguments) do
    case parse(arguments) do
      # The model otherwise tends to tell the user that the chart is above its answer.
      {:ok, _chart} -> %{shown: true, place: "below your reply"}
      {:error, message} -> %{error: "#{message} No chart was shown."}
    end
  end

  @doc "Reads the call's arguments as a chart, or tells the model what to correct."
  @spec parse(term()) :: {:ok, t()} | {:error, String.t()}
  def parse(%{"title" => title, "kind" => kind, "measure" => measure, "unit" => unit, "bars" => bars})
      when is_binary(title) and kind in ["months", "items"] and is_map_key(@measures, measure) and unit in @units and
             is_list(bars) do
    kind = if kind == "months", do: :months, else: :items
    measure = Map.fetch!(@measures, measure)

    with :ok <- check(String.trim(title) != "", "The title is empty."),
         {:ok, bars} <- bars(bars, kind),
         :ok <- check_count(bars, kind),
         :ok <- check_labels(bars, kind),
         :ok <- check_values(bars, measure) do
      {:ok,
       %{
         title: String.trim(title),
         kind: kind,
         measure: measure,
         unit: if(unit == @hours, do: :hours, else: {:currency, unit}),
         bars: bars
       }}
    end
  end

  def parse(_arguments), do: {:error, "Pass title, kind, measure, unit and bars as the schema says."}

  defp bars(bars, kind) do
    Enum.reduce_while(bars, {:ok, []}, fn bar, {:ok, read} ->
      case bar(bar, kind) do
        {:ok, bar} -> {:cont, {:ok, read ++ [bar]}}
        error -> {:halt, error}
      end
    end)
  end

  defp bar(%{"label" => label, "value" => value}, kind) when is_binary(label) do
    with {:ok, label} <- label(String.trim(label), kind),
         {:ok, value} <- value(value, kind) do
      {:ok, %{label: label, value: value}}
    end
  end

  defp bar(_bar, _kind), do: {:error, "Every bar needs a label and a value."}

  defp label("", _kind), do: {:error, "A label is empty."}
  defp label(name, :items), do: {:ok, name}

  defp label(month, :months) do
    with true <- month =~ ~r/^\d{4}-\d{2}$/,
         {:ok, date} <- Date.from_iso8601(month <> "-01") do
      {:ok, date}
    else
      _invalid -> {:error, "Write every month as YYYY-MM."}
    end
  end

  defp value(nil, :months), do: {:ok, nil}

  # The sums of a script are floats: 0.1 + 0.2 is 0.30000000000000004, and a zero sum may be
  # -1.4e-14, which rounds to -0.00 until 0 is added.
  defp value(value, _kind) when is_number(value) and abs(value) < @max_value,
    do: {:ok, value |> to_string() |> Decimal.new() |> Decimal.round(2) |> Decimal.add(0)}

  defp value(_value, _kind), do: {:error, "Every value must be a number; only a month that is not closed may have null."}

  defp check_count(bars, kind) do
    max = if kind == :months, do: @max_months, else: @max_items

    cond do
      length(bars) > max ->
        {:error, "At most #{max} bars fit: shorten the period or add the smallest items up into one."}

      Enum.count(bars, & &1.value) < 2 ->
        {:error, "A chart needs at least two values. Answer with text."}

      true ->
        :ok
    end
  end

  defp check_labels(bars, :items) do
    check(bars == Enum.uniq_by(bars, & &1.label), "Two bars have the same label.")
  end

  # A missing month would pass for the one after it.
  defp check_labels([first | rest], :months) do
    rest
    |> Enum.reduce_while(first.label, fn bar, month ->
      next = Date.shift(month, month: 1)
      if bar.label == next, do: {:cont, next}, else: {:halt, nil}
    end)
    |> check(
      "Give every month between the first and the last one, in order: 0 where there is nothing, null where the month is not closed."
    )
  end

  defp check_values(bars, measure) do
    values = for %{value: %Decimal{} = value} <- bars, do: value

    cond do
      Enum.all?(values, &Decimal.eq?(&1, 0)) ->
        {:error, "Every value is zero. Answer with text."}

      measure == :costs and Enum.all?(values, &(not Decimal.positive?(&1))) ->
        {:error, "Pass costs as positive numbers."}

      true ->
        :ok
    end
  end

  defp check(correct?, message), do: if(correct?, do: :ok, else: {:error, message})
end
