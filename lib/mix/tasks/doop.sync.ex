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
    font library (`data-fw-fonts`), except a family Doop serves itself. A personal canvas designs
    with its owner's font library, which only the owner can add to: synced by someone else (CI's
    bot), a family the library has is taken as it is, with a warning, and a component with a
    family it lacks fails, naming the files the owner is to upload in Doop's Settings → Fonts.

    The mains then go in boards, one per category, on the canvas's Components page
    (`FirmowidWeb.Development.Doop.Library`): a new component lands in its category's board, one
    whose category changed moves, and a main of its own frame (an earlier sync's) moves into its
    board, the component, its revision and its instances unchanged. Only the components synced
    move; the others stay where they are. The library canvas and its boards are the generator's:
    designers work in canvases of their own, with instances of these components.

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
    alias FirmowidWeb.Development.Doop.Library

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

      for %{name: name} <- components,
          Doop.category(name) == "Other",
          do: Mix.shell().info("#{name} warning: no category in Doop's @categories; its board is Other")

      failed =
        failed ++
          for component <- components,
              message = sync(component, target, sheet),
              do: {component.name, message}

      failed =
        failed ++ arrange(target, Enum.reject(components, &List.keymember?(failed, &1.name, 0)))

      for {name, message} <- failed, do: Mix.shell().error("#{name} FAILED: #{message}")

      if failed != [],
        do: Mix.raise("#{length(failed)} components failed: #{Enum.map_join(failed, ", ", &elem(&1, 0))}")
    end

    defp arrange(:dry_run, _components), do: []
    defp arrange(_doop, []), do: []

    # The mains in their categories' boards (Doop.Library), once every component is synced.
    defp arrange(%{client: client, canvas: canvas}, components) do
      for line <- Library.arrange(client, canvas, Enum.map(components, & &1.name)),
          do: Mix.shell().info("Layout: " <> line)

      []
    rescue
      error in Client.Error -> [{"Layout", Exception.message(error)}]
    end

    # The canvas and the fonts it has: the families Doop serves itself and those in its library.
    defp doop(client, canvas) do
      %{json: json} = Client.call!(client, "get_canvas", %{canvas_id: canvas})

      %{
        client: client,
        canvas: canvas,
        web_fonts: json["webFonts"] || [],
        # By Doop's familyKey: CSS matches family names case-insensitively.
        library: Enum.map(json["fonts"] || [], &family_key(&1["family"]))
      }
    end

    # Nil when the component is synced, else what failed.
    defp sync(component, target, sheet) do
      with {:ok, definition} <- Doop.build(component, sheet),
           {:ok, status, notes} <- upsert(target, component.name, definition) do
        Mix.shell().info("#{component.name} #{status} #{definition.hash} #{Doop.signature(component)}")

        for warning <- definition.warnings ++ notes,
            do: Mix.shell().info("  warning: " <> warning)

        nil
      else
        {:error, message} -> message
      end
    end

    defp upsert(:dry_run, _name, _definition), do: {:ok, "ok", []}

    # Doop's refusal of one component (an invalid prop name, a refused upload) is that component's
    # failure, and so is a request that fails (refused, timed out, answered 429 by Doop's rate
    # limit): the other components still sync.
    defp upsert(%{client: client, canvas: canvas} = doop, name, definition) do
      case Client.call(client, "get_component", %{canvas_id: canvas, component: name}) do
        {:ok, %{json: %{"template" => template, "rev" => rev} = json}} ->
          # A component that lost its main (a sync stopped mid-move) gets one again by an update.
          if json["main_frame_id"] &&
               Regex.run(~r/data-fw-gen="([^"]+)"/, template, capture: :all_but_first) == [
                 definition.hash
               ] do
            {:ok, "unchanged", []}
          else
            with {:ok, body, notes} <- body(doop, definition, template),
                 {:ok, status} <-
                   write(
                     client,
                     "update_component",
                     Map.merge(body, %{component: name, expected_rev: rev}),
                     "updated"
                   ),
                 do: {:ok, status, notes}
          end

        {:error, message} ->
          # Doop answers a missing component with "no component “Name” on this canvas".
          if String.contains?(message, "no component “#{name}” on this canvas") do
            with {:ok, body, notes} <- body(doop, definition, ""),
                 {:ok, status} <-
                   write(
                     client,
                     "create_component",
                     Map.merge(body, %{name: name, auto_props: false, width: 640, height: 160}),
                     "created"
                   ),
                 do: {:ok, status, notes}
          else
            {:error, "Doop get_component: #{message}"}
          end
      end
    rescue
      error in Client.Error -> {:error, Exception.message(error)}
    end

    defp body(%{client: client, canvas: canvas} = doop, definition, template) do
      with {:ok, html} <- with_asset_urls(client, canvas, definition, template),
           {:ok, notes} <- upload_fonts(doop, definition, template) do
        {:ok,
         definition
         |> Map.take([:css, :props, :description, :code])
         |> Map.merge(%{html: html, canvas_id: canvas}), notes}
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
    # component's last version the same file, by its hash (data-fw-fonts). Doop's answer tells
    # whether this account may add to the library: get_canvas names neither the canvas's owner
    # nor who is asking.
    defp upload_fonts(doop, definition, template) do
      last =
        case Regex.run(~r/data-fw-fonts="([^"]*)"/, template, capture: :all_but_first) do
          [hashes] -> String.split(hashes)
          nil -> []
        end

      definition.fonts
      |> Enum.reject(
        &(&1.family in doop.web_fonts or
            (family_key(&1.family) in doop.library and &1.hash in last))
      )
      |> Enum.reduce_while({[], []}, fn font, {notes, missing} ->
        case Client.upload_font(doop.client, doop.canvas, font) do
          :ok -> {:cont, {notes, missing}}
          {:error, message} -> owner_library(message, font, doop.library, {notes, missing})
        end
      end)
      |> uploaded_fonts()
    end

    defp uploaded_fonts({:error, message}), do: {:error, message}
    defp uploaded_fonts({notes, []}), do: {:ok, Enum.reverse(notes)}

    defp uploaded_fonts({_notes, missing}) do
      files = missing |> Enum.reverse() |> Enum.map_join(", ", &static_path/1)

      {:error,
       "the canvas designs with its owner's font library, which this account cannot add to, " <>
         "and the library lacks a font: its owner is to upload #{files} in Doop's Settings → Fonts " <>
         "(only these: another subset of a face would replace its file)"}
    end

    @owner_library "this personal canvas uses its owner's font library"

    defp owner_library(message, font, library, {notes, missing}) do
      cond do
        not String.contains?(message, @owner_library) ->
          {:halt, {:error, message}}

        family_key(font.family) in library ->
          note =
            "#{font.family} comes from the owner's font library, which this account cannot add to, " <>
              "and may differ from #{static_path(font)}: when that file changes, the canvas's owner " <>
              "uploads it again in Doop's Settings → Fonts"

          {:cont, {[note | notes], missing}}

        true ->
          {:cont, {notes, [font | missing]}}
      end
    end

    defp family_key(family), do: family |> String.trim() |> String.downcase()

    defp static_path(font), do: Path.relative_to(font.path, Application.app_dir(:firmowid))

    defp uploaded_url({:ok, url}, hash, urls), do: {:cont, {:ok, Map.put(urls, hash, url)}}
    defp uploaded_url({:error, message}, _hash, _urls), do: {:halt, {:error, message}}
  end
end
