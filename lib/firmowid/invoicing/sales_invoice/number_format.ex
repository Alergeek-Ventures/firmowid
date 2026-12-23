defmodule Firmowid.Invoicing.SalesInvoice.NumberFormat do
  @moduledoc """
  The format of an invoice number, read from the number itself, so that the next one continues it.

  A number holds a counter and a year, and in a `:monthly` format also the month, joined by the
  same separator: `/`, `-` or `.`. The counter goes first (`01/12/2026`, `FV 7/2026`) or the year
  does (`FV/2026/12/001`). Whatever stands before and after them, such as `FV/` or `/FIZ`, belongs
  to the format and repeats in every number.

  Two formats with the same `sequence/1` count together: the leading zeros do not matter there.
  """

  @enforce_keys [:period]
  defstruct [
    :period,
    :counter_width,
    :month_width,
    order: :counter_first,
    separator: "/",
    prefix: "",
    suffix: ""
  ]

  @typedoc """
  The widths say how many digits the counter and the month are padded to; nil when the number the
  format was read from does not show it (`10` is the same in both).
  """
  @type t :: %__MODULE__{
          period: :monthly | :yearly,
          order: :counter_first | :year_first,
          separator: String.t(),
          prefix: String.t(),
          suffix: String.t(),
          counter_width: pos_integer() | nil,
          month_width: pos_integer() | nil
        }

  @type parsed :: %{
          format: t(),
          counter: non_neg_integer(),
          month: pos_integer() | nil,
          year: pos_integer()
        }

  @doc """
  The formats Firmowid offers on its own: monthly `NN/MM/YYYY[/SERIES]` or yearly
  `[SERIES/]N/YYYY`.
  """
  @spec standard(:monthly | :yearly, String.t() | nil) :: t()
  def standard(period, series \\ nil)

  def standard(:monthly, series),
    do: %__MODULE__{period: :monthly, suffix: if(series, do: "/#{series}", else: ""), counter_width: 2, month_width: 2}

  def standard(:yearly, series),
    do: %__MODULE__{period: :yearly, prefix: if(series, do: "#{series}/", else: ""), counter_width: 1}

  @doc "Reads the format, counter and period of a number, or `:error` when it has none."
  @spec parse(term()) :: {:ok, parsed()} | :error
  def parse(number) when is_binary(number) do
    Enum.find_value(patterns(), :error, fn {period, order, pattern} ->
      case Regex.named_captures(pattern, number) do
        nil -> nil
        captures -> {:ok, parsed(period, order, captures)}
      end
    end)
  end

  def parse(_number), do: :error

  # Read in this order: a number that fits a monthly format is a monthly one. Only the affixes of
  # a counter-first monthly number may hold digits, as elsewhere they could be another counter.
  defp patterns do
    [
      {:monthly, :counter_first,
       ~r"^(?<prefix>|.*?\D)(?<counter>\d+)(?<separator>[/.-])(?<month>0?[1-9]|1[0-2])\g{separator}(?<year>20\d{2})(?<suffix>|\D.*)$"u},
      {:monthly, :year_first,
       ~r"^(?<prefix>\D*)(?<year>20\d{2})(?<separator>[/.-])(?<month>0?[1-9]|1[0-2])\g{separator}(?<counter>\d+)(?<suffix>\D*)$"u},
      {:yearly, :counter_first, ~r"^(?<prefix>\D*)(?<counter>\d+)(?<separator>[/.-])(?<year>20\d{2})(?<suffix>\D*)$"u},
      {:yearly, :year_first, ~r"^(?<prefix>\D*)(?<year>20\d{2})(?<separator>[/.-])(?<counter>\d+)(?<suffix>\D*)$"u}
    ]
  end

  defp parsed(period, order, captures) do
    month = captures["month"]

    %{
      format: %__MODULE__{
        period: period,
        order: order,
        separator: captures["separator"],
        prefix: captures["prefix"],
        suffix: captures["suffix"],
        counter_width: shown_width(captures["counter"]),
        month_width: month && shown_width(month)
      },
      counter: String.to_integer(captures["counter"]),
      month: month && String.to_integer(month),
      year: String.to_integer(captures["year"])
    }
  end

  # A leading zero shows the padding, a single digit its absence.
  defp shown_width("0" <> _ = digits), do: String.length(digits)
  defp shown_width(<<_digit>>), do: 1
  defp shown_width(_digits), do: nil

  @doc "Writes the number with `counter` in the period of `date`."
  @spec number(t(), pos_integer(), Date.t()) :: String.t()
  def number(format, counter, date) do
    counter = pad(counter, format.counter_width || default_counter_width(format))
    month = if format.period == :monthly, do: [pad(date.month, format.month_width || 2)], else: []

    parts =
      case format.order do
        :counter_first -> [counter] ++ month ++ [date.year]
        :year_first -> [date.year] ++ month ++ [counter]
      end

    format.prefix <> Enum.join(parts, format.separator) <> format.suffix
  end

  defp default_counter_width(%{period: :monthly}), do: 2
  defp default_counter_width(%{period: :yearly}), do: 1

  defp pad(value, width), do: value |> Integer.to_string() |> String.pad_leading(width, "0")

  @doc "What numbers counted together share: the format without its padding."
  @spec sequence(t()) :: t()
  def sequence(format), do: %{format | counter_width: nil, month_width: nil}

  @doc "Whether a parsed number belongs to the month or year `date` is in."
  @spec in_period?(parsed(), Date.t()) :: boolean()
  def in_period?(%{month: month, year: year}, date), do: year == date.year and month in [nil, date.month]

  @doc "Fills in the padding `format` does not show from the newest of `others` that does."
  @spec with_padding_of(t(), [t()]) :: t()
  def with_padding_of(format, others) do
    same = Enum.filter(others, &(sequence(&1) == sequence(format)))

    %{
      format
      | counter_width: format.counter_width || Enum.find_value(same, & &1.counter_width),
        month_width: format.month_width || Enum.find_value(same, & &1.month_width)
    }
  end
end
