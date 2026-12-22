defmodule Mix.Tasks.Design.Tokens do
  @shortdoc "Generates Tailwind theme tokens from DESIGN.md"
  @moduledoc """
  Generates `assets/css/design-tokens.css` from the YAML frontmatter of `DESIGN.md`.

  `DESIGN.md` is the source of truth for colours (`colors`), the text size scale
  (`typography`, only `fontSize` is emitted) and radii (`rounded`). The block is `@theme static`
  so every token exists as a CSS variable even before a utility uses it. Fonts, spacing and
  animations stay hand-written in `assets/css/theme.css`.

  ## Usage

      mix design.tokens          # Regenerate the CSS file
      mix design.tokens --check  # Fail when the CSS file is out of date
  """

  use Mix.Task

  @design_path "DESIGN.md"
  @output_path "assets/css/design-tokens.css"

  @impl Mix.Task
  @doc "Writes the generated tokens, or with `--check` verifies they are up to date."
  @spec run([String.t()]) :: :ok
  def run(args) do
    {options, []} = OptionParser.parse!(args, strict: [check: :boolean])
    css = @design_path |> File.read!() |> frontmatter() |> render()

    cond do
      not Keyword.get(options, :check, false) ->
        File.write!(@output_path, css)
        Mix.shell().info("Generated #{@output_path} from #{@design_path}")

      File.read(@output_path) == {:ok, css} ->
        :ok

      true ->
        Mix.raise("#{@output_path} is out of date with #{@design_path}. Run `mix design.tokens`.")
    end
  end

  # Keyword-style parsing keeps the order of DESIGN.md (yaml_elixir collects it reversed).
  defp frontmatter(content) do
    ["", yaml, _body] = String.split(content, "---\n", parts: 3)
    YamlElixir.read_from_string!(yaml, maps_as_keywords: true)
  end

  defp render(tokens) do
    declarations =
      ["--color-*: initial;", "--text-*: initial;"] ++
        declarations(tokens, "colors", "color", & &1) ++
        text_declarations(tokens) ++
        declarations(tokens, "rounded", "radius", & &1)

    """
    /* Generated from DESIGN.md by `mix design.tokens`. Do not edit by hand. */
    @theme static {
    #{Enum.map_join(declarations, "\n", &"  #{&1}")}
    }
    """
  end

  defp declarations(tokens, section, namespace, value) do
    for {name, token} <- tokens |> field!(section) |> Enum.reverse() do
      "--#{namespace}-#{name}: #{value.(token)};"
    end
  end

  # Each text size carries its line height (Tailwind's `--text-<name>--line-height`), so
  # `text-sm` sets size and line height together. A pixel line height becomes a ratio of the
  # step's size, as Tailwind's own defaults are, so nested text keeps the proportion.
  defp text_declarations(tokens) do
    for {name, token} <- tokens |> field!("typography") |> Enum.reverse(),
        declaration <- text_token(name, token) do
      declaration
    end
  end

  defp text_token(name, token) do
    size = field!(token, "fontSize")
    ["--text-#{name}: #{size};"] ++ line_height(name, size, List.keyfind(token, "lineHeight", 0))
  end

  defp line_height(_name, _size, nil), do: []

  defp line_height(name, size, {"lineHeight", value}) when is_binary(value) do
    ["--text-#{name}--line-height: calc(#{px!(value)} / #{px!(size)});"]
  end

  defp line_height(name, _size, {"lineHeight", value}) do
    ["--text-#{name}--line-height: #{value};"]
  end

  defp px!(value), do: String.replace_suffix(value, "px", "")

  defp field!(pairs, key) do
    {^key, value} = List.keyfind(pairs, key, 0)
    value
  end
end
