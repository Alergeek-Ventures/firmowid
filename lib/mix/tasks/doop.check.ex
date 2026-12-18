if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule Mix.Tasks.Doop.Check do
    @shortdoc "Compares Doop's components with this code's render, pixel by pixel"
    @moduledoc """
    Renders every combination of every story component with this code and as a Doop instance on
    the canvas, and compares them cell by cell (`FirmowidWeb.Development.Doop.Check`). Fails when
    a cell differs or a story fails, after checking the rest. Run `mix doop.sync` on the canvas
    first.

    ## Usage

        DOOP_KEY=... CHROMIUM=... mix doop.check --canvas CANVAS_ID [--width 1280] [--out tmp/doop-check] [Name ...]

    `--width` is the page width the components are checked at: 1280 by default, a desktop above
    Tailwind's `md` and `lg` breakpoints; `--width 390` checks the phone layout.
    """

    use Mix.Task

    alias FirmowidWeb.Development.Doop
    alias FirmowidWeb.Development.Doop.Check
    alias FirmowidWeb.Development.Doop.Client

    @requirements ["app.config"]

    @impl Mix.Task
    def run(args) do
      {options, names} =
        OptionParser.parse!(args, strict: [canvas: :string, out: :string, width: :integer])

      canvas =
        options[:canvas] || Mix.raise("Pass the Doop canvas: mix doop.check --canvas CANVAS_ID")

      out = options[:out] || "tmp/doop-check"
      {:ok, _started} = Application.ensure_all_started([:req, :phoenix_storybook])
      Doop.ensure_polish!()
      {components, broken} = Doop.components(names)
      results = Check.run(Client.connect(), canvas, components, out, options[:width] || 1280)

      for result <- results,
          do:
            Mix.shell().info(
              "#{if result.pass, do: "pass", else: "FAIL"} #{result.diff} #{result.component} #{result.key}"
            )

      for {name, message} <- broken, do: Mix.shell().error("#{name} FAILED: #{message}")
      failed = Enum.reject(results, & &1.pass)

      Mix.shell().info(
        "#{length(results) - length(failed)}/#{length(results)} cells pass; #{Path.join(out, "matrix.md")}"
      )

      if failed != [] or broken != [],
        do: Mix.raise("#{length(failed)} cells differ from this code's render, #{length(broken)} stories failed to load")
    end
  end
end
