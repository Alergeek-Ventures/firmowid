defmodule Checks.RepeatTriggerFilter do
  @moduledoc """
  Requires a background trigger's action that cannot run atomically to check the trigger's `where` again.

  An AshOban trigger reads the records matching its `where`, then runs its action on each.
  When the action may run atomically, AshOban adds the `where` to the update itself. When it
  has `require_atomic? false`, the worker's read is the only check (see `lock_for_update?` in
  `AshOban`'s trigger options): a user or another job may take the record out of the `where`
  between that read and the update, and the action still runs on it.

  This check reports a trigger whose `where` tests an attribute that its update action sets
  (`set_attribute`, `transition_state`, `atomic_update`), or anything but `inserted_at` when
  its action is a destroy, when the action has `require_atomic? false` and no
  `change filter(expr(...))` or `Ash.Changeset.filter/2` naming that attribute. Such an action
  overwrites whatever happened to the record in between: it stops a session the member has just
  stopped, or deletes a file that was just uploaded again.

  A `filter` of the trigger's read action counts too, because the worker reads the record
  through that action again once it holds the row lock.

  A filter stops only the write. An action that calls another service before it, or checks the
  record in a hook, disables the check on the trigger's line, saying where the record is checked.
  The check does not see such calls, nor attributes set inside a change module.

  It compares the names of the attributes only, not the conditions: a filter for the opposite
  status satisfies it. It reads one module at a time, so it skips a trigger whose action is
  defined in another module, such as a fragment.

  ## Example

      # Bad
      trigger :auto_stop do
        action :auto_stop
        where expr(is_nil(end_datetime))
      end

      update :auto_stop do
        require_atomic? false
        change set_attribute(:end_datetime, &DateTime.utc_now/0)
      end

      # Good
      update :auto_stop do
        require_atomic? false
        change filter(expr(is_nil(end_datetime)))
        change set_attribute(:end_datetime, &DateTime.utc_now/0)
      end
  """

  use Credo.Check,
    base_priority: :higher,
    category: :warning,
    param_defaults: [
      files: %{included: ["lib/**/*.ex"], excluded: ["lib/test/**/*.ex"]},
      attributes: :written
    ],
    explanations: [
      check: @moduledoc,
      params: [
        attributes:
          "`:written` asks only for the attributes of the `where` that the action itself sets " <>
            "(`set_attribute`, `transition_state`, `atomic_update`); `:all` asks for every attribute."
      ]
    ]

  @expression_functions [
    :expr,
    :ago,
    :now,
    :today,
    :from_now,
    :exists,
    :is_nil,
    :not,
    :and,
    :or,
    :in,
    :fragment,
    :type
  ]

  @impl true
  def run(%SourceFile{} = source_file, params \\ []) do
    issue_meta = IssueMeta.for(source_file, params)
    attributes = Params.get(params, :attributes, __MODULE__)

    for body <- Credo.Code.prewalk(source_file, &module_bodies/2, []),
        {_ast, {triggers, actions, state}} = Macro.prewalk(body, {[], %{}, :state}, &collect/2),
        trigger <- triggers,
        message = message(trigger, actions, {attributes, state}) do
      format_issue(issue_meta, message: message, line_no: trigger.line, trigger: "trigger")
    end
  end

  defp module_bodies({:defmodule, _meta, [_name, [do: body]]} = ast, bodies), do: {ast, [body | bodies]}

  defp module_bodies(ast, bodies), do: {ast, bodies}

  # A module inside this one is walked on its own: its actions may have the same names.
  defp collect({:defmodule, _meta, _args}, acc), do: {nil, acc}

  defp collect({:state_attribute, _meta, [name]} = ast, {triggers, actions, _state}) when is_atom(name),
    do: {ast, {triggers, actions, name}}

  defp collect({:trigger, meta, [name, [do: body]]} = ast, {triggers, actions, state}) when is_atom(name) do
    trigger = %{
      name: name,
      line: meta[:line],
      action: option(body, :action),
      where: option(body, :where),
      read_action: option(body, :worker_read_action) || option(body, :read_action),
      lock?: option(body, :lock_for_update?) != false
    }

    {ast, {[trigger | triggers], actions, state}}
  end

  defp collect({type, _meta, [name, [do: body]]} = ast, {triggers, actions, state})
       when type in [:read, :update, :destroy] and is_atom(name) do
    {ast, {triggers, Map.put(actions, name, {type, body}), state}}
  end

  defp collect(ast, acc), do: {ast, acc}

  defp option(body, key) do
    body
    |> statements()
    |> Enum.find_value(fn
      {^key, _, [value]} -> {:ok, value}
      _statement -> nil
    end)
    |> case do
      {:ok, value} -> value
      nil -> nil
    end
  end

  defp statements({:__block__, _, statements}), do: statements
  defp statements(statement), do: [statement]

  defp message(%{where: nil}, _actions, _scope), do: nil

  defp message(trigger, actions, scope) do
    with {type, action} when type != :read <- actions[trigger.action],
         false <- option(action, :require_atomic?),
         true <- option(action, :atomic_upgrade?) != true do
      repeated =
        Enum.flat_map(filters(action) ++ read_filters(trigger, action, actions), &references/1)

      case wanted(references(trigger.where), type, action, scope) -- repeated do
        [] ->
          nil

        missing ->
          "The `#{inspect(trigger.name)}` trigger runs `#{inspect(trigger.action)}`, which has `require_atomic? false`, " <>
            "so its `where` is checked only when the worker reads the record, not when the action updates it. " <>
            "Repeat the condition in the action with `change filter(expr(...))` (not repeated: " <>
            "#{Enum.map_join(missing, ", ", &"`#{&1}`")}; only the names are compared), or disable this check on the trigger's line, " <>
            "saying where the action checks the record again."
      end
    else
      _may_be_atomic_or_unknown -> nil
    end
  end

  # A destroy takes the whole record, of which only the creation time cannot have changed.
  defp wanted(tested, :destroy, _action, _scope), do: tested -- [:inserted_at]
  defp wanted(tested, :update, _action, {:all, _state_attribute}), do: tested

  defp wanted(tested, :update, action, {:written, state_attribute}) do
    written = written(action, state_attribute)
    Enum.filter(tested, &(&1 in written))
  end

  # The worker reads the record again, with the row lock, only inside the action's transaction.
  defp read_filters(trigger, action, actions) do
    with true <- trigger.lock? and option(action, :transaction?) != false,
         {:read, read} <- actions[trigger.read_action] do
      for {:filter, _, [filter]} <- statements(read), do: filter
    else
      _not_read_again -> []
    end
  end

  # The attributes the action sets whatever the record holds by then.
  defp written(action, state_attribute) do
    {_ast, written} =
      Macro.prewalk(action, [], fn
        {:change, _, [{function, _, [attribute | _]} | _]} = ast, written
        when function in [:set_attribute, :atomic_update, :increment] and is_atom(attribute) ->
          {ast, [attribute | written]}

        {:change, _, [{:transition_state, _, _} | _]} = ast, written ->
          {ast, [state_attribute | written]}

        ast, written ->
          {ast, written}
      end)

    written
  end

  # `change filter(expr(...))` and `Ash.Changeset.filter(changeset, expr(...))`, also piped into.
  defp filters(action) do
    {_ast, filters} =
      Macro.prewalk(action, [], fn
        {:change, _, [{:filter, _, [expression]} | _]} = ast, filters ->
          {ast, [expression | filters]}

        {{:., _, [{:__aliases__, _, parts}, :filter]}, _, [_changeset, expression]} = ast, filters ->
          {ast, changeset_filter(parts, expression) ++ filters}

        {:|>, _, [_changeset, {{:., _, [{:__aliases__, _, parts}, :filter]}, _, [expression]}]} =
            ast,
        filters ->
          {ast, changeset_filter(parts, expression) ++ filters}

        ast, filters ->
          {ast, filters}
      end)

    filters
  end

  defp changeset_filter(parts, expression), do: if(List.last(parts) == :Changeset, do: [expression], else: [])

  # The attributes, calculations and relationships an expression names. Pinned values
  # (`^value`) and module calls are not part of the record.
  defp references(expression) do
    {_ast, names} =
      Macro.prewalk(expression, [], fn
        {:^, _, _} = _pinned, names ->
          {nil, names}

        {{:., _, [{:__aliases__, _, _}, _]}, _, _}, names ->
          {nil, names}

        {:exists, _, [{name, _, context} | _]}, names when is_atom(name) and is_atom(context) ->
          {nil, [name | names]}

        {name, _, context} = ast, names when is_atom(name) and is_atom(context) ->
          {ast, [name | names]}

        # `Ash.Changeset.filter(changeset, requested_at: value)`
        {name, _value} = ast, names when is_atom(name) ->
          {ast, [name | names]}

        {name, _, []} = ast, names when is_atom(name) and name not in @expression_functions ->
          {ast, [name | names]}

        ast, names ->
          {ast, names}
      end)

    names |> Enum.uniq() |> Enum.sort()
  end
end
