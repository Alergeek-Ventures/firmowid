defmodule Mix.Tasks.Compile.Script do
  @shortdoc "Builds the engine of the assistant's scripts into priv/native"
  @moduledoc """
  Builds `native/script`, the Rust program that runs the in-app assistant's scripts
  (`Firmowid.Assistant.Script`), into `priv/native/firmowid-script` when its sources changed.

  devenv provides Cargo. The production image has none: it copies the program built in a stage of
  its own (deployment/Containerfile.app) into place before compiling.
  """

  use Mix.Task.Compiler

  alias Mix.Task.Compiler

  @source "native/script"
  @output "priv/native/firmowid-script"

  @impl Compiler
  def run(_args) do
    cond do
      cargo = System.find_executable("cargo") ->
        if stale?(), do: build(cargo), else: {:noop, []}

      File.exists?(@output) ->
        {:noop, []}

      true ->
        Mix.raise("#{@output} is missing and there is no Cargo to build it. Run Mix inside devenv.")
    end
  end

  @impl Compiler
  def clean, do: File.rm(@output)

  defp stale? do
    sources =
      Path.wildcard("#{@source}/Cargo.{toml,lock}") ++ Path.wildcard("#{@source}/src/**/*.rs")

    Mix.Utils.stale?(sources, [@output])
  end

  defp build(cargo) do
    # One target directory for every Mix environment, beside their builds.
    target = Path.join(Path.dirname(Mix.Project.build_path()), "script")
    Mix.shell().info("Compiling #{@source} (Rust)")

    arguments = ["build", "--release", "--locked", "--quiet", "--target-dir", target]

    case System.cmd(cargo, arguments, cd: @source, stderr_to_stdout: true) do
      {_output, 0} ->
        install(Path.join(target, "release/firmowid-script"))
        {:ok, []}

      {output, _status} ->
        Mix.shell().error(output)
        {:error, []}
    end
  end

  # Renamed into place, since a running program's file cannot be written over.
  defp install(built) do
    File.mkdir_p!(Path.dirname(@output))
    File.cp!(built, @output <> ".new")
    File.touch!(@output <> ".new")
    File.rename!(@output <> ".new", @output)
  end
end
