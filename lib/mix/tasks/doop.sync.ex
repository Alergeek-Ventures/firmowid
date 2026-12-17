if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule Mix.Tasks.Doop.Sync do
    @shortdoc "Generates Doop components from the design-system stories"
    @moduledoc """
    Generates a static Doop component from each story in `storybook/components/` and creates or
    updates it on a Doop canvas (development only). See `FirmowidWeb.Development.Doop` for the
    story convention and `FirmowidWeb.Development.Doop.Generator` for how a component is built.

    A component whose generated content did not change is left alone (its root carries the
    content hash as `data-fw-gen`), so a run with no code change updates nothing. The CSS comes
    from `priv/static/assets/app.css`, which the dev server's watcher keeps built.

    ## Usage

        DOOP_KEY=... mix doop.sync --canvas CANVAS_ID [Name ...]

    `DOOP_URL` names another Doop than https://doop.alergeek.cloud.
    """

    use Mix.Task

    alias FirmowidWeb.Development.Doop
    alias FirmowidWeb.Development.Doop.Client

    @requirements ["app.config"]

    @impl Mix.Task
    def run(args) do
      {options, names} = OptionParser.parse!(args, strict: [canvas: :string])

      canvas =
        options[:canvas] || Mix.raise("Pass the Doop canvas: mix doop.sync --canvas CANVAS_ID")

      {:ok, _started} = Application.ensure_all_started([:req, :phoenix_storybook])
      components = Doop.components(names)
      client = Client.connect()
      sheet = Doop.stylesheet()

      for component <- components do
        definition = Doop.definition(component, sheet)

        Mix.shell().info("#{component.name} #{upsert(client, canvas, component.name, definition)} #{definition.hash}")

        for warning <- definition.warnings, do: Mix.shell().info("  warning: " <> warning)
      end
    end

    defp upsert(client, canvas, name, definition) do
      body =
        Map.put(
          Map.take(definition, [:html, :css, :props, :description, :code]),
          :canvas_id,
          canvas
        )

      case Client.call(client, "get_component", %{canvas_id: canvas, component: name}) do
        {:ok, %{json: %{"template" => template, "rev" => rev}}} ->
          if Regex.run(~r/data-fw-gen="([^"]+)"/, template, capture: :all_but_first) == [
               definition.hash
             ] do
            "unchanged"
          else
            Client.call!(
              client,
              "update_component",
              Map.merge(body, %{component: name, expected_rev: rev})
            )

            "updated"
          end

        {:error, message} ->
          # Doop answers a missing component with "no component “Name” on this canvas".
          if not String.contains?(message, "no component “#{name}” on this canvas"),
            do: Mix.raise("Doop get_component #{name}: #{message}")

          Client.call!(
            client,
            "create_component",
            Map.merge(body, %{name: name, auto_props: false, width: 640, height: 160})
          )

          "created"
      end
    end
  end
end
