if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule Mix.Tasks.Doop.Check do
    @shortdoc "Compares Doop's components with this code's render, pixel by pixel"
    @moduledoc """
    Renders every combination of every story component with this code and as a Doop instance on
    the canvas, and compares them cell by cell (`FirmowidWeb.Development.Doop.Check`). Fails when
    a cell differs. Run `mix doop.sync` on the canvas first.

    ## Usage

        DOOP_KEY=... CHROMIUM=... mix doop.check --canvas CANVAS_ID [--out tmp/doop-check] [Name ...]
    """

    use Mix.Task

    alias FirmowidWeb.Development.Doop
    alias FirmowidWeb.Development.Doop.Check
    alias FirmowidWeb.Development.Doop.Client

    @requirements ["app.config"]

    @impl Mix.Task
    def run(args) do
      {options, names} = OptionParser.parse!(args, strict: [canvas: :string, out: :string])

      canvas =
        options[:canvas] || Mix.raise("Pass the Doop canvas: mix doop.check --canvas CANVAS_ID")

      out = options[:out] || "tmp/doop-check"
      {:ok, _started} = Application.ensure_all_started([:req, :phoenix_storybook])
      components = Doop.components(names)
      results = Check.run(Client.connect(), canvas, components, out)

      for result <- results,
          do:
            Mix.shell().info(
              "#{if result.pass, do: "pass", else: "FAIL"} #{result.diff} #{result.component} #{result.key}"
            )

      failed = Enum.reject(results, & &1.pass)

      Mix.shell().info(
        "#{length(results) - length(failed)}/#{length(results)} cells pass; #{Path.join(out, "matrix.md")}"
      )

      if failed != [], do: Mix.raise("#{length(failed)} cells differ from this code's render")
    end
  end
end
