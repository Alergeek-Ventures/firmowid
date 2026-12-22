defmodule Firmowid.Assistant.Skills do
  @moduledoc """
  What the assistant knows about the application itself: one Markdown file per area in
  `priv/assistant/skills`, compiled into the release. The front matter has the `name`, a
  `description` of the questions the file answers, and `sources`, the code it was written from:
  when that code changes, the file has to be checked again.
  """

  @directory Path.join([File.cwd!(), "priv", "assistant", "skills"])
  @paths @directory |> Path.join("*.md") |> Path.wildcard()

  for path <- @paths do
    @external_resource path
  end

  # Recompile when a file is added or removed, not only when one changes.
  def __mix_recompile__?, do: @directory |> Path.join("*.md") |> Path.wildcard() != @paths

  @skills Enum.map(@paths, fn path ->
            ["", front_matter, body] = path |> File.read!() |> String.split(~r/^---\n/m, parts: 3)
            meta = YamlElixir.read_from_string!(front_matter)

            %{
              name: Map.fetch!(meta, "name"),
              description: Map.fetch!(meta, "description"),
              sources: Map.fetch!(meta, "sources"),
              body: String.trim(body)
            }
          end)

  @type skill :: %{
          name: String.t(),
          description: String.t(),
          sources: [String.t()],
          body: String.t()
        }

  @doc "Lists the knowledge files, sorted by name."
  @spec all() :: [skill()]
  def all, do: @skills

  @doc "Lists the files, a line each: the name and what it answers."
  @spec index() :: String.t()
  def index, do: Enum.map_join(@skills, "\n", &"- #{&1.name}: #{&1.description}")

  @doc "Returns the text of the named files."
  @spec read([String.t()]) :: String.t()
  def read(names) do
    names
    |> Enum.uniq()
    |> Enum.map_join("\n\n", fn name ->
      case Enum.find(@skills, &(&1.name == name)) do
        nil ->
          "#{name}: there is no such file. The files: #{Enum.map_join(@skills, ", ", & &1.name)}."

        skill ->
          "# #{skill.name}\n\n#{skill.body}"
      end
    end)
  end
end
