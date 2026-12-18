if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule Mix.Tasks.Doop.Heex do
    @shortdoc "Prints the HEEx for the design-system instances in a Doop frame"
    @moduledoc """
    The handoff from a Doop design to code: for every instance of a story component in a frame,
    the HEEx call that renders what the instance shows (`FirmowidWeb.Development.Doop.heex/2`).
    An instance whose story fails, or whose value is no option of its story any more, gets a
    comment instead, and the task then fails naming them.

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
      {components, broken} = Doop.components()
      for {name, message} <- broken, do: Mix.shell().error("#{name} FAILED: #{message}")
      components = Map.new(components, &{&1.name, &1})

      broken = Map.new(broken)

      failed =
        for %{"component" => name, "props" => props} <- json["instances"] || [], reduce: [] do
          failed ->
            cond do
              Map.has_key?(components, name) ->
                heex(components[name], props, failed)

              Map.has_key?(broken, name) ->
                Mix.shell().info("<%!-- #{name}: its story fails, see above --%>")
                Enum.uniq(["#{name} (its story fails)" | failed])

              true ->
                Mix.shell().info("<%!-- #{name}: not a design-system component --%>")
                failed
            end
        end

      if failed != [],
        do: Mix.raise("No HEEx for the instances of #{failed |> Enum.reverse() |> Enum.join(", ")}")
    end

    def run(_args), do: Mix.raise("Usage: mix doop.heex FRAME_ID")

    # An instance whose value is no option of the story any more (one renamed or removed since
    # the design) gets no HEEx; the frame's other instances still do.
    defp heex(component, props, failed) do
      Mix.shell().info(Doop.heex(component, props))
      failed
    rescue
      error in ArgumentError ->
        Mix.shell().info("<%!-- #{component.name}: #{Exception.message(error)} --%>")
        Enum.uniq(["#{component.name} (#{Exception.message(error)})" | failed])
    end
  end
end
