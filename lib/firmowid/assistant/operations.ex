defmodule Firmowid.Assistant.Operations do
  @moduledoc """
  The read-only operations the assistant's scripts can call: the AshAi tools of
  `Firmowid.AiTools.script/0`, with the actor's own access. Each returns the fields its tool
  selects and loads and nothing else, and can be filtered and sorted only by those.
  """

  alias AshAi.Tool.OutputSchema
  alias Firmowid.AiTools
  alias Firmowid.Scope

  # A script asking for every record gets at most this many.
  @max_records 5_000
  @page_controls ~w(limit offset after before)
  @arguments ~w(all input filter sort) ++ @page_controls

  @doc "Returns the operations the actor may call. A tool that is not annotated read-only is never one."
  @spec available(Scope.t()) :: [%AshAi.Tool{}]
  def available(scope) do
    [otp_app: :firmowid, tools: AiTools.script(), actor: scope.actor, tenant: scope.tenant]
    |> AshAi.exposed_tools()
    |> Enum.filter(&read_only?/1)
    |> Enum.map(&narrow/1)
  end

  @doc "Lists the operations, a line each: the name and the first sentence of the description."
  @spec index([%AshAi.Tool{}]) :: String.t()
  def index(operations) do
    operations
    |> Enum.sort_by(& &1.name)
    |> Enum.map_join("\n", fn operation ->
      [sentence | _rest] =
        operation |> AshAi.Tools.description() |> String.split(~r/(?<=\.)\s/, parts: 2)

      "- #{operation.name}: #{sentence}"
    end)
  end

  @doc "Describes an operation in full: what it does, its arguments and what it returns."
  @spec describe(%AshAi.Tool{}) :: String.t()
  def describe(operation) do
    # Filtering is described by `read_arguments/1`. AshAi's own description of it is long, and
    # building it never ends for an aggregate, whose type it does not know (ash_ai 1.5.6).
    schema =
      AshAi.Tools.parameter_schema(
        %{operation | filterable_fields: [], sortable_fields: [], aggregatable_fields: []},
        strict: false
      )

    """
    #{operation.name}: #{AshAi.Tools.description(operation)}
    arguments: #{own_arguments(schema)}#{read_arguments(operation)}
    returns: #{returns(operation)}
    """
  end

  @doc """
  Calls an operation as the actor. A list takes `all: true` instead of paging, which returns up to
  #{@max_records} records and fails rather than cut a longer list short. A list that has no pages
  does so without it.
  """
  @spec call([%AshAi.Tool{}], String.t(), term(), Scope.t(), map()) ::
          {:ok, term()} | {:error, String.t()}
  def call(operations, name, arguments, scope, context) do
    with {:ok, operation} <- find(operations, name),
         {:ok, arguments} <- check(arguments, name) do
      if arguments["all"] == true or
           (not pages?(operation) and not is_map_key(arguments, "limit")) do
        all(
          operation,
          Map.drop(arguments, ["all" | @page_controls]),
          run_context(scope, context),
          [],
          0
        )
      else
        execute(operation, Map.delete(arguments, "all"), run_context(scope, context))
      end
    end
  end

  defp find(operations, name) do
    case Enum.find(operations, &(to_string(&1.name) == name)) do
      nil -> {:error, "There is no operation #{name}."}
      operation -> {:ok, operation}
    end
  end

  # AshAi ignores an argument it does not know and a limit it cannot read, so a script would count
  # records it meant to leave out.
  defp check(%{} = arguments, name) do
    arguments = Map.reject(arguments, fn {_name, value} -> is_nil(value) end)

    case {Map.keys(arguments) -- @arguments, arguments} do
      {[], %{"limit" => limit}} when not is_integer(limit) ->
        {:error, "The limit of #{name} must be an integer."}

      {[], arguments} ->
        {:ok, arguments}

      {unknown, _arguments} ->
        {:error,
         "#{name} does not take #{Enum.join(unknown, ", ")} at the top level. " <>
           "Pass the operation's own arguments inside `input`."}
    end
  end

  defp check(_arguments, name), do: {:error, "Pass the arguments of #{name} as one object."}

  defp pages?(%{action: %{type: :read, pagination: false}}), do: false
  defp pages?(_operation), do: true

  defp all(operation, arguments, context, records, count) do
    arguments = Map.put(arguments, "limit", page_size(operation))

    case execute(operation, arguments, context) do
      {:ok, %{"results" => results, "has_more" => more?} = page} ->
        records = [results | records]
        count = count + length(results)

        cond do
          not more? ->
            {:ok, records |> Enum.reverse() |> Enum.concat()}

          count >= @max_records ->
            too_many()

          true ->
            all(operation, next_page(arguments, page), context, records, count)
        end

      {:ok, records} when is_list(records) ->
        if length(records) > @max_records, do: too_many(), else: {:ok, records}

      other ->
        other
    end
  end

  defp too_many, do: {:error, "More than #{@max_records} records match. Narrow the filter or the period."}

  defp next_page(arguments, %{"next_offset" => offset}), do: Map.put(arguments, "offset", offset)
  defp next_page(arguments, %{"end_keyset" => keyset}), do: Map.put(arguments, "after", keyset)

  # An action that does not page returns everything up to the limit, without saying that it cut the
  # rest off, so one record more than allowed is asked for.
  defp page_size(%{action: %{pagination: %{max_page_size: max}}}) when is_integer(max), do: max
  defp page_size(_operation), do: @max_records + 1

  defp execute(operation, arguments, context) do
    case AshAi.Tools.execute(operation, arguments, context, encode?: false) do
      {:ok, value, _raw} -> {:ok, only_named(value, operation)}
      {:error, message} when is_binary(message) -> {:error, message}
      {:error, error} -> {:error, Jason.encode!(error)}
    end
  end

  # `load_strict?` does not narrow a related record that the action itself loads whole, so the
  # fields a tool does not name are taken out here.
  defp only_named(value, %{action: %{type: :read}, load_strict?: true, select: select, load: load})
       when is_list(select) and is_list(load) do
    take(value, select ++ load)
  end

  defp only_named(value, _operation), do: value

  defp take(%{"results" => records} = page, fields), do: %{page | "results" => take(records, fields)}

  defp take(records, fields) when is_list(records), do: Enum.map(records, &take(&1, fields))

  defp take(record, fields) when is_map(record) do
    fields = Map.new(fields, &named/1)

    for {name, value} <- record,
        {:ok, nested} <- [Map.fetch(fields, to_string(name))],
        into: %{} do
      {name, if(nested, do: take(value, nested), else: value)}
    end
  end

  defp take(nil, _fields), do: nil

  defp named({name, nested}), do: {to_string(name), nested}
  defp named(name), do: {to_string(name), nil}

  defp run_context(scope, context), do: %{actor: scope.actor, tenant: scope.tenant, context: context}

  defp read_only?(%{action: action, annotations: annotations}) do
    action.type in [:read, :action] and Keyword.get(annotations || [], :read_only_hint) == true
  end

  # AshAi filters and sorts by every public field unless told otherwise, also by the ones a tool
  # leaves out of its result, which would let a script find out their values.
  defp narrow(%{action: %{type: :read}, select: select} = operation) when is_list(select) do
    fields =
      for name <- select ++ load_names(operation),
          field = Ash.Resource.Info.public_field(operation.resource, name),
          in_database?(field),
          do: name

    %{
      operation
      | filterable_fields: operation.filterable_fields || fields,
        sortable_fields: operation.sortable_fields || fields,
        aggregatable_fields: operation.aggregatable_fields || fields
    }
  end

  defp narrow(operation), do: operation

  # The rest is computed after the query, or is an aggregate whose type AshAi does not know.
  # A script filters by those itself.
  # Postgres does not order composite values.
  defp in_database?(%Ash.Resource.Attribute{type: type, constraints: constraints}),
    do: Ash.Type.storage_type(type, constraints) != :map

  defp in_database?(%Ash.Resource.Calculation{calculation: {module, _opts}}), do: module.has_expression?()

  defp in_database?(_field), do: false

  defp load_names(%{load: load}) when is_list(load) do
    Enum.map(load, fn
      {name, _nested} -> name
      name -> name
    end)
  end

  defp load_names(_operation), do: []

  defp own_arguments(%{"properties" => properties} = schema) do
    case Map.drop(properties, ["filter", "sort", "result_type" | @page_controls]) do
      own when own == %{} -> "{}"
      own -> typescript(%{schema | "properties" => own})
    end
  end

  defp read_arguments(%{action: %{type: :action}}), do: ""

  defp read_arguments(operation) do
    ~s( & {all?: true, limit?, filter?: {field: {operator: value}}, sort?: [{field, direction: "asc" | "desc"}]}) <>
      "\nfilter and sort fields: #{Enum.join(operation.filterable_fields || [], ", ")}"
  end

  defp returns(%{action: %{type: :read, pagination: pagination}} = operation) do
    record =
      %{operation | output_schema?: true, get_by: [:id]}
      |> OutputSchema.for_tool()
      |> keep_loaded(operation)
      |> typescript()

    if is_struct(pagination),
      do: "with all: true #{record}[], else {results: the same[], has_more, end_keyset | next_offset}",
      else: "#{record}[]"
  end

  # A generic action can return any type; the schema is built for one that returns an object.
  defp returns(%{action: %{returns: returns, constraints: constraints} = action} = operation) do
    action = %{
      action
      | returns: Ash.Type.Map,
        constraints: [
          fields: [value: [type: returns, constraints: constraints, allow_nil?: false]]
        ],
        allow_nil?: false
    }

    %{"properties" => %{"value" => value}} =
      OutputSchema.for_tool(%{operation | action: action, output_schema?: true})

    typescript(value)
  end

  # The schema lists every public field of a related record, also when the tool returns only the
  # fields it names (`load_strict?`).
  defp keep_loaded(schema, %{load_strict?: true, load: load}) when is_list(load) do
    for {relationship, fields} <- load, reduce: schema do
      schema ->
        names = Enum.map(fields, &to_string/1)
        update_in(schema, ["properties", to_string(relationship)], &take_fields(&1, names))
    end
  end

  defp keep_loaded(schema, _operation), do: schema

  defp take_fields(%{"items" => record} = schema, names), do: %{schema | "items" => take_fields(record, names)}

  defp take_fields(%{"properties" => fields} = schema, names), do: %{schema | "properties" => Map.take(fields, names)}

  # Writes a JSON schema as a TypeScript type, which takes a fraction of its length. The builders
  # of schemas mix atoms and strings, and encoding leaves only strings.
  defp typescript(schema), do: schema |> Jason.encode!() |> Jason.decode!() |> type()

  defp type(%{"anyOf" => schemas}), do: Enum.map_join(schemas, " | ", &type/1)
  defp type(%{"enum" => values}), do: Enum.map_join(values, " | ", &Jason.encode!/1)

  defp type(%{"type" => types} = schema) when is_list(types),
    do: Enum.map_join(types, " | ", &type(%{schema | "type" => &1}))

  defp type(%{"type" => "object", "properties" => properties} = schema) when properties != %{} do
    required = schema["required"] || []

    fields =
      Enum.map_join(properties, ", ", fn {name, schema} ->
        "#{key(name)}#{if name not in required, do: "?"}: #{type(schema)}#{note(schema)}"
      end)

    "{#{fields}}"
  end

  defp type(%{"type" => "array"} = schema), do: "(#{type(schema["items"] || %{})})[]"
  defp type(%{"type" => "integer"}), do: "number"
  defp type(%{"type" => type}), do: type
  defp type(_schema), do: "any"

  # Ash names may end with a question mark, which JavaScript reads only as record["name?"].
  defp key(name), do: if(name =~ ~r/^\w+$/, do: name, else: inspect(name))

  defp note(%{"description" => description}), do: " /* #{description} */"
  defp note(_schema), do: ""
end
