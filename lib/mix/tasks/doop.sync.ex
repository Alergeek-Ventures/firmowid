if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule Mix.Tasks.Doop.Sync do
    @shortdoc "Generates Doop components from the design-system stories"
    @moduledoc """
    Generates a static Doop component from each story in `storybook/components/` and creates or
    updates it on a Doop canvas (development only). See `FirmowidWeb.Development.Doop` for the
    story convention and `FirmowidWeb.Development.Doop.Generator` for how a component is built.

    A component whose generated content did not change is left alone (its root carries the
    content hash as `data-fw-gen`), so a run with no code change updates nothing. The CSS comes
    from `priv/static/assets/app.css`, which the dev server's watcher keeps built. The images a
    component shows are uploaded to Doop when it is created or changed, unless its last version
    already has them (`data-fw-asset`), and so are the app's fonts its CSS names into the canvas's
    font library (`data-fw-fonts`), except a family Doop serves itself.

    A story that fails to load or to generate is reported and the others go on; the task then
    fails, naming them, and their components on Doop stay as they were.

    ## Usage

        DOOP_KEY=... mix doop.sync --canvas CANVAS_ID [Name ...]
        mix doop.sync --dry-run [Name ...]

    `--dry-run` generates every component without Doop and prints its props, combinations and
    warnings, or what failed. `DOOP_URL` names another Doop than https://doop.alergeek.cloud.
    """

    use Mix.Task

    alias FirmowidWeb.Development.Doop
    alias FirmowidWeb.Development.Doop.Client
    alias FirmowidWeb.Development.Doop.Generator

    @requirements ["app.config"]

    @impl Mix.Task
    def run(args) do
      {options, names} = OptionParser.parse!(args, strict: [canvas: :string, dry_run: :boolean])

      {:ok, _started} = Application.ensure_all_started([:req, :phoenix_storybook])
      Doop.ensure_polish!()

      target =
        cond do
          options[:dry_run] ->
            :dry_run

          options[:canvas] ->
            doop(Client.connect(), options[:canvas])

          true ->
            Mix.raise("Pass the Doop canvas: mix doop.sync --canvas CANVAS_ID (or --dry-run)")
        end

      {components, failed} = Doop.components(names)
      sheet = Doop.stylesheet()

      failed =
        failed ++
          for component <- components,
              message = sync(component, target, sheet),
              do: {component.name, message}

      for {name, message} <- failed, do: Mix.shell().error("#{name} FAILED: #{message}")

      if failed != [],
        do: Mix.raise("#{length(failed)} components failed: #{Enum.map_join(failed, ", ", &elem(&1, 0))}")
    end

    # The canvas and the fonts it has: the families Doop serves itself and those in its library.
    defp doop(client, canvas) do
      %{json: json} = Client.call!(client, "get_canvas", %{canvas_id: canvas})

      %{
        client: client,
        canvas: canvas,
        web_fonts: json["webFonts"] || [],
        library: Enum.map(json["fonts"] || [], & &1["family"])
      }
    end

    # Nil when the component is synced, else what failed.
    defp sync(component, target, sheet) do
      with {:ok, definition} <- Doop.build(component, sheet),
           {:ok, status} <- upsert(target, component.name, definition) do
        Mix.shell().info("#{component.name} #{status} #{definition.hash} #{Doop.signature(component)}")

        for warning <- definition.warnings, do: Mix.shell().info("  warning: " <> warning)
        nil
      else
        {:error, message} -> message
      end
    end

    defp upsert(:dry_run, _name, _definition), do: {:ok, "ok"}

    # Doop's refusal of one component (an invalid prop name, a refused upload) is that component's
    # failure, and so is a request that fails (refused, timed out, answered 429 by Doop's rate
    # limit): the other components still sync.
    defp upsert(%{client: client, canvas: canvas} = doop, name, definition) do
      case Client.call(client, "get_component", %{canvas_id: canvas, component: name}) do
        {:ok, %{json: %{"template" => template, "rev" => rev}}} ->
          if Regex.run(~r/data-fw-gen="([^"]+)"/, template, capture: :all_but_first) == [
               definition.hash
             ] do
            {:ok, "unchanged"}
          else
            with {:ok, body} <- body(doop, definition, template),
                 do:
                   write(
                     client,
                     "update_component",
                     Map.merge(body, %{component: name, expected_rev: rev}),
                     "updated"
                   )
          end

        {:error, message} ->
          # Doop answers a missing component with "no component “Name” on this canvas".
          if String.contains?(message, "no component “#{name}” on this canvas") do
            with {:ok, body} <- body(doop, definition, ""),
                 do:
                   write(
                     client,
                     "create_component",
                     Map.merge(body, %{name: name, auto_props: false, width: 640, height: 160}),
                     "created"
                   )
          else
            {:error, "Doop get_component: #{message}"}
          end
      end
    rescue
      error in Client.Error -> {:error, Exception.message(error)}
    end

    defp body(%{client: client, canvas: canvas} = doop, definition, template) do
      with {:ok, html} <- with_asset_urls(client, canvas, definition, template),
           :ok <- upload_fonts(doop, definition, template) do
        {:ok,
         definition
         |> Map.take([:css, :props, :description, :code])
         |> Map.merge(%{html: html, canvas_id: canvas})}
      end
    end

    defp write(client, tool, body, status) do
      case Client.call(client, tool, body) do
        {:ok, _result} -> {:ok, status}
        {:error, message} -> {:error, "Doop #{tool}: #{message}"}
      end
    end

    # Doop refuses data: URIs, so an image is uploaded once and found again in the component's
    # last template by its content hash, both read from the same img.
    defp with_asset_urls(client, canvas, definition, template) do
      uploaded =
        for img <-
              template |> LazyHTML.from_fragment() |> LazyHTML.query("img[data-fw-asset][src]"),
            into: %{},
            do: {hd(LazyHTML.attribute(img, "data-fw-asset")), hd(LazyHTML.attribute(img, "src"))}

      definition.assets
      |> Enum.uniq_by(& &1.hash)
      |> Enum.reduce_while({:ok, uploaded}, fn asset, {:ok, urls} ->
        if Map.has_key?(urls, asset.hash),
          do: {:cont, {:ok, urls}},
          else: uploaded_url(Client.upload(client, canvas, asset.path), asset.hash, urls)
      end)
      |> case do
        {:ok, urls} -> {:ok, Generator.with_asset_urls(definition.html, urls)}
        {:error, message} -> {:error, message}
      end
    end

    # A font goes into the canvas's font library unless Doop serves the family itself (Geist, from
    # Google Fonts, with every unicode-range subset) or the library has the family and the
    # component's last version the same file, by its hash (data-fw-fonts).
    defp upload_fonts(doop, definition, template) do
      last =
        case Regex.run(~r/data-fw-fonts="([^"]*)"/, template, capture: :all_but_first) do
          [hashes] -> String.split(hashes)
          nil -> []
        end

      definition.fonts
      |> Enum.reject(&(&1.family in doop.web_fonts or (&1.family in doop.library and &1.hash in last)))
      |> Enum.reduce_while(:ok, fn font, :ok ->
        case Client.upload_font(doop.client, doop.canvas, font) do
          :ok -> {:cont, :ok}
          error -> {:halt, error}
        end
      end)
    end

    defp uploaded_url({:ok, url}, hash, urls), do: {:cont, {:ok, Map.put(urls, hash, url)}}
    defp uploaded_url({:error, message}, _hash, _urls), do: {:halt, {:error, message}}
  end
end
