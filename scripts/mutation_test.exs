# Changes the code that counts money in small ways, one at a time, and runs its tests after each
# change. A change that no test notices is a mistake that could reach production unnoticed.
#
#     elixir scripts/mutation_test.exs [report.md]
#
# The changed code is compiled in memory and the tests run in this VM, so a target's tests may use
# neither the database nor the application. The application is not even compiled: only the files a
# target names and the packages below, in the versions of mix.lock. The working tree is not changed.
#
# scripts/mutation_targets.exs lists the targets and what was decided about undetected changes. The
# script exits with 1 when a target detects less than its level there.

Mix.install([:decimal, :ex_money, :tz], lockfile: Path.expand("../mix.lock", __DIR__))

# As in config/config.exs: a test asks for today's date in Poland.
Calendar.put_time_zone_database(Tz.TimeZoneDatabase)

defmodule Mutations do
  @moduledoc "Lists the small changes that can be made to a source file."

  @swapped_calls %{
    add: :sub,
    sub: :add,
    mult: :div,
    div: :mult,
    min: :max,
    max: :min,
    after?: :before?,
    before?: :after?,
    any?: :all?,
    all?: :any?
  }
  @swapped_operators %{==: :!=, !=: :==, and: :or, or: :and}
  # compare(a, b) == :gt is a > b; its boundary change is a >= b, written as != :lt.
  @opposite %{gt: :lt, lt: :gt}
  @not_code [:moduledoc, :doc, :typedoc, :spec, :type, :typep, :opaque]
  @directives [:alias, :import, :require, :use]

  @doc """
  Returns the parsed source and its changes. A change has the line, a name that survives moving the
  code to another line, and the whole changed syntax tree.
  """
  def list(source) do
    {:ok, ast} =
      Code.string_to_quoted(source, literal_encoder: &{:ok, {:__block__, &2, [&1]}})

    lines = String.split(source, "\n")

    changes =
      ast
      |> changes(%{function: nil, line: 1})
      |> Enum.map(fn {at, before, now, changed} ->
        text = lines |> Enum.at(at.line - 1) |> String.trim()
        change = if now == "", do: "without #{before}", else: "#{before} => #{now}"
        %{line: at.line, name: "#{at.function}: #{text} [#{change}]", ast: plain(changed)}
      end)
      |> number_repeated()

    {plain(ast), changes}
  end

  # The same change can be possible twice in one line, or in two equal lines of a function.
  defp number_repeated(changes) do
    {changes, _seen} =
      Enum.map_reduce(changes, %{}, fn change, seen ->
        count = Map.get(seen, change.name, 0) + 1
        name = if count == 1, do: change.name, else: "#{change.name} ##{count}"
        {%{change | name: name}, Map.put(seen, change.name, count)}
      end)

    changes
  end

  # Undoes the literal encoder, which keeps the line of every literal but which macros do not expect.
  defp plain(ast) do
    Macro.prewalk(ast, fn
      {:__block__, _meta, [literal]} when not is_tuple(literal) or tuple_size(literal) == 2 ->
        literal

      node ->
        node
    end)
  end

  defp changes({:@, _meta, [{name, _, _}]}, _at) when name in @not_code, do: []
  defp changes({name, _meta, _args}, _at) when name in @directives, do: []

  defp changes({_form, meta, _args} = node, at) do
    at = %{at | line: meta[:line] || at.line, function: function(node) || at.function}

    own = for {before, now, changed} <- own(node), do: {at, before, now, changed}
    own ++ inner(node, at)
  end

  defp changes({left, right}, at) do
    # The left side of a pair is a key.
    for {at, before, now, changed} <- changes(right, at), do: {at, before, now, {left, changed}}
  end

  defp changes(list, at) when is_list(list) do
    for {item, index} <- Enum.with_index(list),
        {at, before, now, changed} <- changes(item, at),
        do: {at, before, now, List.replace_at(list, index, changed)}
  end

  defp changes(_literal, _at), do: []

  defp inner({form, meta, args}, at) when is_list(args) do
    in_form =
      if is_tuple(form),
        do:
          for(
            {at, before, now, changed} <- changes(form, at),
            do: {at, before, now, {changed, meta, args}}
          ),
        else: []

    in_form ++
      for {at, before, now, changed} <- changes(args, at),
          do: {at, before, now, {form, meta, changed}}
  end

  defp inner(_variable, _at), do: []

  defp function({kind, _, [head | _]}) when kind in [:def, :defp] do
    {name, _, args} = with {:when, _, [head, _guard]} <- head, do: head
    "#{name}/#{length(args || [])}"
  end

  defp function({:@, _, [{name, _, [_value]}]}), do: "@#{name}"
  defp function(_node), do: nil

  # {what stands there, what replaces it, the changed node}
  defp own({operator, meta, [left, {:__block__, literal, [order]}]})
       when operator in [:==, :!=] and is_map_key(@opposite, order) do
    other = @swapped_operators[operator]

    [
      {"#{operator} :#{order}", "#{other} :#{order}", {other, meta, [left, {:__block__, literal, [order]}]}},
      {"#{operator} :#{order}", "#{other} :#{@opposite[order]}",
       {other, meta, [left, {:__block__, literal, [@opposite[order]]}]}}
    ]
  end

  defp own({operator, meta, [_left, _right] = args}) when is_map_key(@swapped_operators, operator) do
    other = @swapped_operators[operator]
    [{operator, other, {other, meta, args}}]
  end

  defp own({:not, _meta, [negated]}), do: [{"not", "", negated}]

  defp own({:|>, _meta, [left, right]}), do: [{"|> #{code(right)}", "", left}]

  defp own({:if, meta, [{{:., _, _}, _, _} = condition | rest]}), do: negated_if(meta, condition, rest)

  defp own({:if, meta, [{name, _, args} = condition | rest]})
       when is_atom(name) and is_list(args) and name not in [:not, :==, :!=, :and, :or],
       do: negated_if(meta, condition, rest)

  defp own({{:., dot, [{:__aliases__, _, _} = module, name]}, meta, args}) when is_map_key(@swapped_calls, name) do
    other = @swapped_calls[name]
    [{name, other, {{:., dot, [module, other]}, meta, args}}]
  end

  defp own({:__block__, meta, [literal]}) do
    for {before, now, changed} <- literal(literal),
        do: {before, now, {:__block__, meta, [changed]}}
  end

  defp own(_node), do: []

  defp negated_if(meta, condition, rest),
    do: [{"if #{code(condition)}", "if not", {:if, meta, [{:not, meta, [condition]} | rest]}}]

  defp literal(integer) when is_integer(integer), do: [{integer, integer + 1, integer + 1}]
  defp literal(boolean) when is_boolean(boolean), do: [{boolean, not boolean, not boolean}]
  defp literal(:half_up), do: [{":half_up", ":down", :down}]

  # Amounts and rates are written as "9.76"; the change is one in the last place.
  defp literal(text) when is_binary(text) do
    if text =~ ~r/^\d+(\.\d+)?$/ do
      digits = String.replace(text, ".", "")
      places = text |> String.split(".") |> Enum.at(1, "") |> String.length()

      changed =
        Decimal.to_string(%Decimal{coef: String.to_integer(digits) + 1, exp: -places}, :normal)

      [{inspect(text), inspect(changed), changed}]
    else
      []
    end
  end

  defp literal([_ | _] = list) do
    if Enum.all?(list, &match?({:__block__, _, [item]} when is_atom(item), &1)) do
      for {{_, _, [item]}, index} <- Enum.with_index(list),
          do: {inspect(item), "", List.delete_at(list, index)}
    else
      []
    end
  end

  defp literal(_other), do: []

  defp code(ast), do: ast |> plain() |> Macro.to_string() |> String.replace(~r/\s+/, " ")
