defmodule Checks.RejectBareUserActor do
  @moduledoc """
  Rejects a `%User{}` built by hand without saying which member it works as.

  Policies read the actor's role from `user.member` (`Firmowid.Checks.ActorRole`). A user
  built from an id, as a background job does from its arguments, has no member loaded,
  so a role check on it raises. This check reports a user that is built (not matched)
  without a `member` key: a `%User{...}` literal, and `struct(User, ...)` or
  `struct!(User, ...)` whose fields are written in the call.

  Load the member, or state that the user acts without one. The check does not follow
  variables, so build the user in the call to `Core.load_member/2` or pipe it in.

  Not reported: a user given straight to one of the `wrappers`, as its first argument or
  from the left of its pipe, and fields the call does not show (`struct(User, attrs)`).

  To accept one line, put the reason on a comment line of its own above this one:

      # credo:disable-for-next-line Checks.RejectBareUserActor

  ## Example

      # Bad
      scope = %Scope{actor: %User{id: args["user_id"]}, tenant: tenant}

      # Good: the user works as its member in the tenant
      actor = Core.load_member(%User{id: args["user_id"]}, tenant)
      actor = %User{id: args["user_id"]} |> Core.load_member(tenant)

      # Good: the user deliberately holds no role
      actor = %User{id: user_id, member: nil}
  """

  use Credo.Check,
    base_priority: :higher,
    category: :warning,
    param_defaults: [
      files: %{included: ["lib/**/*.ex"], excluded: ["lib/test/**/*.ex"]},
      user_module: [:Core, :User],
      wrappers: [:load_member, :user_to_subject]
    ],
    explanations: [
      check: @moduledoc,
      params: [
        user_module: "The last parts of the user struct's module name.",
        wrappers: "Functions that take a user built from an id and do not use it as an actor."
      ]
    ]

  @definitions [:def, :defp, :defmacro, :defmacrop]

  # Attributes that describe code and build no value at run time.
  @descriptions [
    :spec,
    :type,
    :typep,
    :opaque,
    :callback,
    :macrocallback,
    :doc,
    :moduledoc,
    :typedoc
  ]

  @impl true
  def run(%SourceFile{} = source_file, params \\ []) do
    issue_meta = IssueMeta.for(source_file, params)

    context = %{
      module: Params.get(params, :user_module, __MODULE__),
      wrappers: Params.get(params, :wrappers, __MODULE__),
      aliases: aliases(source_file)
    }

    source_file
    |> Credo.Code.prewalk(&traverse(&1, &2, context), [])
    |> Enum.reverse()
    |> Enum.map(fn {line, trigger} ->
      format_issue(issue_meta,
        message:
          "A user built by hand has no member, so role policies cannot read its role. Give it straight to " <>
            "`Core.load_member/2` (as an argument or through `|>`) before using it as an actor, or write " <>
            "`member: nil` when it must hold no role.",
        line_no: line,
        trigger: trigger
      )
    end)
  end

  # Patterns match users; only the values on the other side can build one.
  # The walk continues into the children of what a clause returns, so the value is
  # wrapped in a block to be visited itself.
  defp traverse({definition, _, [_head, body]}, found, _context) when definition in @definitions, do: {only(body), found}

  defp traverse({definition, _, [_head]}, found, _context) when definition in @definitions, do: {nil, found}

  defp traverse({:->, _, [_patterns, body]}, found, _context), do: {only(body), found}

  defp traverse({operator, _, [_pattern, value]}, found, _context) when operator in [:=, :<-], do: {only(value), found}

  defp traverse({:match?, _, [_pattern, value]}, found, _context), do: {only(value), found}

  defp traverse({:@, _, [{name, _, _value}]}, found, _context) when name in @descriptions, do: {nil, found}

  defp traverse({:%, meta, [{:__aliases__, _, parts} = module, {:%{}, _, fields}]} = ast, found, context) do
    if user?(parts, context) and built_without_member?(fields),
      do: {ast, [{meta[:line], "%" <> Macro.to_string(module)} | found]},
      else: {ast, found}
  end

  defp traverse({builder, meta, [{:__aliases__, _, parts} | fields]} = ast, found, context)
       when builder in [:struct, :struct!] do
    if user?(parts, context) and built_without_member?(written_fields(fields)),
      do: {ast, [{meta[:line], Atom.to_string(builder)} | found]},
      else: {ast, found}
  end

  # A wrapper takes the user it is given directly: as its first argument, or from the left
  # of its pipe. Everything else around the call is walked, a user built further upstream too.
  defp traverse({:|>, _, [left, {_callee, _, arguments} = call]} = ast, found, context) when is_list(arguments) do
    if wrapper?(call, context) do
      {_arguments, found} = Macro.prewalk(arguments, found, &traverse(&1, &2, context))
      {if(built_user?(left, context), do: nil, else: only(left)), found}
    else
      {ast, found}
    end
  end

  defp traverse({callee, meta, [first | rest]} = ast, found, context) do
    if wrapper?(ast, context) and built_user?(first, context),
      do: {{callee, meta, [nil | rest]}, found},
      else: {ast, found}
  end

  defp traverse(ast, found, _context), do: {ast, found}

  defp only(value), do: {:__block__, [], [value]}

  defp wrapper?({{:., _, [_module, function]}, _, args}, context) when is_atom(function) and is_list(args),
    do: function in context.wrappers

  defp wrapper?({function, _, args}, context) when is_atom(function) and is_list(args), do: function in context.wrappers

  defp wrapper?(_ast, _context), do: false

  defp built_user?({:%, _, [{:__aliases__, _, parts}, {:%{}, _, _fields}]}, context), do: user?(parts, context)

  defp built_user?({builder, _, [{:__aliases__, _, parts} | _fields]}, context) when builder in [:struct, :struct!],
    do: user?(parts, context)

  defp built_user?(_ast, _context), do: false

  defp user?(parts, context), do: List.ends_with?(expand(parts, context.aliases), context.module)

  # `struct(User)` sets no field; a keyword list or map literal shows its keys; anything else is not shown.
  defp written_fields([]), do: []
  defp written_fields([{:%{}, _, fields}]), do: fields
  defp written_fields([fields]), do: fields
  defp written_fields(_arguments), do: nil

  # `%User{user | name: name}` changes a user that already exists.
  defp built_without_member?([{:|, _, _}]), do: false

  defp built_without_member?(fields), do: Keyword.keyword?(fields) and not Keyword.has_key?(fields, :member)

  # A struct or call through an alias names the module by the alias's last part, or by its `as:` name.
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
