defmodule Checks.CompareDatesByCalendar do
  @moduledoc """
  Requires dates and times to be ordered by the calendar, not by the shape of their structs.

  The default order of `Enum.sort/1`, `Enum.sort_by/2`, `Enum.min/1`, `Enum.max/1` and their
  `_by` forms, like `<` and `>`, compares structs field by field in alphabetical order
  of the field names. For a `Date` that is the day before the month before the year, so
  `~D[2026-01-31]` sorts after `~D[2026-02-01]`.

  This check reports:

    * `Enum.sort`, `Enum.min`, `Enum.max` and `Enum.min_max` on a collection of dates or
      times, and `Enum.sort_by`, `Enum.min_by`, `Enum.max_by` and `Enum.min_max_by` whose
      key is a date or time, when the call passes no sorter, or one that orders by shape
      as well: `:asc`, `:desc`, an `if` between the two, `&>=/2`, `&Kernel.>=/2`,
      `&(&1 < &2)`, or a `fn` of two arguments whose body is one such comparison with no
      call in it;
    * the same `_by` functions whose key is a tuple or list holding a date or time. No
      built-in comparing module can order such a key (`Date.compare/2` takes no tuple),
      so turn the date into a value that orders itself (`Date.to_gregorian_days/1`,
      `DateTime.to_unix/2`, `Date.to_iso8601/1`), or pass a function of two arguments or
      a module of your own whose `compare/2` takes the key.

  A sorter the check cannot read in the call (a variable, a function call,
  `{direction, Date}`) is trusted. That misses a variable that holds only `:asc` or `:desc`:
  `Enum.sort_by(rows, & &1.date, direction)` orders by shape and is not reported.

  ## What counts as a date

  Only the name decides: a variable, field, map key or assign whose name is `date`, `time`,
  `datetime`, `timestamp`, `deadline`, `since` or `until`, or ends in one of them after `_`
  (`due_date`, `valid_until`), or ends in `_at` or `_on` after a letter (`inserted_at`,
  `paid_on`). A collection is a variable named `dates`, `times`, `datetimes`, `timestamps` or
  `deadlines`, alone or after `_` (`start_times`), an `Enum.map/2` to such a field, or a list
  holding one.

  Not seen: a date under another name (`published`, `month`); a key read with `elem/2`,
  built in a named function (`&sort_key/1`) or in a `fn` with several clauses; a collection
  that goes through `Enum.reject/2`, `Enum.filter/2` or `Enum.uniq/1` after its `Enum.map/2`;
  a list of calls that return dates (`[now, DateTime.shift(now, day: 1)]`). Templates are
  read only as `~H` in `.ex` files; `.html.heex` files are not read.

  ## When the name holds a number or a string

  `expires_at` may hold Unix seconds, and `DateTime.compare/2` raises on them. Do not
  add a module then: disable the check for the line. The reason goes on a comment line
  of its own, because Credo reads everything after the check's name as part of the name:

      # Unix seconds from the token, not a DateTime.
      # credo:disable-for-next-line Checks.CompareDatesByCalendar
      Enum.max_by(sessions, & &1.expires_at)

  Credo does not read comments inside `~H`. There, move the expression into a function,
  or put `# credo:disable-for-lines:N Checks.CompareDatesByCalendar` above the line of the
  sigil, with `N` reaching the expression's line.

  ## Example

      # Bad
      Enum.sort_by(sessions, & &1.start_datetime)
      Enum.max(dates)
      Enum.sort(dates, &>=/2)
      Enum.sort_by(expenses, &{&1.inserted_at, &1.id})

      # Good
      Enum.sort_by(sessions, & &1.start_datetime, DateTime)
      Enum.max(dates, Date)
      Enum.sort(dates, {:desc, Date})
      Enum.sort_by(expenses, &{DateTime.to_unix(&1.inserted_at, :microsecond), &1.id})
  """

  use Credo.Check,
    base_priority: :higher,
    category: :warning,
    param_defaults: [files: %{included: ["lib/**/*.ex"], excluded: ["lib/test/**/*.ex"]}],
    explanations: [check: @moduledoc]

  @collection_functions [:sort, :min, :max, :min_max]
  @keyed_functions [:sort_by, :min_by, :max_by, :min_max_by]

  # On structs these compare field by field, like the default order.
  @structural_operators [:<, :>, :<=, :>=]
  @calendar_modules [[:Date], [:Time], [:DateTime], [:NaiveDateTime]]

  @name ~r/((^|_)(date|datetime|timestamp|deadline|time|since|until)|[a-z]_(at|on))$/
  @plural_name ~r/(^|_)(dates|datetimes|timestamps|deadlines|times)$/

  @impl true
  def run(%SourceFile{} = source_file, params \\ []) do
    issue_meta = IssueMeta.for(source_file, params)
    found = Credo.Code.prewalk(source_file, &traverse/2, [])

    source_file
    |> Checks.HeexExpressions.all()
    |> Enum.reduce(found, fn expression, found ->
      {_ast, found} = Macro.prewalk(expression, found, &traverse/2)
      found
    end)
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.map(fn {line, trigger, message} ->
      format_issue(issue_meta, message: message, line_no: line, trigger: trigger)
    end)
  end

  defp traverse({:|>, _, [subject, {{:., _, [{:__aliases__, _, [:Enum]}, function]}, meta, args}]} = ast, found)
       when is_list(args) do
    {ast, enum_call(function, [subject | args], meta, found)}
  end

  defp traverse({{:., _, [{:__aliases__, _, [:Enum]}, function]}, meta, args} = ast, found) when is_list(args) do
    {ast, enum_call(function, args, meta, found)}
  end

  defp traverse(ast, found), do: {ast, found}

  defp enum_call(function, [subject | rest], meta, found) when function in @collection_functions do
    if date_collection?(subject),
      do: report(sorter(rest), :collection, function, meta, found),
      else: found
  end

  defp enum_call(function, [_subject, key | rest], meta, found) when function in @keyed_functions do
    case key_kind(key) do
      nil -> found
      kind -> report(sorter(rest), kind, function, meta, found)
    end
  end

  defp enum_call(_function, _args, _meta, found), do: found

  defp report(:none, kind, function, meta, found), do: [finding(kind, function, meta) | found]

  defp report(:structural, kind, function, meta, found), do: [finding(kind, function, meta) | found]

  # A calendar module compares two dates, not two tuples that hold them.
  defp report({:module, module}, :composite, function, meta, found) when module in @calendar_modules,
    do: [finding(:composite, function, meta) | found]

  defp report(_sorter, _kind, _function, _meta, found), do: found

  defp finding(kind, function, meta), do: {meta[:line], "Enum.#{function}", message(kind, function)}

  # What orders the values, from the arguments after the collection or the key: nothing
  # written (`:none`), the struct's shape (`:structural`), a module, a function, or
  # something the call does not show (`:unknown`).
  defp sorter(rest) do
    kinds = Enum.map(rest, &sorter_kind/1)

    Enum.find(kinds, &match?({:module, _module}, &1)) ||
      Enum.find([:function, :structural, :unknown], :none, &(&1 in kinds))
  end

  defp sorter_kind({:__aliases__, _, module}), do: {:module, module}

  defp sorter_kind({direction, {:__aliases__, _, module}}) when direction in [:asc, :desc], do: {:module, module}

  defp sorter_kind(direction) when direction in [:asc, :desc], do: :none

  defp sorter_kind({:&, _, [{:/, _, [{operator, _, context}, 2]}]})
       when operator in @structural_operators and is_atom(context), do: :structural

  defp sorter_kind({:&, _, [{:/, _, [{{:., _, [{:__aliases__, _, [:Kernel]}, operator]}, _, []}, 2]}]})
       when operator in @structural_operators, do: :structural

  defp sorter_kind({:&, _, [{:/, _, [_function, 2]}]}), do: :function
  defp sorter_kind({:&, _, [{:/, _, [_function, _arity]}]}), do: :none

  defp sorter_kind({:&, _, [{operator, _, [{:&, _, [first]}, {:&, _, [second]}]}]})
       when operator in @structural_operators and first in [1, 2] and second in [1, 2], do: :structural

  defp sorter_kind({:&, _, [body]}), do: if(captures(body) == 2, do: :function, else: :none)

  # A body that is one comparison of plain values, whatever their order or grouping in tuples.
  defp sorter_kind({:fn, _, [{:->, _, [[_, _], {operator, _, [left, right]}]}]}) when operator in @structural_operators do
    if plain?(left) and plain?(right), do: :structural, else: :function
  end

  defp sorter_kind({:fn, _, [{:->, _, [[_, _] | _]} | _]}), do: :function

  # The fallback for an empty collection, `fn -> nil end`, orders nothing.
  defp sorter_kind({:fn, _, _}), do: :none

  # A direction chosen in the call is still only a direction.
  defp sorter_kind({:if, _, [_condition, branches]}) when is_list(branches) do
    if Keyword.keyword?(branches) and Enum.all?(Keyword.values(branches), &(&1 in [:asc, :desc])),
      do: :none,
      else: :unknown
  end

  defp sorter_kind(_computed), do: :unknown

  # Variables, literals and tuples or lists of them: nothing that could turn a date into a value.
  defp plain?({:{}, _, elements}), do: plain?(elements)
  defp plain?({_name, _, arguments}) when is_list(arguments), do: false
  defp plain?({left, right}), do: plain?(left) and plain?(right)
  defp plain?(elements) when is_list(elements), do: Enum.all?(elements, &plain?/1)
  defp plain?(_variable_or_literal), do: true

  defp captures(ast) do
    {_ast, highest} =
      Macro.prewalk(ast, 0, fn
        {:&, _, [index]} = node, highest when is_integer(index) -> {node, max(highest, index)}
        node, highest -> {node, highest}
      end)

    highest
  end

  defp key_kind({:&, _, [body]}), do: value_kind(body)
  defp key_kind({:fn, _, [{:->, _, [[_argument], body]}]}), do: value_kind(last_expression(body))
  defp key_kind(_key), do: nil

  defp last_expression({:__block__, _, expressions}) when expressions != [], do: List.last(expressions)

  defp last_expression(expression), do: expression

  # A key computed in branches is what any branch returns.
  defp value_kind({branching, _, args}) when branching in [:case, :if, :cond, :with] and is_list(args) do
    args
    |> List.last()
    |> branch_results()
    |> Enum.map(&value_kind(last_expression(&1)))
    |> Enum.find(&(&1 != nil))
  end

  defp value_kind({left, right}), do: composite_kind([left, right])
  defp value_kind({:{}, _, elements}), do: composite_kind(elements)
  defp value_kind(elements) when is_list(elements), do: composite_kind(elements)
  defp value_kind(value), do: if(date_like?(value), do: :date)

  defp branch_results(blocks) when is_list(blocks) do
    Enum.flat_map(blocks, fn
      {_do_or_else, clauses} when is_list(clauses) ->
        for {:->, _, [_pattern, body]} <- clauses, do: body

      {_do_or_else, body} ->
        [body]

      _other ->
        []
    end)
  end

  defp branch_results(_other), do: []

  defp composite_kind(elements) do
    if Enum.any?(elements, &(value_kind(&1) in [:date, :composite])), do: :composite
  end

  defp date_collection?({name, _, context}) when is_atom(name) and is_atom(context),
    do: Regex.match?(@plural_name, Atom.to_string(name))

  defp date_collection?({:|>, _, [_subject, {{:., _, [{:__aliases__, _, [:Enum]}, :map]}, _, [key]}]}),
    do: key_kind(key) == :date

  defp date_collection?({{:., _, [{:__aliases__, _, [:Enum]}, :map]}, _, [_subject, key]}), do: key_kind(key) == :date

  defp date_collection?(elements) when is_list(elements) and elements != [], do: Enum.any?(elements, &date_like?/1)

  defp date_collection?(_subject), do: false

  # `record.due_date`, `&1.due_date`, `due_date`, `record[:due_date]`, `Map.get(record, :due_date)`,
  # and either side of `||`.
  defp date_like?({{:., _, [Access, :get]}, _, [_container, key]}) when is_atom(key), do: date_name?(key)

  defp date_like?({{:., _, [{:__aliases__, _, [:Map]}, function]}, _, [_map, key | _]})
       when function in [:get, :fetch!] and is_atom(key), do: date_name?(key)

  defp date_like?({{:., _, [receiver, field]}, _, []}) when is_atom(field) and not is_atom(receiver),
    do: not match?({:__aliases__, _, _}, receiver) and date_name?(field)

  # An assign in a template: `@due_date`.
  defp date_like?({:@, _, [{name, _, context}]}) when is_atom(name) and is_atom(context), do: date_name?(name)

  defp date_like?({:||, _, [left, right]}), do: date_like?(left) or date_like?(right)

  defp date_like?({name, _, context}) when is_atom(name) and is_atom(context), do: date_name?(name)

  defp date_like?(_value), do: false

  defp date_name?(name), do: Regex.match?(@name, Atom.to_string(name))

  @not_a_date "When the value is a number or a string, add no module: disable this check for the line, " <>
                "with what the value is on a comment line of its own above."

  defp message(:collection, function),
    do:
      "`Enum.#{function}` orders these dates or times by the shape of their structs (the day before the " <>
        "year). Pass the comparing module, such as `Enum.#{function}(dates, Date)`; `:desc` becomes " <>
        "`{:desc, Date}`, and so does a sorter built from `<`, `>`, `<=` or `>=`. " <> @not_a_date

  defp message(:date, function),
    do:
      "`Enum.#{function}` orders a date or time key by the shape of its struct (the day before the year). " <>
        "Pass the comparing module, such as `Enum.#{function}(list, & &1.date, Date)`; `:desc` becomes " <>
        "`{:desc, Date}`, and so does a sorter built from `<`, `>`, `<=` or `>=`. " <> @not_a_date

  defp message(:composite, function),
    do:
      "The key of `Enum.#{function}` holds a date or time inside a tuple or list, which is ordered by the " <>
        "shape of its struct, and no built-in comparing module can order such a key. Turn the date into a " <>
        "value that orders itself, such as `Date.to_gregorian_days/1` or `DateTime.to_unix/2`, or pass a " <>
        "function of two arguments that compares the keys. " <> @not_a_date
end
