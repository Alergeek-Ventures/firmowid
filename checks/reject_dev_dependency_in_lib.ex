defmodule Checks.RejectDevDependencyInLib do
  @moduledoc """
  Rejects application code that names a module the production release does not have.

  A dependency that `mix.exs` declares with `only: :dev`, `only: :test` or
  `only: [:dev, :test]` is compiled in those environments, so tests pass, and is absent
  from the release: the first call in production raises `UndefinedFunctionError`. A
  dependency with `runtime: false` is there while the code compiles and is left out of the
  release in the same way.

  This check reports a module of such a dependency named in `lib/` outside of test files
  and Mix tasks. A dependency's modules are the top-level namespaces of
  `deps/<app>/lib` (or of its literal `path:`) and the Erlang modules of its `src`.
  `use` and `require` of a `runtime: false` dependency are not reported: its macros run
  while the code compiles, which is what it is declared for.

  Code that runs only where the module is loaded is not reported: the `do` branch of
  `if Code.ensure_loaded?(Module)` or `if function_exported?(Module, :function, 1)`, the
  right side of `and` or `&&` after such a test, the `true` clause of a `case` on it, the
  `{:module, _}` clause of `case Code.ensure_loaded(Module)` or `Code.ensure_compiled(Module)`,
  and what follows a `with` clause or a `match?/2` that matches one of them. The test covers
  the modules of the namespace it names, and no other branch.

  For an `only:` dependency the test may also stand in a module body or in a module
  attribute that holds nothing else anywhere in the file. For a `runtime: false`
  dependency it must stand inside a function: in a module body or an attribute it is
  true while the release is built, and the call fails in production.

  Not recognised as a test, so the code under it is reported: `Mix.env()` (the release
  has no Mix either), `Code.ensure_loaded!/1` and `Code.ensure_compiled!/1` (they raise
  in the release), a `cond` clause, and a `case` that the test is piped into.

  Not seen:

    * a dependency whose modules live in a namespace that a production dependency also
      uses (`Phoenix.LiveReloader` of `:phoenix_live_reload` beside `:phoenix`);
    * a dependency whose `only:`, `runtime:` or `path:` is computed
      (`runtime: Mix.env() == :dev`): what it evaluates to is unknown here, so it counts
      as present; a dependency with `in_umbrella: true` is not read at all.

  To accept one line, put the reason on a comment line of its own above this one:

      # credo:disable-for-next-line Checks.RejectDevDependencyInLib

  ## Example

      # mix.exs
      {:erlsom, "~> 1.5", only: [:dev, :test]}
      {:tidewave, "~> 0.2", only: :dev}

      # Bad
      :erlsom.compile_xsd_file(path)
      plug Tidewave

      # Good: the tool stays out of the release, the code runs only beside it
      if Code.ensure_loaded?(Tidewave) do
        plug Tidewave
      end

      # Good: production needs it, so every environment gets it
      {:erlsom, "~> 1.5"}
  """

  use Credo.Check,
    base_priority: :higher,
    category: :warning,
    param_defaults: [
      files: %{included: ["lib/**/*.ex"], excluded: ["lib/test/**/*.ex", "lib/mix/**/*.ex"]},
      mix_file: "mix.exs",
      deps_path: "deps"
    ],
    explanations: [
      check: @moduledoc,
      params: [
        mix_file: "The project file whose dependencies are read.",
        deps_path: "Where the dependencies' sources are, to learn which modules each defines."
      ]
    ]

  # These answer whether the module they are given is there, and raise nothing when it is not.
  @loaders [:ensure_loaded?, :ensure_loaded, :ensure_compiled]

  @definitions [:def, :defp, :defmacro, :defmacrop]

  # Reading every dependency's sources is the slow part, so it happens once, before
  # the files are checked in parallel.
  @doc false
  @impl true
  def run_on_all_source_files(_exec, [], _params), do: :ok

  def run_on_all_source_files(exec, source_files, params) do
    super(exec, source_files, Keyword.put(params, :restricted, restricted(params)))
  end

  @impl true
  def run(%SourceFile{} = source_file, params \\ []) do
    issue_meta = IssueMeta.for(source_file, params)
    aliases = aliases(source_file)

    context = %{
      restricted: Keyword.get_lazy(params, :restricted, fn -> restricted(params) end),
      aliases: aliases,
      tests: tests(source_file, aliases),
      loaded: [],
      in_function: false
    }

    source_file
    |> SourceFile.ast()
    |> walk([], context)
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.map(fn {line, written, module, dependency} ->
      format_issue(issue_meta,
        message: message(module, dependency),
        line_no: line,
        trigger: written
      )
    end)
  end

  defp message(module, {app, "runtime: false"}),
    do:
      "`#{module}` comes from `#{inspect(app)}`, which `mix.exs` declares `runtime: false`: it is there while " <>
        "the code compiles and missing from the production release. Remove `runtime: false` when " <>
        "production calls it. A tool that must stay out of production runs only under " <>
        "`if Code.ensure_loaded?(#{module})` inside a function; in a module body or a module attribute " <>
        "that test is true while the release is built."

  defp message(module, {app, declared}),
    do:
      "`#{module}` comes from `#{inspect(app)}`, which `mix.exs` declares `#{declared}`, so the production " <>
        "release does not have it. For a tool that must stay out of production, run this code only " <>
        "under `if Code.ensure_loaded?(#{module})`. When production needs it, declare the dependency for " <>
        "every environment."

  defp walk(ast, found, context) do
    {_ast, found} = Macro.prewalk(ast, found, &traverse(&1, &2, context))
    found
  end

  # Naming a module to ask whether it is there calls nothing in it.
  defp traverse({{:., _, [{:__aliases__, _, [:Code]}, loader]}, _, [_module | _]}, found, _context)
       when loader in @loaders, do: {nil, found}

  defp traverse({:function_exported?, _, [_module, _function, _arity]}, found, _context), do: {nil, found}

  # An alias only names the module; the code that uses the name is reported.
  defp traverse({:alias, _, _}, found, _context), do: {nil, found}

  # Macros of a `runtime: false` dependency run while the code compiles, which it is declared for.
  defp traverse({directive, meta, [{:__aliases__, _, parts} | options]} = ast, found, context)
       when directive in [:use, :require] do
    case dependency(parts, context) do
      {_expanded, {_app, "runtime: false"}} -> {{directive, meta, options}, found}
      _other -> {ast, found}
    end
  end

  # A test inside a function runs in the release; one outside it runs while the code compiles.
  defp traverse({definition, meta, [head, body]}, found, context) when definition in @definitions do
    {{definition, meta, [head, nil]}, walk(body, found, %{context | in_function: true})}
  end

  # Each guarded part is walked here, knowing what is loaded, and taken out of the tree
  # so that the walk that continues does not report it.
  defp traverse({:if, meta, [condition, [{:do, guarded} | other]]} = ast, found, context) do
    case loaded_when_true(condition, context) do
      [] -> {ast, found}
      loaded -> {{:if, meta, [condition, other]}, walk(guarded, found, load(context, loaded))}
    end
  end

  defp traverse({operator, meta, [left, right]} = ast, found, context) when operator in [:and, :&&] do
    case loaded_when_true(left, context) do
      [] -> {ast, found}
      loaded -> {{operator, meta, [left, nil]}, walk(right, found, load(context, loaded))}
    end
  end

  defp traverse({:case, meta, [subject, [do: clauses]]} = ast, found, context) when is_list(clauses) do
    case loaded_when_matched(subject, context) do
      nil ->
        {ast, found}

      {proof, loaded} ->
        {clauses, found} =
          Enum.map_reduce(clauses, found, &guarded_clause(&1, &2, proof, load(context, loaded)))

        {{:case, meta, [subject, [do: clauses]]}, found}
    end
  end

  defp traverse({:with, meta, arguments} = ast, found, context) when is_list(arguments) do
    case Enum.split(arguments, -1) do
      {clauses, [[{:do, guarded} | other]]} ->
        {found, context} = Enum.reduce(clauses, {found, context}, &with_clause/2)
        {{:with, meta, [other]}, walk(guarded, found, context)}

      _other ->
        {ast, found}
    end
  end

  # The pattern of a proven match names the module and calls nothing in it.
  defp traverse({:match?, _, [pattern, subject]} = ast, found, context) do
    if loaded_by_match(pattern, subject, context) == [], do: {ast, found}, else: {nil, found}
  end

  defp traverse({:__aliases__, meta, parts} = ast, found, context) do
    case dependency(parts, context) do
      {[namespace | _] = expanded, dependency} ->
        if loaded?(namespace, dependency, context),
          do: {ast, found},
          else: {ast, [finding(meta, ast, {:__aliases__, [], expanded}, dependency) | found]}

      nil ->
        {ast, found}
    end
  end

  defp traverse({{:., meta, [module, _function]}, _, _args} = ast, found, context) when is_atom(module) do
    case context.restricted.erlang do
      %{^module => dependency} ->
        if loaded?(module, dependency, context),
          do: {ast, found},
          else: {ast, [finding(meta, module, module, dependency) | found]}

      _available ->
        {ast, found}
    end
  end

  defp traverse(ast, found, _context), do: {ast, found}

  defp finding(meta, written, module, dependency),
    do: {meta[:line], Macro.to_string(written), Macro.to_string(module), dependency}

  defp dependency(parts, context) do
    with [namespace | _] = expanded when is_atom(namespace) <- expand(parts, context.aliases),
         %{^namespace => dependency} <- context.restricted.namespaces do
      {expanded, dependency}
    else
      _available -> nil
    end
  end

  # A `runtime: false` dependency is there while the code compiles, so for it only a
  # test that runs in the release shows anything.
  defp loaded?(name, {_app, "runtime: false"}, context), do: {name, :run} in context.loaded

  defp loaded?(name, _dependency, context), do: {name, :run} in context.loaded or {name, :compile} in context.loaded

  defp load(context, loaded) do
    time = if context.in_function, do: :run, else: :compile

    entries =
      Enum.map(loaded, fn
        {:compile, name} -> {name, :compile}
        name -> {name, time}
      end)

    %{context | loaded: entries ++ context.loaded}
  end

  defp guarded_clause({:->, meta, [[pattern], body]} = clause, found, proof, context) do
    if proves?(pattern, proof),
      do: {{:->, meta, [[nil], nil]}, walk(body, found, context)},
      else: {clause, found}
  end

  defp guarded_clause(clause, found, _proof, _context), do: {clause, found}

  # The clauses of a `with` run in order, so each is walked knowing what the ones before it show.
  defp with_clause({:<-, _, [pattern, subject]}, {found, context}) do
    found = walk(subject, found, context)

    case loaded_by_match(pattern, subject, context) do
      [] -> {walk(pattern, found, context), context}
      loaded -> {found, load(context, loaded)}
    end
  end

  defp with_clause(expression, {found, context}), do: {walk(expression, found, context), context}

  # The namespaces a condition shows to be loaded when it is true.
  defp loaded_when_true({operator, _, [left, right]}, context) when operator in [:and, :&&],
    do: loaded_when_true(left, context) ++ loaded_when_true(right, context)

  defp loaded_when_true({:match?, _, [pattern, subject]}, context), do: loaded_by_match(pattern, subject, context)

  defp loaded_when_true(condition, context) do
    case loaded_when_matched(condition, context) do
      {:boolean, loaded} -> loaded
      _other -> []
    end
  end

  defp loaded_by_match(pattern, subject, context) do
    case loaded_when_matched(subject, context) do
      {proof, loaded} -> if proves?(pattern, proof), do: loaded, else: []
      nil -> []
    end
  end

  # What a test of a module answers when the module is there: `true` or `{:module, Module}`.
  defp loaded_when_matched({{:., _, [{:__aliases__, _, [:Code]}, :ensure_loaded?]}, _, [module]}, context),
    do: named(:boolean, module, context)

  defp loaded_when_matched({:function_exported?, _, [module, _function, _arity]}, context),
    do: named(:boolean, module, context)

  defp loaded_when_matched({{:., _, [{:__aliases__, _, [:Code]}, loader]}, _, [module]}, context)
       when loader in [:ensure_loaded, :ensure_compiled], do: named(:module_tuple, module, context)

  defp loaded_when_matched({:@, _, [{name, _, arguments}]}, context) when not is_list(arguments) do
    case Map.get(context.tests, name, []) do
      [] -> nil
      loaded -> {:boolean, loaded}
    end
  end

  defp loaded_when_matched(_expression, _context), do: nil

  defp named(proof, {:__aliases__, _, parts}, context) do
    case expand(parts, context.aliases) do
      [namespace | _] when is_atom(namespace) -> {proof, [namespace]}
      _computed -> nil
    end
  end

  defp named(proof, module, _context) when is_atom(module), do: {proof, [module]}
  defp named(_proof, _module, _context), do: nil

  defp proves?(true, :boolean), do: true
  defp proves?({:module, _module}, :module_tuple), do: true
  defp proves?(_pattern, _proof), do: false

  # Module attributes that keep such a test: `@tidewave? Code.ensure_loaded?(Tidewave)`. The
  # attributes of a file are read together, so a name that is given anything else anywhere in
  # the file keeps no test. What an attribute holds was decided while the code compiled.
  defp tests(source_file, aliases) do
    source_file
    |> Credo.Code.prewalk(&collect_attribute/2, [])
    |> Enum.reverse()
    |> Enum.reduce(%{}, fn {name, value}, tests ->
      test =
        value
        |> loaded_when_true(%{aliases: aliases, tests: tests})
        |> Enum.map(&at_compile_time/1)

      Map.update(tests, name, test, fn earlier -> if earlier == test, do: test, else: [] end)
    end)
  end

  defp collect_attribute({:@, _, [{name, _, [value]}]} = ast, found) when is_atom(name),
    do: {ast, [{name, value} | found]}

  defp collect_attribute(ast, found), do: {ast, found}

  defp at_compile_time({:compile, _name} = loaded), do: loaded
  defp at_compile_time(name), do: {:compile, name}

  defp restricted(params) do
    mix_file = Params.get(params, :mix_file, __MODULE__)
    deps_path = Params.get(params, :deps_path, __MODULE__)
    dependencies = dependencies(mix_file)

    open_namespaces =
      for {app, nil, path} <- dependencies,
          namespace <- namespaces(path || Path.join(deps_path, Atom.to_string(app))),
          into: MapSet.new() do
        namespace
      end

    absent =
      for {app, declared, path} when declared != nil <- dependencies do
        directory = path || Path.join(deps_path, Atom.to_string(app))

        if path == nil and not File.dir?(directory) do
          raise "#{inspect(__MODULE__)} cannot learn the modules of #{inspect(app)}, which #{mix_file} declares " <>
                  "#{declared}: #{directory} does not exist. Run `mix deps.get`, or set the check's `deps_path`."
        end

        {{app, declared}, directory}
      end

    %{
      namespaces:
        for {dependency, directory} <- absent,
            namespace <- namespaces(directory),
            namespace not in open_namespaces,
            into: %{} do
          {namespace, dependency}
        end,
      erlang:
        for {dependency, directory} <- absent, module <- erlang_modules(directory), into: %{} do
          {module, dependency}
        end
    }
  end

  # Every dependency of the project file with how it is kept out of the release (or nil) and
  # its literal `path:` (or nil). The file is read as text and not evaluated; a file that
  # cannot be read or parsed raises, because an empty answer would pass every file.
  defp dependencies(mix_file) do
    {_ast, dependencies} =
      mix_file
      |> File.read!()
      |> Code.string_to_quoted!(file: mix_file)
      |> Macro.prewalk([], &collect_dependency/2)

    for {app, declared, path} <- dependencies do
      {app, declared, path && Path.expand(path, Path.dirname(mix_file))}
    end
  end

  defp collect_dependency({:{}, _, [app, _requirement, options]} = ast, found) when is_atom(app) and is_list(options),
    do: {ast, add_dependency(found, app, options)}

  defp collect_dependency({app, options} = ast, found) when is_atom(app) and is_list(options) and options != [] do
    if Keyword.keyword?(options) and
         Enum.any?(
           [:only, :git, :github, :path, :in_umbrella, :runtime],
           &Keyword.has_key?(options, &1)
         ),
       do: {ast, add_dependency(found, app, options)},
       else: {ast, found}
  end

  defp collect_dependency({app, requirement} = ast, found) when is_atom(app) and is_binary(requirement),
    do: {ast, [{app, nil, nil} | found]}

  defp collect_dependency(ast, found), do: {ast, found}

  # An umbrella sibling has no directory of its own to read, so it is left out.
  defp add_dependency(found, app, options) do
    if Keyword.get(options, :in_umbrella) == true,
      do: found,
      else: [{app, declared(options), literal_path(options)} | found]
  end

  defp literal_path(options) do
    case Keyword.get(options, :path) do
      path when is_binary(path) -> path
      _none_or_computed -> nil
    end
  end

  defp declared(options) do
    only = environments(Keyword.get(options, :only))

    cond do
      only != [] and :prod not in only -> "only: #{inspect(only)}"
      Keyword.get(options, :runtime) == false -> "runtime: false"
      true -> nil
    end
  end

  defp environments(environment) when is_atom(environment) and environment != nil, do: [environment]

  defp environments(environments) when is_list(environments),
    do: if(Enum.all?(environments, &is_atom/1), do: environments, else: [])

  # `only: ~w(dev test)a`
  defp environments({:sigil_w, _, [{:<<>>, _, [words]}, ~c"a"]}) when is_binary(words),
    do: words |> String.split() |> Enum.map(&String.to_atom/1)

  defp environments(_none_or_computed), do: []

  # The first part of every module the dependency defines, except the ones every project shares.
  defp namespaces(directory) do
    [directory, "lib", "**", "*.ex"]
    |> Path.join()
    |> Path.wildcard()
    |> Enum.flat_map(fn path ->
      ~r/^defmodule\s+([A-Z][A-Za-z0-9_]*)/m
      |> Regex.scan(File.read!(path), capture: :all_but_first)
      |> List.flatten()
    end)
    |> Enum.uniq()
    |> Enum.reject(&(&1 in ["Mix", "Inspect", "String", "Enumerable", "Collectable", "List", "Kernel"]))
    |> Enum.map(&String.to_atom/1)
  end

  defp erlang_modules(directory) do
    [directory, "src", "*.erl"]
    |> Path.join()
    |> Path.wildcard()
    |> Enum.map(&(&1 |> Path.basename(".erl") |> String.to_atom()))
  end

  # A call through an alias names the module by the alias's last part, or by its `as:` name.
  defp expand([first | rest] = parts, aliases) do
    case Map.fetch(aliases, first) do
      {:ok, full} -> full ++ rest
      :error -> parts
    end
  end

  defp aliases(source_file), do: Credo.Code.prewalk(source_file, &collect_alias/2, %{})

  defp collect_alias({:alias, _, [{:__aliases__, _, parts}]} = ast, aliases),
    do: {ast, Map.put(aliases, List.last(parts), parts)}

  defp collect_alias({:alias, _, [{:__aliases__, _, parts}, [as: {:__aliases__, _, [name]}]]} = ast, aliases),
    do: {ast, Map.put(aliases, name, parts)}

  defp collect_alias({:alias, _, [{{:., _, [{:__aliases__, _, base}, :{}]}, _, children}]} = ast, aliases) do
    grouped =
      for {:__aliases__, _, parts} <- children, into: %{}, do: {List.last(parts), base ++ parts}

    {ast, Map.merge(aliases, grouped)}
  end

  defp collect_alias(ast, aliases), do: {ast, aliases}
end
