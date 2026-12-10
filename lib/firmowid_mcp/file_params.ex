defmodule FirmowidMcp.FileParams do
  @moduledoc """
  Puts a tool's file arguments where ChatGPT can fill them. A tool lists them in
  `_meta["openai/fileParams"]`, and ChatGPT passes a file shared in the
  conversation only to a top-level argument, while AshAi nests every action
  argument under `input`. The listed tool moves them to the top of its input
  schema, and a call moves them back under `input`.
  """

  @doc "Moves the tool's file arguments from `input` to the top of its listed input schema."
  @spec schema(map()) :: map()
  def schema(%{"_meta" => %{"openai/fileParams" => [_ | _] = names}, "inputSchema" => schema} = tool) do
    input = schema["properties"]["input"]
    {files, properties} = Map.split(input["properties"], names)
    {required_files, required} = Enum.split_with(input["required"] || [], &(&1 in names))
    input = Map.put(%{input | "properties" => properties}, "required", required)

    schema =
      schema
      |> put_in(["properties", "input"], input)
      |> Map.update!("properties", &Map.merge(&1, files))
      |> Map.put("required", required_files ++ if(required == [], do: [], else: ["input"]))

    %{tool | "inputSchema" => schema}
  end

  def schema(tool), do: tool

  @doc "Moves the file arguments of a call back under `input`, where AshAi reads them."
  @spec arguments(struct(), map()) :: map()
  def arguments(%{_meta: %{"openai/fileParams" => [_ | _] = names}}, arguments) do
    {files, arguments} = Map.split(arguments, names)

    # `input` holds only optional arguments now, so a client may send it as null.
    case arguments["input"] do
      %{} = input -> %{arguments | "input" => Map.merge(input, files)}
      _absent -> Map.put(arguments, "input", files)
    end
  end

  def arguments(_tool, arguments), do: arguments
end
