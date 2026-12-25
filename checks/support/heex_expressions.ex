defmodule Checks.HeexExpressions do
  @moduledoc """
  Finds the Elixir expressions inside the `~H` templates of a source file.

  A template is a string to the parser, so a check that walks the syntax tree does not
  see `{Enum.sort_by(@sessions, & &1.start_datetime)}` in it. This module returns each
  `{...}` and `<%= ... %>` expression of every `~H` sigil as its own syntax tree, with
  the line numbers of the file, for checks to walk like the rest of the code.

  Text that does not parse as Elixir (a block opener such as `<%= if ... do %>` is
  completed first) is left out. So is the rest of a template after an expression with a
  quote character that opens no string (`?"`, `~s(")`): the end of the expression is
  then searched for in the wrong place. `.html.heex` files are not read, only `~H` in
  `.ex` files.
  """

  alias Credo.SourceFile

  @doc "Returns the syntax trees of the expressions in the file's `~H` templates."
  @spec all(SourceFile.t()) :: [Macro.t()]
  def all(%SourceFile{} = source_file) do
    source_file
    |> Credo.Code.prewalk(&collect/2, [])
    |> Enum.flat_map(fn {template, line} ->
      template |> scan(line, []) |> Enum.flat_map(&parse/1)
    end)
  end

  defp collect({:sigil_H, meta, [{:<<>>, _, [template]}, _modifiers]} = ast, found) when is_binary(template) do
    first_line = if meta[:delimiter] == ~s("""), do: meta[:line] + 1, else: meta[:line]
    {ast, [{template, first_line} | found]}
  end

  defp collect(ast, found), do: {ast, found}

  defp scan(<<"<%!--", rest::binary>>, line, found) do
    {skipped, rest} = until(rest, "--%>")
    scan(rest, line + newlines(skipped), found)
  end

  defp scan(<<"<%", rest::binary>>, line, found) do
    {expression, rest} = until(rest, "%>")

    scan(rest, line + newlines(expression), [{String.trim_leading(expression, "="), line} | found])
  end

  defp scan(<<"{", rest::binary>>, line, found) do
    case braces(rest, 1, "") do
      {expression, rest} -> scan(rest, line + newlines(expression), [{expression, line} | found])
      :unbalanced -> scan(rest, line, found)
    end
  end

  defp scan(<<"\n", rest::binary>>, line, found), do: scan(rest, line + 1, found)
  defp scan(<<_character::utf8, rest::binary>>, line, found), do: scan(rest, line, found)
  defp scan(<<_byte, rest::binary>>, line, found), do: scan(rest, line, found)
  defp scan(<<>>, _line, found), do: found

  defp until(text, closing) do
    case :binary.split(text, closing) do
      [taken, rest] -> {taken, rest}
      [taken] -> {taken, <<>>}
    end
  end

  # The text up to the brace that closes the expression; braces inside strings do not count.
  defp braces(<<"}", rest::binary>>, 1, taken), do: {taken, rest}
  defp braces(<<"}", rest::binary>>, depth, taken), do: braces(rest, depth - 1, taken <> "}")
  defp braces(<<"{", rest::binary>>, depth, taken), do: braces(rest, depth + 1, taken <> "{")

  defp braces(<<?", rest::binary>>, depth, taken) do
    {string, rest} = string(rest, "")
    braces(rest, depth, taken <> ~s(") <> string)
  end

  defp braces(<<character::utf8, rest::binary>>, depth, taken),
    do: braces(rest, depth, <<taken::binary, character::utf8>>)

  defp braces(<<byte, rest::binary>>, depth, taken), do: braces(rest, depth, <<taken::binary, byte>>)

  defp braces(<<>>, _depth, _taken), do: :unbalanced

  defp string(<<?\\, character::utf8, rest::binary>>, taken), do: string(rest, <<taken::binary, ?\\, character::utf8>>)

  defp string(<<?", rest::binary>>, taken), do: {taken <> ~s("), rest}

  defp string(<<character::utf8, rest::binary>>, taken), do: string(rest, <<taken::binary, character::utf8>>)

  defp string(<<byte, rest::binary>>, taken), do: string(rest, <<taken::binary, byte>>)
  defp string(<<>>, taken), do: {taken, <<>>}

  defp newlines(text), do: text |> :binary.matches("\n") |> length()

  defp parse({expression, line}) do
    Enum.find_value(
      [expression, expression <> "\nend", expression <> " nil\nend"],
      [],
      fn candidate ->
        case Code.string_to_quoted(candidate, line: line, columns: true, emit_warnings: false) do
          {:ok, ast} -> [ast]
          {:error, _reason} -> nil
        end
      end
    )
  end
end
