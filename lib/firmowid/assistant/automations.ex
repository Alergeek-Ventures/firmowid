defmodule Firmowid.Assistant.Automations do
  @moduledoc """
  Ready scripts for a company's data, one file per version in `priv/automations`, compiled into
  the release. A prototype: only the development page at `/development/automatyzacje` runs them.

  A script starts with a comment holding its manifest in YAML. Its `operations` name every
  read-only operation the script may call and say, for the person who runs it, what that shows.
  The script gets those operations and no other, whatever its code asks for.
  """

  alias Firmowid.Assistant.CodeMode
  alias Firmowid.Assistant.Operations
  alias Firmowid.Scope

  @directory Path.join([File.cwd!(), "priv", "automations"])
  @paths @directory |> Path.join("*.js") |> Path.wildcard()

  for path <- @paths do
    @external_resource path
  end

  # Recompile when a file is added or removed, not only when one changes.
  def __mix_recompile__?, do: @directory |> Path.join("*.js") |> Path.wildcard() != @paths

  # The manifest stays in the code that runs, so the line of an error is the line shown.
  @automations @paths
               |> Enum.map(fn path ->
                 code = File.read!(path)
                 [_all, manifest] = Regex.run(~r|\A/\*---\n(.*?)\n---\*/|s, code)
                 meta = YamlElixir.read_from_string!(manifest)

                 %{
                   name: Map.fetch!(meta, "name"),
                   version: Map.fetch!(meta, "version"),
                   author: Map.fetch!(meta, "author"),
                   description: Map.fetch!(meta, "description"),
                   operations: Map.fetch!(meta, "operations"),
                   code: code
                 }
               end)
               |> Enum.sort_by(&{&1.name, &1.version})

  @type automation :: %{
          name: String.t(),
          version: String.t(),
          author: String.t(),
          description: String.t(),
          operations: %{String.t() => String.t()},
          code: String.t()
        }

  @doc "Lists the automations by name and version."
  @spec all() :: [automation()]
  def all, do: @automations

  @doc "Runs an automation as the actor, with the operations it declares that the actor may call."
  @spec run(automation(), Scope.t()) :: {:ok, map()} | {:error, map()}
  def run(automation, scope) do
    scope
    |> Operations.available()
    |> Enum.filter(&is_map_key(automation.operations, to_string(&1.name)))
    |> CodeMode.run(automation.code, scope, %{})
  end
end
