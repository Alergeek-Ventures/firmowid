if Code.ensure_loaded?(Credo) do
  defmodule Mix.Tasks.Heex.Check do
    @shortdoc "Runs the Credo checks for templates on the .heex files"
    @moduledoc """
    Runs the project's Credo checks that read templates on every `.heex` file under `lib/`.

    `mix credo` runs the same checks on the `~H` templates in `.ex` files. It analyses only files
    that parse as Elixir, so it never gives a check a `.heex` file.

    ## Usage

        mix heex.check
    """

    use Mix.Task

    alias Credo.SourceFile

    @checks ["checks/class_attribute_format.ex", "checks/enforce_verified_routes_in_ds_link.ex"]

    @impl Mix.Task
    @doc "Prints every issue and fails when there is one."
    @spec run([String.t()]) :: :ok
    def run([]) do
      {:ok, _started} = Application.ensure_all_started(:credo)
      checks = for path <- @checks, {module, _bytecode} <- Code.compile_file(path), do: module
      templates = Path.wildcard("lib/**/*.heex")

      issues =
        for path <- templates,
            source_file = path |> File.read!() |> SourceFile.parse(path),
            check <- checks,
            issue <- check.run(source_file, []) do
          Mix.shell().error("#{path}:#{issue.line_no} #{issue.message}")
        end

      if issues != [], do: Mix.raise("#{length(issues)} issues in .heex templates")

      Mix.shell().info("#{length(templates)} .heex templates pass.")
    end
  end
end
