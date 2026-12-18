if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule Mix.Tasks.Doop.Heex do
    @shortdoc "Prints the HEEx for the design-system instances in a Doop frame"
    @moduledoc """
    The handoff from a Doop design to code: for every instance of a story component in a frame,
    the HEEx call that renders what the instance shows (`FirmowidWeb.Development.Doop.heex/2`).

    ## Usage

        DOOP_KEY=... mix doop.heex FRAME_ID
    """

    use Mix.Task

    alias FirmowidWeb.Development.Doop
    alias FirmowidWeb.Development.Doop.Client

    @requirements ["app.config"]

    @impl Mix.Task
    def run([frame]) do
      {:ok, _started} = Application.ensure_all_started([:req, :phoenix_storybook])
      %{json: json} = Client.call!(Client.connect(), "get_frame", %{frame_id: frame})
      components = Map.new(Doop.components(), &{&1.name, &1})

      for %{"component" => name, "props" => props} <- json["instances"] do
        case Map.fetch(components, name) do
          {:ok, component} -> Mix.shell().info(Doop.heex(component, props))
          :error -> Mix.shell().info("<%!-- #{name}: not a design-system component --%>")
        end
      end
    end

    def run(_args), do: Mix.raise("Usage: mix doop.heex FRAME_ID")
  end
end
