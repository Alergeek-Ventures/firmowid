defmodule Firmowid.Analysis.CategoryTotals do
  @moduledoc """
  Pure aggregation of single-currency amounts into company, taxes, project and
  unassigned shares. Callers must normalize or separate currencies before aggregation.
  Allocation conserves each entity's rounded cent amount.
  """

  @type category_key ::
          {:project, String.t()} | {:function, String.t()} | :company | :taxes | :unassigned
  @type category :: %{
          key: category_key(),
          name: String.t() | nil,
          color: String.t(),
          amount: Decimal.t()
        }
  @type totals :: %{
          total_income: Decimal.t(),
          total_expenses: Decimal.t(),
          net_profit: Decimal.t(),
          income_categories: [category()],
          expense_categories: [category()]
        }

  @doc """
  Aggregates `{single_currency_amount, loaded_entity_tags}` pairs.

  Rounds each signed amount to cents and allocates project shares in
  proportion to each tag's `weight` (equally without weights), giving leftover
  cents to the largest remainders, then to sorted IDs. Shares of overhead tag
  definitions are keyed `{:function, id}`: they are shared costs, selected by
  the company filter. Built-in categories have nil names for caller-owned
  translation. Internal entities are excluded.

  Filters select shares with OR semantics (`{:project, id}`, `{:company}` or `{:taxes}`),
  after allocation. Category amounts are positive, except a negative amount an
  entity puts on its own side; expense totals stay negative.
  Zero shares are omitted. Rows are deterministically ordered by category key.
  """
  @spec aggregate(
          [{Decimal.t(), [map()]} | {Decimal.t(), [map()], :income | :expenses}],
          [tuple()]
        ) :: totals()
  def aggregate(entities, filters \\ []) do
    categories =
      Enum.reduce(entities, %{income: %{}, expenses: %{}}, fn entry, acc ->
        {amount, tags, side} = normalize(entry)
        direction = side || if(Decimal.negative?(amount), do: :expenses, else: :income)
        # A negative amount forced onto its side lowers it instead of raising the other one.
        lowers? = direction == :income and Decimal.negative?(amount)

        amount
        |> split(tags)
        |> Enum.filter(&(selected?(&1.key, filters) and Decimal.positive?(&1.amount)))
        |> Enum.reduce(acc, fn row, acc ->
          row = if lowers?, do: %{row | amount: Decimal.negate(row.amount)}, else: row

          update_in(acc, [direction], fn rows ->
            Map.update(rows, row.key, row, &%{&1 | amount: Decimal.add(&1.amount, row.amount)})
          end)
        end)
      end)

    build_totals(category_list(categories.income), category_list(categories.expenses))
  end

  @doc """
  Splits one entity's amount into its category shares exactly as `aggregate/2`
  allocates them, including zero shares; none for an internal entity. Share
  amounts are positive and sum to the absolute amount rounded to cents.
  """
  @spec split(Decimal.t(), [map()]) :: [category()]
  def split(amount, tags) do
    cents =
      amount |> Decimal.abs() |> Decimal.round(2) |> Decimal.mult(100) |> Decimal.to_integer()

    tags |> categories_for_tags() |> allocate(cents)
  end

  @doc """
  The part of one entity's amount that `filters` select, as `aggregate/2` counts it: the
  positive sum of the shares that match (all of them without filters), zero when none does.
  """
  @spec selected_amount(Decimal.t(), [map()], [tuple()]) :: Decimal.t()
  def selected_amount(amount, tags, filters) do
    amount
    |> split(tags)
    |> Enum.filter(&selected?(&1.key, filters))
    |> sum()
  end

  @doc """
  The percent of an entity's amount each of its project tags takes, by tag definition ID, with at
  most two decimal places and adding up to 100. Empty unless several projects share the entity.
  """
  @spec percentages([map()]) :: %{String.t() => Decimal.t()}
  def percentages(tags) do
    case project_tags(tags) do
      [_, _ | _] = projects ->
        projects
        |> Enum.map(&%{key: &1.tag_definition_id, weight: weight(&1)})
        # 100% to two decimal places, as cents of an amount.
        |> allocate(10_000)
        |> Map.new(&{&1.key, &1.amount})

      _one_or_none ->
        %{}
    end
  end

  @doc "Combines already allocated totals in one currency without reallocating or rerounding shares."
  @spec combine([totals()]) :: totals()
  def combine(totals) do
    build_totals(
      combined_categories(totals, :income_categories),
      combined_categories(totals, :expense_categories)
    )
  end

  defp normalize({amount, tags, side}), do: {amount, tags, side}
  defp normalize({amount, tags}), do: {amount, tags, nil}

  defp build_totals(income, expenses) do
    total_income = sum(income)
    total_expenses = expenses |> sum() |> Decimal.negate()

    %{
      total_income: total_income,
      total_expenses: total_expenses,
      net_profit: Decimal.add(total_income, total_expenses),
      income_categories: income,
      expense_categories: expenses
    }
  end

  defp combined_categories(totals, field) do
    totals
    |> Enum.flat_map(&Map.fetch!(&1, field))
    |> Enum.reduce(%{}, fn row, rows ->
      Map.update(rows, row.key, row, &%{&1 | amount: Decimal.add(&1.amount, row.amount)})
    end)
    |> category_list()
  end

  defp categories_for_tags(tags) do
    cond do
      Enum.any?(tags, &(&1.kind == :internal)) -> []
      Enum.any?(tags, &(&1.kind == :company)) -> [%{key: :company, name: nil, color: "#354E4E"}]
      Enum.any?(tags, &(&1.kind == :taxes)) -> [%{key: :taxes, name: nil, color: "#111827"}]
      true -> project_categories(tags)
    end
  end

  defp project_categories(tags) do
    case project_tags(tags) do
      [] -> [%{key: :unassigned, name: nil, color: "#94A3B8"}]
      projects -> Enum.map(projects, &project_category/1)
    end
  end

  defp project_tags(tags) do
    tags
    |> Enum.filter(&(&1.kind == :project))
    |> Enum.uniq_by(& &1.tag_definition_id)
    |> Enum.sort_by(& &1.tag_definition_id)
  end

  defp project_category(tag) do
    %{
      key: {if(tag.tag_definition.overhead, do: :function, else: :project), tag.tag_definition_id},
      name: tag.tag_definition.name,
      color: tag.tag_definition.color,
      weight: weight(tag)
    }
  end

  # An entity's tags have either all a weight or none.
  defp weight(tag), do: tag.weight || Decimal.new(1)

  defp allocate([], _cents), do: []

  defp allocate(categories, cents) do
    weights = Enum.map(categories, &Map.get(&1, :weight, Decimal.new(1)))
    total_weight = Enum.reduce(weights, &Decimal.add/2)

    shares =
      Enum.zip_with(categories, weights, fn category, weight ->
        product = Decimal.mult(cents, weight)

        {category, product |> Decimal.div_int(total_weight) |> Decimal.to_integer(), Decimal.rem(product, total_weight)}
      end)

    leftover = cents - (shares |> Enum.map(&elem(&1, 1)) |> Enum.sum())

    extra =
      shares
      |> Enum.with_index()
      |> Enum.sort_by(
        fn {{_category, _share, remainder}, _index} -> remainder end,
        {:desc, Decimal}
      )
      |> Enum.take(leftover)
      |> MapSet.new(&elem(&1, 1))

    shares
    |> Enum.with_index()
    |> Enum.map(fn {{category, share, _remainder}, index} ->
      share = share + if(MapSet.member?(extra, index), do: 1, else: 0)

      category
      |> Map.delete(:weight)
      |> Map.put(:amount, share |> Decimal.new() |> Decimal.div(100))
    end)
  end

  defp selected?(_key, []), do: true
  defp selected?(:company, filters), do: {:company} in filters
  defp selected?(:taxes, filters), do: {:taxes} in filters
  defp selected?({:project, id}, filters), do: {:project, id} in filters
  defp selected?({:function, _id}, filters), do: {:company} in filters
  defp selected?(:unassigned, _filters), do: false

  defp category_list(rows), do: rows |> Map.values() |> Enum.sort_by(& &1.key)
  defp sum(rows), do: Enum.reduce(rows, Decimal.new(0), &Decimal.add(&1.amount, &2))
end
