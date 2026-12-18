if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule FirmowidWeb.Development.Doop.Check do
    @moduledoc """
    The fidelity check behind `mix doop.check`: every combination of every component, rendered by
    this code and by Doop, compared pixel by pixel.

      * This code's side: the combinations' HTML in fixed cells on a page with the app's built
        stylesheet and fonts, screenshotted by headless Chromium (`CHROMIUM`, else `chromium` on
        the PATH) with every network request refused.
      * Doop's side: an instance with the same props in the same cells, in a frame per component
        on the canvas (`Doop check: <Name>`, created or rewritten), from `get_frame_screenshot`.
      * The component's main, which Doop shows as its template is written: the template's root
        must carry every enum prop's default (`data-<prop>`).

    A cell passes when no pixel differs in any channel: both sides run Chromium, so the same
    markup and CSS give the same picture.
    """

    alias FirmowidWeb.Development.Doop
    alias FirmowidWeb.Development.Doop.Client
    alias FirmowidWeb.Development.Doop.Css
    alias Vix.Vips.Operation

    @width 640
    @height 96

    @type result :: %{
            component: String.t(),
            key: String.t(),
            diff: non_neg_integer(),
            pass: boolean(),
            image: String.t()
          }

    @doc "Checks the components, writing the screenshots, per-cell comparisons and matrix.md to `out`."
    @spec run(Client.t(), String.t(), [Doop.component()], Path.t()) :: [result()]
    # sobelow_skip ["Traversal.FileModule"]
    # A development task: `out` is the developer's own --out argument.
    def run(client, canvas, components, out) do
      File.mkdir_p!(Path.join(out, "cells"))
      chromium = chromium!()
      sheet = Doop.stylesheet()
      frames = frames(client, canvas)

      results =
        Enum.flat_map(components, fn component ->
          combinations = Doop.combinations(component)
          slug = Macro.underscore(component.name)
          phoenix = phoenix(component, combinations, chromium, Path.join(out, slug <> ".phoenix"))

          doop =
            doop(
              client,
              canvas,
              frames,
              component,
              combinations,
              sheet,
              Path.join(out, slug <> ".doop.png")
            )

          combinations
          |> Enum.with_index()
          |> Enum.map(fn {combination, i} ->
            compare(
              component.name,
              combination.key,
              phoenix,
              doop,
              i,
              Path.join([out, "cells", "#{slug}--#{file(combination.key)}.png"])
            )
          end)
          |> Enum.concat([main_root(client, canvas, component)])
        end)

      File.write!(Path.join(out, "matrix.md"), matrix(results))
      results
    end

    # Doop's main is the template as written, without the data-<prop> it sets on an instance's
    # root: the template's root must carry every enum prop's default, which the rules of classes
    # that depend on a prop select, or the main shows none of them.
    defp main_root(client, canvas, component) do
      %{json: %{"template" => template}} =
        Client.call!(client, "get_component", %{canvas_id: canvas, component: component.name})

      [{_tag, attrs, _children} | _rest] =
        template
        |> LazyHTML.from_fragment()
        |> LazyHTML.to_tree()
        |> Enum.filter(&match?({_, _, _}, &1))

      missing =
        for %{kind: kind, name: name, default: default} <- component.props,
            kind != :text,
            {"data-#{name}", to_string(default)} not in attrs,
            do: ~s(data-#{name}="#{default}")

      %{
        component: component.name,
        key:
          if(missing == [],
            do: "main's root",
            else: "main: the root lacks #{Enum.join(missing, " ")}"
          ),
        diff: length(missing),
        pass: missing == [],
        image: ""
      }
    end

    defp chromium! do
      System.get_env("CHROMIUM") || System.find_executable("chromium") ||
        Mix.raise("Set CHROMIUM to a Chromium or Chrome binary for this code's side of the check.")
    end

    defp cells(combinations, fun), do: Enum.map_join(combinations, &~s(<div class="fw-cell">#{fun.(&1)}</div>))

    defp cell_css(length),
      do:
        "body{margin:0;background:#fff}.fw-cell{display:flow-root;width:#{@width}px;height:#{@height}px;overflow:hidden}" <>
          "/* #{length} */"

    # sobelow_skip ["Traversal.FileModule", "CI.System"]
    # A development task: the paths are under the app's priv directory and the developer's --out
    # directory, and `chromium` is the browser the developer names in CHROMIUM, run without a shell.
    defp phoenix(component, combinations, chromium, base) do
      static = Application.app_dir(:firmowid, "priv/static")

      css =
        Regex.replace(
          ~r/url\((["']?)\//,
          File.read!(Path.join(static, "assets/app.css")),
          "url(\\1file://#{static}/"
        )

      html =
        ~s(<!DOCTYPE html><html lang="pl"><head><meta charset="utf-8"><style>#{css}</style><style>#{cell_css(length(combinations))}</style></head><body>#{cells(combinations, &Doop.render(component, &1.args))}</body></html>)

      File.write!(base <> ".html", html)
      png = base <> ".png"
      File.rm(png)

      {output, _status} =
        System.cmd(
          chromium,
          [
            "--headless",
            "--hide-scrollbars",
            "--no-first-run",
            "--disable-gpu",
            "--force-device-scale-factor=1",
            "--host-resolver-rules=MAP * ~NOTFOUND",
            "--user-data-dir=" <> Path.join(System.tmp_dir!(), "doop-check-chromium"),
            "--virtual-time-budget=5000",
            "--window-size=#{@width},#{length(combinations) * @height}",
            "--screenshot=" <> png,
            "file://" <> Path.expand(base <> ".html")
          ],
          stderr_to_stdout: true
        )

      File.exists?(png) || Mix.raise("Chromium wrote no screenshot: #{output}")
      png
    end

    defp frames(client, canvas) do
      %{json: json} = Client.call!(client, "get_canvas", %{canvas_id: canvas})
      Map.new(json["frames"] || [], &{&1["name"], &1["id"]})
    end

    # sobelow_skip ["Traversal.FileModule"]
    # A development task: `png` is under the developer's --out directory.
    defp doop(client, canvas, frames, component, combinations, sheet, png) do
      # The cells sit in what an app page gives them, so an inline component lands on the same baseline.
      html_css = Enum.map_join(Css.inherited(sheet), fn {name, value} -> "#{name}:#{value};" end)

      html =
        ~s(<!doctype html><html><head><meta charset="utf-8"><style>html{#{html_css}}#{cell_css(length(combinations))}</style></head><body>) <>
          cells(combinations, &instance(component, &1.args)) <> "</body></html>"

      name = "Doop check: #{component.name}"

      frame =
        case Map.fetch(frames, name) do
          {:ok, id} ->
            Client.call!(client, "set_frame_html", %{frame_id: id, html: html})

            Client.call!(client, "update_frame", %{
              frame_id: id,
              width: @width,
              height: length(combinations) * @height
            })

            id

          :error ->
            %{json: json} =
              Client.call!(client, "create_frame", %{
                canvas_id: canvas,
                name: name,
                html: html,
                width: @width,
                height: length(combinations) * @height
              })

            get_in(json, ["frame", "id"]) || json["id"]
        end

      %{images: [image | _rest]} =
        Client.call!(client, "get_frame_screenshot", %{frame_id: frame, delay_ms: 600})

      File.write!(png, image)
      png
    end

    defp instance(component, args) do
      attrs =
        Enum.map_join(args, fn {name, value} -> ~s( #{name}="#{escape(to_string(value))}") end)

      ~s(<doop-use component="#{component.name}"#{attrs}></doop-use>)
    end

    defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

    defp compare(name, key, phoenix, doop, i, path) do
      [a, b] =
        Enum.map(
          [phoenix, doop],
          &(&1 |> Image.open!() |> opaque() |> Image.crop!(0, i * @height, @width, @height))
        )

      mask =
        a
        |> Operation.subtract!(b)
        |> Operation.abs!()
        |> Operation.relational_const!(:VIPS_OPERATION_RELATIONAL_MORE, [0.0])
        |> Operation.bandbool!(:VIPS_OPERATION_BOOLEAN_OR)

      diff = round(Operation.avg!(mask) * @width * @height / 255)
      mask = Operation.cast!(Operation.bandjoin!([mask, mask, mask]), :VIPS_FORMAT_UCHAR)
      side = Operation.arrayjoin!([a, b, mask], across: 3, shim: 2, background: [136.0])
      Image.write!(side, path)
      %{component: name, key: key, diff: diff, pass: diff == 0, image: path}
    end

    defp opaque(image) do
      image =
        if Image.has_alpha?(image),
          do: Image.flatten!(image, background_color: :white),
          else: image

      Operation.cast!(image, :VIPS_FORMAT_UCHAR)
    end

    defp file(key), do: key |> String.replace(~r/[^a-zA-Z0-9]+/, "_") |> String.trim("_")

    defp matrix(results) do
      rows =
        Enum.map_join(
          results,
          "\n",
          &"| #{&1.component} | #{&1.key} | #{if &1.pass, do: "pass", else: "FAIL"} #{&1.diff} |"
        )

      passed = Enum.count(results, & &1.pass)

      """
      # Doop fidelity: #{passed}/#{length(results)} cells pass

      Pixels differing in any channel, per #{@width}x#{@height} cell; a cell passes at 0.

      | Component | Combination | Result |
      |---|---|---|
      #{rows}
      """
    end
  end
end
