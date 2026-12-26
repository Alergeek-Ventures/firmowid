defmodule Firmowid.Analysis.Services.CounterpartyCategories do
  @moduledoc """
  Confirms and withdraws the owner's category for a counterparty under every name the analysis
  joins into it, so one decision covers all its entries.
  """

  alias Ash.Error.Action.InvalidArgument
  alias Firmowid.Analysis
  alias Firmowid.Analysis.CategoryReview
  alias Firmowid.Analysis.CounterpartyCategory
  alias Firmowid.Analysis.IndustryTemplate
  alias Firmowid.Invoicing
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  @type item :: %{
          required(:side) => IndustryTemplate.side(),
          required(:counterparty_name) => String.t(),
          optional(:category) => IndustryTemplate.category()
        }
  @type counterparty :: %{
          item: item(),
          names: [String.t()],
          groups: [map()],
          rules: [CounterpartyCategory.t()]
        }

  @doc """
  Finds the counterparties of the current and the previous year's entries by any of their names,
  each with its review groups, the largest first, and the rules that decide them. One known only
  from its rules has no groups. A counterparty named twice is refused, since the two may disagree.
  """
  @spec find_all([item()], Scope.t()) ::
          {:ok, [counterparty()]} | {:error, {:not_found | :repeated, String.t()}}
  def find_all(items, scope) do
    groups = review_groups(scope)
    rules = CounterpartyCategory.list!(scope: scope)
    counterparties = Enum.map(items, &find(&1, groups, rules))
    missing = Enum.find(counterparties, &(&1.groups == [] and &1.rules == []))
    repeated = counterparties -- Enum.uniq_by(counterparties, &{&1.item.side, key(hd(&1.names))})

    cond do
      missing -> {:error, {:not_found, missing.item.counterparty_name}}
      repeated != [] -> {:error, {:repeated, hd(repeated).item.counterparty_name}}
      true -> {:ok, counterparties}
    end
  end

  defp review_groups(scope) do
    [first, last] = years()

    first
    |> Date.new!(1, 1)
    |> Date.range(Date.new!(last, 12, 31))
    |> Analysis.get_category_review(scope)
    |> Map.fetch!(:groups)
  end

  defp find(%{side: side, counterparty_name: name} = item, groups, rules) do
    key = key(name)

    groups =
      Enum.filter(groups, fn group ->
        group.side == side and Enum.any?(group.names || [], &(key(&1) == key))
      end)

    names = if groups == [], do: [name], else: hd(groups).names
    %{item: item, names: names, groups: groups, rules: for_names(rules, side, names)}
  end

  @doc """
  What the analysis suggests for the counterparty's entries without its rules; `nil` stands for
  entries it has no suggestion for.
  """
  @spec suggestions(counterparty()) :: [IndustryTemplate.category() | nil]
  def suggestions(%{groups: groups}) do
    groups
    |> Enum.flat_map(& &1.entries)
    |> CategoryReview.resolve([])
    |> Enum.map(fn {_entry, _key, {category, _source}} -> category end)
    |> Enum.uniq()
  end

  @doc "The owner's rules for the names, whichever key format they were stored under."
  @spec rules(IndustryTemplate.side(), [String.t()], Scope.t()) :: [CounterpartyCategory.t()]
  def rules(side, names, scope), do: [scope: scope] |> CounterpartyCategory.list!() |> for_names(side, names)

  defp for_names(rules, side, names) do
    keys = MapSet.new(names, &key/1)
    Enum.filter(rules, &(&1.side == side and key(&1.counterparty_name) in keys))
  end

  @doc "Confirms the category each item names, for all of its counterparty's names."
  @spec confirm_all([item()], Scope.t()) :: :ok | {:error, term()}
  def confirm_all(items, scope) do
    with {:ok, counterparties} <- found(items, scope) do
      each(counterparties, fn %{item: item, names: names, groups: groups} ->
        # The suggestion the owner decides on is the one of the most money, as on the dashboard.
        group =
          List.first(groups) || %{side: item.side, names: names, suggestion: nil, source: nil}

        confirm(group, item.category, scope)
      end)
    end
  end

  @doc "Withdraws the confirmed category of each counterparty; one without a category stays as it is."
  @spec forget_all([item()], Scope.t()) :: :ok | {:error, term()}
  def forget_all(items, scope) do
    with {:ok, counterparties} <- found(items, scope),
         do: each(counterparties, &forget(&1.rules, scope))
  end

  @doc """
  Writes the category for each of the group's names, so a period showing only one applies it too.
  A corrected suggestion teaches the classifier, so its other suggestions for `years` are refreshed.
  """
  @spec confirm(map(), IndustryTemplate.category(), [integer()], Scope.t()) ::
          :ok | {:error, term()}
  def confirm(group, category, years \\ years(), scope) do
    result =
      each(group.names, fn name ->
        CounterpartyCategory.confirm(
          %{
            side: group.side,
            counterparty_key: key(name),
            counterparty_name: name,
            category: category,
            suggested_category: group.suggestion,
            suggestion_source: group.source
          },
          scope: scope
        )
      end)

    if category != group.suggestion, do: refresh_suggestions(years, scope)
    result
  end

  @doc """
  Confirms one category per side for the names two counterparties about to be merged go by on their
  invoices: that of the counterparty that stays or, without one, that of the duplicate. The analysis
  joins the names once the invoices share a counterparty, and a period may show only one of them.
  """
  @spec merge(Ash.UUID.t(), Ash.UUID.t(), Scope.t()) :: :ok | {:error, term()}
  def merge(kept_id, duplicate_id, scope) do
    rules = CounterpartyCategory.list!(scope: scope)
    groups = if rules == [], do: [], else: review_groups(scope)

    each([:income, :expenses], fn side ->
      kept_names = invoice_names(side, kept_id, scope)
      duplicate_names = invoice_names(side, duplicate_id, scope)

      rule =
        deciding_rule(rules, groups, side, kept_names) ||
          deciding_rule(rules, groups, side, duplicate_names)

      if rule do
        each(Enum.uniq_by(kept_names ++ duplicate_names, &key/1), &confirm_like(rule, &1, scope))
      end
    end)
  end

  # What the analysis shows comes first: its rule may be stored only under the name of a transfer
  # joined with these. Entries of earlier years are decided by the names' own rules.
  defp deciding_rule(rules, groups, side, names) do
    keys = MapSet.new(names, &key/1)
    named = for_names(rules, side, names)

    shown =
      Enum.find(groups, fn group ->
        group.side == side and group.status == :confirmed and
          Enum.any?(group.names || [], &(key(&1) in keys))
      end)

    if shown do
      unnamed = %{
        side: side,
        category: shown.category,
        suggested_category: nil,
        suggestion_source: nil
      }

      Enum.find(named, unnamed, &(&1.category == shown.category))
    else
      latest(named)
    end
  end

  defp latest(rules), do: Enum.max_by(rules, & &1.updated_at, DateTime, fn -> nil end)

  defp confirm_like(rule, name, scope) do
    rule
    |> Map.take([:side, :category, :suggested_category, :suggestion_source])
    |> Map.merge(%{counterparty_key: key(name), counterparty_name: name})
    |> CounterpartyCategory.confirm(scope: scope)
  end

  defp invoice_names(:income, counterparty_id, scope) do
    %{submission: :confirmed}
    |> Invoicing.list_sales_invoices!(
      query: [filter: [effective_counterparty_id: counterparty_id]],
      load: [:effective_buyer_display_name_label],
      scope: scope
    )
    |> names(& &1.effective_buyer_display_name_label)
  end

  defp invoice_names(:expenses, counterparty_id, scope) do
    %{merge_corrections: true}
    |> Invoicing.list_cost_invoices!(
      query: [filter: [counterparty_id: counterparty_id]],
      load: [:effective_seller_display_name],
      scope: scope
    )
    |> names(& &1.effective_seller_display_name)
  end

  defp names(invoices, name), do: invoices |> Enum.map(name) |> Enum.reject(&is_nil/1) |> Enum.uniq()

  # The classifier learned from a corrected suggestion, so it relearns without it.
  defp forget(rules, scope) do
    result = each(rules, &CounterpartyCategory.forget(&1, scope: scope))

    if Enum.any?(rules, &(&1.category != &1.suggested_category)),
      do: refresh_suggestions(years(), scope)

    result
  end

  @doc "Queues the classifier for the years after the owner's rules changed."
  @spec refresh_suggestions([integer()], Scope.t()) :: :ok
  def refresh_suggestions(years, scope), do: Enum.each(years, &Analysis.classify_categories_later(&1, true, scope))

  defp found(items, scope) do
    with {:error, {reason, name}} <- find_all(items, scope) do
      message =
        case reason do
          :not_found -> "has no entries in the analysis this year or last: %{name}"
          :repeated -> "is listed more than once: %{name}"
        end

      {:error, InvalidArgument.exception(field: :counterparty_name, message: message, vars: [name: name])}
    end
  end

  # The years the hourly classifier keeps up to date.
  defp years do
    year = LocalDate.today().year
    [year - 1, year]
  end

  defp key(name), do: CategoryReview.key(name)

  defp each(items, fun) do
    Enum.reduce_while(items, :ok, fn item, :ok ->
      case fun.(item) do
        {:error, _reason} = error -> {:halt, error}
        _done -> {:cont, :ok}
      end
    end)
  end
end