end

defmodule MutationTest do
  @moduledoc "Runs the tests of each target against every change of its files and writes the report."

  @root Path.expand("..", __DIR__)

  @doc "Measures every target and returns whether each still detects as much as its level says."
  def run(report_path) do
    # A test that compares with a golden file must never rewrite it.
    System.delete_env("UPDATE_GOLDEN")
    Code.compiler_options(ignore_module_conflict: true)
    ExUnit.start(autorun: false, formatters: [], max_failures: 1, seed: 0)

    {targets, _binding} = Code.eval_file(path("scripts/mutation_targets.exs"))
    results = Enum.map(targets, &measure/1)
    report = Enum.map_join(results, "\n", &report/1)

    IO.puts(report)
    if report_path, do: File.write!(report_path, report)
    Enum.all?(results, &(&1.score >= &1.target.level))
  end

  defp measure(target) do
    Enum.each(target.support ++ target.files, &Code.require_file(path(&1)))

    tests =
      for file <- target.tests,
          {module, _binary} <- Code.require_file(path(file)),
          function_exported?(module, :__ex_unit__, 1),
          do: module

    %{total: total} = passing!(target, tests)

    changes = Enum.flat_map(target.files, &try_changes(&1, tests))
    passing!(target, tests)

    names = MapSet.new(changes, & &1.name)
    {invalid, valid} = Enum.split_with(changes, &(&1.outcome == :invalid))
    without_effect = Enum.flat_map(target.no_effect, fn {_reason, names} -> names end)
    {harmless, counted} = Enum.split_with(valid, &(&1.name in without_effect))
    undetected = Enum.filter(counted, &(&1.outcome == :undetected))
    detected = length(counted) - length(undetected)

    %{
      target: target,
      tests: total,
      counted: length(counted),
      detected: detected,
      score: Float.round(100 * detected / length(counted), 1),
      undetected: undetected,
      # A test that notices a change proves that it has an effect after all.
      disproved: Enum.filter(harmless, &(&1.outcome == :detected)),
      harmless: length(harmless),
      invalid: length(invalid),
      gone: Enum.reject(without_effect ++ target.known_gaps, &(&1 in names))
    }
  end

  # Without this a target whose tests fail anyway, or do not run at all, would look fully protected.
  defp passing!(target, tests) do
    case ExUnit.run(tests) do
      %{total: total, failures: 0} = stats when total > 0 ->
        stats

      stats ->
        raise "the tests of #{target.name} do not pass on the unchanged code: #{inspect(stats)}"
    end
  end

  defp try_changes(file, tests) do
    {original, changes} = file |> path() |> File.read!() |> Mutations.list()

    results =
      for change <- changes do
        outcome =
          case compile(change.ast, file) do
            :ok -> if ExUnit.run(tests).failures > 0, do: :detected, else: :undetected
            :error -> :invalid
          end

        change |> Map.delete(:ast) |> Map.merge(%{file: file, outcome: outcome})
      end

    :ok = compile(original, file)
    results
  end

  # The compiler's opinion of changed code, such as a clause that can never match, is of no interest.
  defp compile(ast, file) do
    {result, _diagnostics} =
      Code.with_diagnostics(fn ->
        try do
          Code.compile_quoted(ast, path(file))
          :ok
        rescue
          CompileError -> :error
        end
      end)

    result
  end

  defp report(result) do
    %{target: target} = result
    {known, new} = Enum.split_with(result.undetected, &(&1.name in target.known_gaps))

    verdict =
      if result.score < target.level,
        do: "**Below the level of #{target.level}%.** The tests protect this code less than they did.",
        else: "The level is #{target.level}%."

    """
    ## #{target.name}: the tests detect #{result.score}% of the changes

    #{verdict}

    #{result.tests} tests noticed #{result.detected} of #{result.counted} small changes made to #{Enum.join(target.files, " and ")}, one at a time.
    Not counted: #{result.harmless} changes that cannot alter the result (no_effect in scripts/mutation_targets.exs says why) and #{result.invalid} that do not compile.
    #{section("Undetected and new", "Nobody has looked at these yet: a test was weakened, or new code has no test.", new)}\
    #{section("Undetected before", "Known gaps in the tests.", known)}\
    #{section("Listed as without effect, but a test noticed them", "Remove them from no_effect.", result.disproved)}\
    #{gone(result.gone)}
    """
  end

  defp section(_title, _explanation, []), do: ""

  defp section(title, explanation, changes) do
    rows = Enum.map_join(changes, "\n", &"#{&1.file}:#{&1.line} #{&1.name}")
    "\n### #{title} (#{length(changes)})\n\n#{explanation}\n\n~~~text\n#{rows}\n~~~\n"
  end

  defp gone([]), do: ""

  defp gone(names) do
    "\n### Listed, but no longer in the code (#{length(names)})\n\n" <>
      "Remove them from scripts/mutation_targets.exs.\n\n~~~text\n#{Enum.join(names, "\n")}\n~~~\n"
  end

  defp path(file), do: Path.join(@root, file)
end

if !MutationTest.run(List.first(System.argv())), do: System.halt(1)
