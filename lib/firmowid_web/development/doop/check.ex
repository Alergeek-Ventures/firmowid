if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule FirmowidWeb.Development.Doop.Check do
    @moduledoc """
    The fidelity check behind `mix doop.check`: every combination of every component, rendered by
    this code and by Doop, compared pixel by pixel.

      * This code's side: the combinations' HTML in cells on a page with the app's built
        stylesheet, fonts and images, screenshotted by headless Chromium (`CHROMIUM`, else
        `chromium` on the PATH, with a profile of its own per run) with every network request
        refused. A component's cells are as tall as its tallest combination, measured on that
        page first.
      * Doop's side: an instance with the same props in cells of the same size, in a frame per
        component and width on the canvas (`Doop check: <Name> @<width>`, created or
        rewritten), from `get_frame_screenshot`.
      * The component's main, which Doop shows as the template is written, without data-<prop>
        on its root or data-doop-if applied (`main`): its root must carry every enum prop's
        default, and it must look like an instance without props in a frame like its own.

    Cells are as wide as the page a component is checked at (1280px by default, above the
    `md` and `lg` breakpoints; 390px for a phone), plus a margin all round for what a
    component paints outside its box. Both sides run no animation or transition, as Doop's
    screenshot takes no reduced-motion setting.

    A cell passes when no pixel differs in any channel: both sides run Chromium, so the same
    markup and CSS give the same picture. The main may differ by one level in a channel.
    """

    alias FirmowidWeb.Development.Doop
    alias FirmowidWeb.Development.Doop.Client
    alias FirmowidWeb.Development.Doop.Css
    alias FirmowidWeb.Development.Doop.Library
    alias Vix.Vips.Operation

    # Around each cell's content, so what a component paints outside its box (a shadow, an
    # outline) is compared too.
    @margin 16

    # Doop's main frame lays the main out in this much padding.
    @main_padding 24

    # The same on both sides: no animation runs and a transition shows its end.
    @still "*,::before,::after{animation:none!important;transition:none!important}"

    # Headless Chromium lays a page out and paints it in the window less its hidden browser UI
    # (87px in Chromium 156), which the measuring pass finds in a window this tall. The
    # screenshot's window leaves a viewport exactly as tall as the cells, as Doop's frame is:
    # Chromium rasterises some antialiased edges a shade differently in a taller viewport.
    @measure_window 1000

    @type result :: %{
            component: String.t(),
            key: String.t(),
            diff: non_neg_integer() | nil,
            pass: boolean(),
            image: String.t() | nil
          }

    @doc """
    Checks the components on a page `width` pixels wide, writing the screenshots, per-cell
    comparisons and matrix.md to `out`.
    """
    @spec run(Client.t(), String.t(), [Doop.component()], Path.t(), pos_integer()) :: [result()]
    # sobelow_skip ["Traversal.FileModule"]
    # A development task: `out` is the developer's own --out argument.
    def run(client, canvas, components, out, width) do
      File.mkdir_p!(Path.join(out, "cells"))

      profile =
        Path.join(
          System.tmp_dir!(),
          "doop-check-chromium-#{System.pid()}-#{System.unique_integer([:positive])}"
        )

      context = %{
        client: client,
        canvas: canvas,
        frames: frames(client, canvas),
        sheet: Doop.stylesheet(),
        chromium: {chromium!(), profile},
        out: out,
        width: width
      }

      try do
        results = Enum.flat_map(components, &check(&1, context))
        File.write!(Path.join(out, "matrix.md"), matrix(results, width))
        results
      after
        File.rm_rf(profile)
      end
    end

    defp check(component, context) do
      combinations = Doop.combinations(component)
      slug = Macro.underscore(component.name)
      base = Path.join(context.out, slug)
      {phoenix, height} = phoenix(component, combinations, context, base <> ".phoenix")
      doop = doop(context, component, combinations, height, base <> ".doop.png")
      {width, cell_height} = {cell_width(context.width), cell_height(height)}

      cells =
        combinations
        |> Enum.with_index()
        |> Enum.map(fn {combination, i} ->
          path = Path.join([context.out, "cells", "#{slug}--#{file(combination.key)}.png"])
          rect = {0, i * cell_height, width, cell_height}
          compare(component.name, combination.key, {phoenix, rect}, {doop, rect}, path, 0)
        end)

      cells ++ [main(context, component, height, base)]
    rescue
      # A story's own code may raise anything; the other components still get checked.
      error ->
        message = error |> Exception.message() |> String.replace(~r/\s+/, " ")

        [
          %{
            component: component.name,
            key: "error: " <> message,
            diff: nil,
            pass: false,
            image: nil
          }
        ]
    end

    defp chromium! do
      System.get_env("CHROMIUM") || System.find_executable("chromium") ||
        Mix.raise("Set CHROMIUM to a Chromium or Chrome binary for this code's side of the check.")
    end

    defp cells(combinations, fun), do: Enum.map_join(combinations, &~s(<div class="fw-cell">#{fun.(&1)}</div>))

    # Without a height the cells take their content's, for measuring.
    defp cell_css(width, nil), do: "#{@still}body{margin:0;background:#fff}.fw-cell{display:flow-root;width:#{width}px}"

    defp cell_css(width, height),
      do:
        "#{@still}body{margin:0;background:#fff}.fw-cell{display:flow-root;box-sizing:border-box;width:#{cell_width(width)}px;height:#{cell_height(height)}px;padding:#{@margin}px;overflow:hidden}"

    # A cell's size around content of this width and height.
    defp cell_width(width), do: width + 2 * @margin
    defp cell_height(height), do: height + 2 * @margin

    # The tallest cell, overflow included, once the fonts are in.
    @measure """
    <script>document.fonts.ready.then(() => { document.body.dataset.viewport = window.innerHeight; document.body.dataset.cellHeight = Math.max(1, ...Array.from(document.querySelectorAll(".fw-cell"), (cell) => Math.ceil(Math.max(cell.getBoundingClientRect().height, cell.scrollHeight)))) })</script>
    """

    # sobelow_skip ["Traversal.FileModule"]
    # A development task: the paths are under the app's priv directory and the developer's --out
    # directory.
    defp phoenix(component, combinations, %{chromium: chromium, width: width}, base) do
      static = Application.app_dir(:firmowid, "priv/static")

      # The app's own files, as the app serves them, from priv/static.
      css =
        Regex.replace(
          ~r/url\((["']?)\//,
          File.read!(Path.join(static, "assets/app.css")),
          "url(\\1file://#{static}/"
        )

      cells =
        Regex.replace(
          ~r/(<img\b[^>]*?\ssrc=")\//,
          cells(combinations, &Doop.render(component, &1.args)),
          "\\1file://#{static}/"
        )

      page = fn height, extra ->
        ~s(<!DOCTYPE html><html lang="pl"><head><meta charset="utf-8"><style>#{css}</style><style>#{cell_css(width, height)}</style></head><body>#{cells}#{extra}</body></html>)
      end

      File.write!(base <> ".measure.html", page.(nil, @measure))

      dom =
        chromium!(
          chromium,
          ["--window-size=#{cell_width(width)},#{@measure_window}", "--dump-dom"],
          base <> ".measure.html"
        )

      {height, browser_ui} =
        case {Regex.run(~r/data-cell-height="(\d+)"/, dom, capture: :all_but_first),
              Regex.run(~r/data-viewport="(\d+)"/, dom, capture: :all_but_first)} do
          {[height], [viewport]} ->
            {String.to_integer(height), @measure_window - String.to_integer(viewport)}

          _missing ->
            Mix.raise("Chromium measured no cell height for #{component.name}")
        end

      File.write!(base <> ".html", page.(height, ""))
      png = base <> ".png"
      File.rm(png)

      window =
        "--window-size=#{cell_width(width)},#{length(combinations) * cell_height(height) + browser_ui}"

      output = chromium!(chromium, [window, "--screenshot=" <> png], base <> ".html")
      File.exists?(png) || Mix.raise("Chromium wrote no screenshot: #{output}")
      {png, height}
    end

    # sobelow_skip ["CI.System"]
    # `chromium` is the browser the developer names in CHROMIUM, run without a shell on a page
    # under their --out directory.
    defp chromium!({chromium, profile}, args, page) do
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
            "--user-data-dir=" <> profile,
            "--virtual-time-budget=5000"
          ] ++ args ++ ["file://" <> Path.expand(page)],
          stderr_to_stdout: true
        )

      output
    end

    defp frames(client, canvas) do
      %{json: json} = Client.call!(client, "get_canvas", %{canvas_id: canvas})
      Map.new(json["frames"] || [], &{&1["name"], &1["id"]})
    end

    defp doop(context, component, combinations, height, png) do
      %{sheet: sheet, width: width} = context

      # The cells sit in what an app page gives them, so an inline component lands on the same baseline.
      html_css = Enum.map_join(Css.inherited(sheet), fn {name, value} -> "#{name}:#{value};" end)

      html =
        ~s(<!doctype html><html><head><meta charset="utf-8"><style>html{#{html_css}}#{cell_css(width, height)}</style></head><body>) <>
          cells(combinations, &instance(component, &1.args)) <> "</body></html>"

      size = %{width: cell_width(width), height: length(combinations) * cell_height(height)}
      frame = put_frame(context, "Doop check: #{component.name} @#{width}", html, size)
      screenshot(context, frame, png)
    end

    # A frame of the check's on the canvas, created or rewritten.
    defp put_frame(%{client: client, canvas: canvas, frames: frames}, name, html, size) do
      case Map.fetch(frames, name) do
        {:ok, id} ->
          Client.call!(client, "set_frame_html", %{frame_id: id, html: html})
          Client.call!(client, "update_frame", Map.put(size, :frame_id, id))
          id

        :error ->
          %{json: json} =
            Client.call!(
              client,
              "create_frame",
              Map.merge(size, %{canvas_id: canvas, name: name, html: html})
            )

          get_in(json, ["frame", "id"]) || json["id"]
      end
    end

    # sobelow_skip ["Traversal.FileModule"]
    # A development task: `png` is under the developer's --out directory.
    defp screenshot(%{client: client}, frame, png) do
      %{images: [image | _rest]} =
        Client.call!(client, "get_frame_screenshot", %{frame_id: frame, delay_ms: 600})

      File.write!(png, image)
      png
    end

    # The main, the template as written on the Components page: what Doop shows of a component
    # before an instance sets its props. Doop sets data-<prop> on an instance's root only and
    # applies no data-doop-if to the main, so the template's root must carry every enum prop's
    # default, and with it the main must look like an instance without props: one in a frame of
    # the same size and document as the main's own (Doop's padding, no app page around it),
    # `Doop check: <Name> main @<width>`. The main is pictured from a copy of the document Doop
    # shows it in, alone (`Doop.Library.main_document/2`: its board's head, its own markup) and
    # without Doop's component markers, `Doop check: <Name> main copy @<width>`: Doop renders it
    # as plain HTML, as it does the main, and the copy takes the still CSS, which the main's own
    # frame could only take as an edit of the component. Doop draws some antialiased edges of the
    # two a level apart (a checkbox's rounded corners), so a channel may differ by one.
    defp main(%{client: client, canvas: canvas, width: width} = context, component, height, base) do
      %{json: %{"template" => template, "main_frame_id" => main, "id" => id}} =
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

      if missing == [] do
        size = %{width: width + 2 * @main_padding, height: height + 2 * @main_padding}

        html =
          ~s(<!doctype html><html><head><meta charset="utf-8"><style>#{@still}</style></head><body style="margin:0;padding:#{@main_padding}px;background:transparent"><doop-use component="#{component.name}"></doop-use></body></html>)

        instance =
          screenshot(
            context,
            put_frame(context, "Doop check: #{component.name} main @#{width}", html, size),
            base <> ".instance.png"
          )

        %{json: %{"html" => main_html}} = Client.call!(client, "get_frame", %{frame_id: main})

        copy =
          main_html
          |> Library.main_document(id)
          |> String.replace(~r/ data-doop-(component|component-source|part)="[^"]*"/, "")
          |> String.replace("</head>", "<style>#{@still}</style></head>", global: false)

        main =
          screenshot(
            context,
            put_frame(context, "Doop check: #{component.name} main copy @#{width}", copy, size),
            base <> ".main.png"
          )

        path = Path.join([context.out, "cells", "#{Macro.underscore(component.name)}--main.png"])
        rect = {0, 0, size.width, size.height}
        compare(component.name, "main", {instance, rect}, {main, rect}, path, 1)
      else
        %{
          component: component.name,
          key: "main: the root lacks #{Enum.join(missing, " ")}",
          diff: length(missing),
          pass: false,
          image: nil
        }
      end
    end

    defp instance(component, args) do
      attrs =
        Enum.map_join(args, fn {name, value} -> ~s( #{name}="#{escape(to_string(value))}") end)

      ~s(<doop-use component="#{component.name}"#{attrs}></doop-use>)
    end

    defp escape(text), do: text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

    # The two screenshots' regions, each {png, {x, y, width, height}}, pixel by pixel: a pixel
    # differs when a channel differs by more than `tolerance`.
    defp compare(name, key, phoenix, doop, path, tolerance) do
      [a, b] =
        Enum.map([phoenix, doop], fn {png, {x, y, width, height}} ->
          png |> Image.open!() |> opaque() |> Image.crop!(x, y, width, height)
        end)

      {_png, {_x, _y, cell_width, cell_height}} = phoenix

      mask =
        a
        |> Operation.subtract!(b)
        |> Operation.abs!()
        |> Operation.relational_const!(:VIPS_OPERATION_RELATIONAL_MORE, [tolerance / 1])
        |> Operation.bandbool!(:VIPS_OPERATION_BOOLEAN_OR)

      diff = round(Operation.avg!(mask) * cell_width * cell_height / 255)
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

    defp matrix(results, width) do
      rows =
        Enum.map_join(
          results,
          "\n",
          &"| #{&1.component} | #{&1.key} | #{if &1.pass, do: "pass", else: "FAIL"} #{&1.diff} |"
        )

      passed = Enum.count(results, & &1.pass)

      """
      # Doop fidelity: #{passed}/#{length(results)} cells pass

      Pixels differing in any channel, per cell (#{width}px wide and as tall as the component's
      tallest combination, plus a #{@margin}px margin all round); a cell passes at 0.

      | Component | Combination | Result |
      |---|---|---|
      #{rows}
      """
    end
  end
end
