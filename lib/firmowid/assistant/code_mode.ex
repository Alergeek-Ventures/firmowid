defmodule Firmowid.Assistant.CodeMode do
  @moduledoc """
  The assistant's tools for knowing the application and any of the company's data the user may
  see: `read_skill` returns what is written down about an area (`Firmowid.Assistant.Skills`),
  `describe_operations` explains read-only operations (`Firmowid.Assistant.Operations`) and
  `run_script` runs a program that calls and combines them (`Firmowid.Assistant.Script`).
  """

  alias Firmowid.Assistant.Operations
  alias Firmowid.Assistant.Script
  alias Firmowid.Assistant.Skills
  alias Firmowid.Assistant.ToolPolicy
  alias Firmowid.Scope

  @names ~w(read_skill describe_operations run_script)

  @doc "The names of the tools. None can change anything, so none needs approval."
  @spec names() :: [String.t()]
  def names, do: @names

  @doc "Returns the tools with their callbacks, for the actor's operations."
  @spec tools(Scope.t(), map()) :: [{ReqLLM.Tool.t(), (map(), map() -> {:ok, String.t()})}]
  def tools(scope, context) do
    operations = Operations.available(scope)

    [
      {skill_tool(), fn %{"names" => names}, _context -> {:ok, Skills.read(names)} end},
      {describe_tool(operations), fn arguments, _context -> {:ok, describe(operations, arguments)} end},
      {script_tool(),
       fn %{"code" => code}, _context ->
         {_status, outcome} = run(operations, code, scope, context)
         {:ok, Jason.encode!(outcome)}
       end}
    ]
  end

  @doc """
  Runs a program that can call only the given operations, as the actor. Take them from
  `Operations.available/1`, which leaves out everything that writes. Returns what the program
  returned and logged, or its error.
  """
  @spec run([%AshAi.Tool{}], String.t(), Scope.t(), map()) :: {:ok, map()} | {:error, map()}
  def run(operations, code, scope, context) do
    answer = fn name, arguments ->
      ToolPolicy.ensure_current!(scope)
      Operations.call(operations, name, arguments, scope, context)
    end

    Script.run(code, Enum.map(operations, &to_string(&1.name)), answer)
  end

  defp describe(operations, %{"names" => names}) do
    Enum.map_join(names, "\n", fn name ->
      case Enum.find(operations, &(to_string(&1.name) == name)) do
        nil -> "#{name}: there is no such operation."
        operation -> Operations.describe(operation)
      end
    end)
  end

  defp skill_tool do
    ReqLLM.Tool.new!(
      name: "read_skill",
      description: """
      Returns what is known about an area of the application: its screens and where to click, what
      each status means and what causes it, what happens by itself, what the application cannot do
      and which operation answers which question. Ask for all the areas a question touches at once.
      The areas:
      #{Skills.index()}
      """,
      parameter_schema: %{
        "type" => "object",
        "properties" => %{
          "names" => %{
            "type" => "array",
            "items" => %{"type" => "string", "enum" => Enum.map(Skills.all(), & &1.name)},
            "description" => "The names of the areas"
          }
        },
        "required" => ["names"],
        "additionalProperties" => false
      },
      callback: &unused/1
    )
  end

  defp describe_tool(operations) do
    ReqLLM.Tool.new!(
      name: "describe_operations",
      description: """
      Explains read-only operations before you use them in run_script: what each does, its
      arguments and the exact fields it returns. Ask for all you may need at once.
      The operations:
      #{Operations.index(operations)}
      """,
      parameter_schema: %{
        "type" => "object",
        "properties" => %{
          "names" => %{
            "type" => "array",
            "items" => %{"type" => "string"},
            "description" => "The names of the operations"
          }
        },
        "required" => ["names"],
        "additionalProperties" => false
      },
      callback: &unused/1
    )
  end

  defp script_tool do
    ReqLLM.Tool.new!(
      name: "run_script",
      description: """
      Runs a JavaScript program that reads the company's data with the operations of
      describe_operations and combines them: joins, filters, counts, sums and compares. Use it for
      anything the other tools do not answer directly and for every calculation, instead of adding
      numbers up yourself. It cannot change anything.
      The code is the body of an async function: call `await tools.<operation>({...})` and `return`
      the answer. There is no network, no import and no file access.
      - Read a list with `all: true` when you count or sum it; without it you get one page only.
      - An action's own arguments go under `input`: `tools.list_team_sessions({input: {...}, all: true})`.
      - Amounts are {amount: "123.45", currency: "PLN"} or strings: convert them with Number(), never
        add different currencies, and round sums to two decimals.
      - A field without a value is missing from the record. A field typed `any` is an amount or a date.
      - Read a name that ends with a question mark as `record["name?"]`.
      - Return only what the answer needs, at most 32 KB: aggregates and the few records you will
        name, with their ids for links and later calls.
      - An error names its line; fix the script and run it again.
      Example: `const all = await tools.list_transaction_records({
        filter: {booking_date: {greater_than_or_equal: "2026-01-01"}}, all: true});
      return all.filter(t => t.direction === "expense").length`
      """,
      parameter_schema: %{
        "type" => "object",
        "properties" => %{
          "title" => %{
            "type" => "string",
            "description" => "What this checks, for the user: a few words in the conversation's language"
          },
          "code" => %{"type" => "string", "description" => "The program"}
        },
        "required" => ["title", "code"],
        "additionalProperties" => false
      },
      callback: &unused/1
    )
  end

  # AshAi calls the function paired with each tool, which also gets the run's context.
  defp unused(_arguments), do: {:error, "Not run."}
end
