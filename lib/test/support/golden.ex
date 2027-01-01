defmodule Firmowid.Test.Support.Golden do
  @moduledoc """
  Compares computed results, such as amounts or access rights, with a text file kept in the
  repository, so that a change of any of them shows in the pull request's diff.

  A test renders its cases to lines and calls `assert_golden/2`. The file is not a claim that
  the results are right, only that they have not changed unnoticed: whoever changes them
  rewrites the file with `UPDATE_GOLDEN=1 mix test <the test file>` and explains each changed
  line in the pull request (see "Golden files" in AGENTS.md).
  """
  import ExUnit.Assertions, only: [flunk: 1]

  @shown_cases 5

  @typedoc "A case's name and its rendered lines."
  @type rendered :: {String.t(), [String.t()]}

  @doc "Fails when the rendered cases differ from the file at `path`, naming the cases that changed."
  # sobelow_skip ["Traversal.FileModule"]
  # The path is written in the test that calls this helper; nothing reaches it from the web.
  @spec assert_golden([rendered()], Path.t()) :: :ok
  def assert_golden(cases, path) do
    text = to_text(cases)

    cond do
      File.exists?(path) and File.read!(path) == text -> :ok
      update?() -> File.write!(path, text)
      true -> flunk(message(cases, stored(path), Path.relative_to_cwd(path)))
    end
  end

  # CI only compares: a file rewritten there would make every run green.
  defp update?, do: System.get_env("UPDATE_GOLDEN") == "1" and is_nil(System.get_env("CI"))

  defp to_text(cases) do
    Enum.map_join(cases, "\n", fn {name, lines} ->
      Enum.map_join(["=== " <> name | lines], &(&1 <> "\n"))
    end)
  end

  # sobelow_skip ["Traversal.FileModule"]
  # The same path as in assert_golden/2.
  defp stored(path) do
    case File.read(path) do
      {:ok, text} ->
        text
        |> String.split("=== ", trim: true)
        |> Map.new(fn section ->
          [name | lines] = String.split(section, "\n", trim: true)
          {name, lines}
        end)

      {:error, :enoent} ->
        %{}
    end
  end

  defp message(cases, stored, path) do
    changed =
      for {name, lines} <- cases, stored[name] != lines, do: {name, stored[name] || [], lines}

    removed = Map.keys(stored) -- Enum.map(cases, &elem(&1, 0))

    details =
      changed
      |> Enum.take(@shown_cases)
      |> Enum.map_join("\n", fn {name, before, now} ->
        Enum.join(
          ["  " <> name] ++
            Enum.map(before -- now, &("    - " <> &1)) ++
            Enum.map(now -- before, &("    + " <> &1)),
          "\n"
        )
      end)

    """
    #{length(changed)} of #{length(cases)} cases differ from #{path}#{if removed != [], do: ", which also has #{Enum.join(removed, ", ")}"}

    #{details}

    If your change is meant to do this, rewrite the file with UPDATE_GOLDEN=1, read its diff and say
    in the pull request why each line changed. Otherwise your change has a side effect: fix it.
    """
  end
end
