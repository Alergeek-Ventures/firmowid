if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule FirmowidWeb.Development.Doop.Library do
    @moduledoc """
    The library canvas's Components page laid out the way a design-system library is: a board per
    category (`FirmowidWeb.Development.Doop.category/1`), the boards in a column in category
    order, each a Doop frame with the category's name over its components' mains, wrapped several
    to a row.

    A component's main is markup in a frame's HTML, and Doop lets it live in any frame, several to
    a frame: `update_component` rewrites it where it stands, and its CSS is that frame's
    `<style data-doop-component-source>` block. A main moves by leaving its frame first and being
    written into its board afterwards as Doop stored it, parts and CSS block and all: Doop then
    keeps the component, its revision and every instance of it, on this canvas or another, and
    only notes where its main is. Written the other way round, the board would hold a copy of a
    main, which Doop makes an instance. Only the components a sync names move: the others stay
    where they are. A board is rewritten only when its components or its look (`@version`)
    change, so a sync with nothing to move writes nothing but the boards' size and place.
    """

    alias FirmowidWeb.Development.Doop
    alias FirmowidWeb.Development.Doop.Client

    # The boards' look: a change rewrites every board once.
    @version "1"
    @board_width 1600
    @gap 160

    @style """
    .fw-board{margin:0;padding:64px;background:#f4f4f5;color:#18181b;font-family:Geist,ui-sans-serif,system-ui,sans-serif}
    .fw-board-title{margin:0 0 40px;font-size:40px;line-height:1.1;font-weight:600;letter-spacing:-0.02em}
    .fw-board-grid{display:flex;flex-wrap:wrap;gap:32px;align-items:flex-start}
    .fw-board-cell{box-sizing:border-box;min-width:280px;max-width:100%;padding:24px;background:#fff;border:1px solid #e4e4e7;border-radius:16px}
    .fw-board-name{margin:0 0 20px;font-size:14px;line-height:20px;font-weight:500;color:#52525b}
    """

    @doc """
    Puts the mains of `names`, components on the canvas, in their categories' boards, and the
    boards in their column. Returns a line per change made, none when the page already is so.
    """
    @spec arrange(Client.t(), String.t(), [String.t()]) :: [String.t()]
    def arrange(client, canvas, names) do
      page = components_page(client, canvas)
      frames = page_frames(client, canvas, page)
      html = frames |> Map.keys() |> Map.new(&{&1, frame_html(client, &1)})
      boards = for {id, %{"name" => name}} <- frames, board?(html[id]), into: %{}, do: {name, id}
      board_category = Map.new(boards, fn {category, id} -> {id, category} end)

      {named, html} = read_mains(client, canvas, names, html)

      # Only the mains of `names` go to their categories' boards: the others stay where they are.
      ids = MapSet.new(named, & &1.id)
      mains = Map.merge(board_mains(boards, html), Map.new(named, &{&1.id, &1}))

      home = fn main ->
        if MapSet.member?(ids, main.id),
          do: Doop.category(main.name),
          else: board_category[main.frame]
      end

      wanted = mains |> Map.values() |> Enum.group_by(home)
      moving = for main <- named, boards[home.(main)] != main.frame, do: main

      # First every main that moves leaves its frame, then the boards take theirs.
      {left, html} =
        for {frame, leaving} <- Enum.group_by(moving, & &1.frame), reduce: {[], html} do
          {lines, html} ->
            {line, written} = leave(client, frame, html[frame], leaving, mains, board_category)
            {lines ++ line, Map.put(html, frame, written)}
        end

      written =
        for category <- Enum.uniq(Doop.categories() ++ Map.keys(wanted)),
            members = wanted |> Map.get(category, []) |> Enum.sort_by(& &1.name),
            members != [],
            not current?(html[boards[category]], category, members) do
          write_board(client, canvas, page, boards[category], category, members)
        end

      emptied =
        for {category, id} <- boards, not Map.has_key?(wanted, category) do
          Client.call!(client, "delete_frame", %{frame_id: id})
          "#{category}: board deleted, no component left in it"
        end

      left ++ written ++ emptied ++ place(client, canvas, page)
    end

    @doc """
    The document Doop shows one main in, as it would on a frame of its own: the head of the frame
    it lives in (its CSS block among others) and the main's markup, table scaffold and all.
    """
    @spec main_document(String.t(), String.t()) :: String.t()
    def main_document(html, id) do
      doc = LazyHTML.from_document(html)
      head = doc |> LazyHTML.query("head") |> LazyHTML.child_nodes() |> LazyHTML.to_html()

      ~s(<!doctype html><html><head>#{head}</head><body style="margin:0;padding:24px;background:transparent">) <>
        piece(doc, id) <> "</body></html>"
    end

    defp components_page(client, canvas) do
      %{json: %{"pages" => pages}} = Client.call!(client, "get_canvas", %{canvas_id: canvas})

      case Enum.find(pages, &(&1["name"] == "Components")) do
        %{"id" => id} -> id
        nil -> raise Client.Error, "the canvas has no Components page, so no component either"
      end
    end

    defp page_frames(client, canvas, page) do
      %{json: json} = Client.call!(client, "get_canvas", %{canvas_id: canvas, page_id: page})

      for %{"pageId" => ^page} = frame <- json["frames"] || [],
          into: %{},
          do: {frame["id"], frame}
    end

    defp frame_html(_client, nil), do: ""

    defp frame_html(client, frame) do
      %{json: %{"html" => html}} = Client.call!(client, "get_frame", %{frame_id: frame})
      html
    end

    # A board is a frame whose body is the one board_html/2 writes.
    defp board?(html), do: html |> LazyHTML.from_document() |> LazyHTML.query("body[data-fw-board]") |> Enum.count() > 0

    # The mains the boards hold, by component id: their names are the cells'.
    defp board_mains(boards, html) do
      for {_category, frame} <- boards,
          {name, [id]} <- cells(html[frame]),
          into: %{},
          do: {id, main(name, id, frame, html[frame])}
    end

    # A board's cells in order: each one's name and the id of the main it holds, if any.
    defp cells(html) do
      for cell <- html |> LazyHTML.from_document() |> LazyHTML.query("[data-fw-cell]") do
        main =
          cell
          |> LazyHTML.query("[data-doop-component]")
          |> LazyHTML.attribute("data-doop-component")

        {cell |> LazyHTML.attribute("data-fw-cell") |> hd(), main}
      end
    end

    # The mains of `names` and the frames they are in, on this page or another, all read before
    # anything is written, each main found in its frame once.
    defp read_mains(client, canvas, names, html) do
      sources =
        for name <- names do
          %{json: json} =
            Client.call!(client, "get_component", %{canvas_id: canvas, component: name})

          frame =
            json["main_frame_id"] || raise Client.Error, "#{name} has no main on the canvas"

          {name, json["id"], frame}
        end

      html = Enum.reduce(sources, html, &holding(client, &2, &1))

      for {name, id, frame} <- sources,
          markers(html[frame], id) != 1,
          do: raise(Client.Error, mislaid(name, id, frame, html[frame]))

      {for({name, id, frame} <- sources, do: main(name, id, frame, html[frame])), html}
    end

    # The frames' HTML with the one a main is in, read again once if the main is not in it once:
    # a sync running alongside may have moved it since Doop said where it was.
    defp holding(client, html, {name, id, frame}) do
      html = Map.put_new_lazy(html, frame, fn -> frame_html(client, frame) end)

      if markers(html[frame], id) == 1 do
        html
      else
        again = frame_html(client, frame)
        if markers(again, id) != 1, do: raise(Client.Error, mislaid(name, id, frame, again))
        Map.put(html, frame, again)
      end
    end

    defp markers(html, id),
      do: html |> LazyHTML.from_document() |> LazyHTML.query(~s([data-doop-component="#{id}"])) |> Enum.count()

    defp mislaid(name, id, frame, html),
      do:
        "#{name}: Doop puts its main in frame #{frame}, which holds it #{markers(html, id)} times, " <>
          "not once (a sync running alongside?); the library canvas was left as it was"

    # A main as it stands in its frame: its markup, its CSS block.
    defp main(name, id, frame, html) do
      doc = LazyHTML.from_document(html)

      css =
        doc
        |> LazyHTML.query(~s(style[data-doop-component-source="#{id}"]))
        |> LazyHTML.to_html()

      %{name: name, id: id, frame: frame, markup: piece(doc, id), css: css}
    end

    # A main's markup: its board cell's stage, or in a frame of its own the body's children that
    # hold it (a table part's scaffold with it), not whatever else the frame shows.
    defp piece(doc, id) do
      holds? = &(&1 |> LazyHTML.query(~s([data-doop-component="#{id}"])) |> Enum.count() > 0)
      stage = doc |> LazyHTML.query("[data-fw-stage]") |> Enum.find(holds?)

      nodes =
        if stage,
          do: LazyHTML.child_nodes(stage),
          else: doc |> LazyHTML.query("body") |> LazyHTML.child_nodes() |> Enum.filter(holds?)

      nodes |> Enum.map_join(&LazyHTML.to_html/1) |> String.trim()
    end

    # A frame loses the mains that move out: a board is written with the rest, a main's own frame
    # deleted once nothing is left in it. Returns the frame's HTML as written.
    defp leave(client, frame, html, leaving, mains, board_category) do
      ids = Enum.map(leaving, & &1.id)

      case board_category do
        %{^frame => category} ->
          kept = for {_id, main} <- mains, main.frame == frame, main.id not in ids, do: main
          written = board_html(category, Enum.sort_by(kept, & &1.name))
          write(client, frame, written)
          {["#{category}: #{Enum.map_join(leaving, ", ", & &1.name)} moved out"], written}

        %{} ->
          written =
            html
            |> LazyHTML.from_document()
            |> LazyHTML.to_tree()
            |> without(ids)
            |> LazyHTML.Tree.to_html()

          write(client, frame, written)
          doc = LazyHTML.from_document(written)

          if Enum.empty?(LazyHTML.query(doc, "body *")) and
               doc |> LazyHTML.query("body") |> LazyHTML.text() |> String.trim() == "",
             do: Client.call!(client, "delete_frame", %{frame_id: frame})

          {[], written}
      end
    end

    defp without(nodes, ids) do
      for node <- nodes,
          not match?({_tag, _attrs, _children}, node) or
            not Enum.any?(ids, &({"data-doop-component", &1} in elem(node, 1))) do
        case node do
          {tag, attrs, children} -> {tag, attrs, without(children, ids)}
          other -> other
        end
      end
    end

    defp current?(nil, _category, _members), do: false

    defp current?(html, category, members) do
      body = html |> LazyHTML.from_document() |> LazyHTML.query("body")

      LazyHTML.attribute(body, "data-fw-layout") == [@version] and
        LazyHTML.attribute(body, "data-fw-board") == [category] and
        cells(html) == Enum.map(members, &{&1.name, [&1.id]})
    end

    # A new board is created as one, without its mains, so that a sync stopped before it is
    # filled finds it next time.
    defp write_board(client, canvas, page, nil, category, members) do
      %{json: json} =
        Client.call!(client, "create_frame", %{
          canvas_id: canvas,
          pageId: page,
          name: category,
          width: @board_width,
          height: 400,
          html: board_html(category, [])
        })

      write_board(
        client,
        canvas,
        page,
        get_in(json, ["frame", "id"]) || json["id"],
        category,
        members
      )
    end

    defp write_board(client, _canvas, _page, frame, category, members) do
      write(client, frame, board_html(category, members))
      "#{category}: #{Enum.map_join(members, ", ", & &1.name)}"
    end

    defp write(client, frame, html), do: Client.call!(client, "set_frame_html", %{frame_id: frame, html: html})

    defp board_html(category, members) do
      title = LazyHTML.html_escape(category)

      cells =
        Enum.map_join(members, "\n", fn main ->
          name = LazyHTML.html_escape(main.name)

          ~s(<section class="fw-board-cell" data-fw-cell="#{name}"><p class="fw-board-name">#{name}</p>) <>
            ~s(<div data-fw-stage>#{main.markup}</div></section>)
        end)

      ~s(<!doctype html><html><head><meta charset="utf-8"><style data-fw-board-style>\n#{@style}</style>\n) <>
        Enum.map_join(members, "\n", & &1.css) <>
        ~s(\n</head><body class="fw-board" data-fw-board="#{title}" data-fw-layout="#{@version}">) <>
        ~s(<h1 class="fw-board-title">#{title}</h1><div class="fw-board-grid">\n#{cells}\n</div></body></html>)
    end

    # The boards at their width and fitted to their content's height, which a component's update
    # changes too, and in a column, in category order; the page's other frames aside.
    defp place(client, canvas, page) do
      order = Doop.categories()

      boards =
        client
        |> page_frames(canvas, page)
        |> Map.values()
        |> Enum.filter(&board?(frame_html(client, &1["id"])))
        |> Enum.sort_by(&(Enum.find_index(order, fn category -> category == &1["name"] end) || length(order)))

      {lines, _y} =
        Enum.flat_map_reduce(boards, 0, fn frame, y ->
          %{json: json} =
            Client.call!(client, "update_frame", %{
              frame_id: frame["id"],
              width: @board_width,
              fit_to_content: "height"
            })

          fitted = Map.get(json, "frame", json)
          size = {fitted["width"], fitted["height"]}

          resized =
            if size == {frame["width"], frame["height"]},
              do: [],
              else: ["#{frame["name"]}: board sized #{elem(size, 0)}×#{elem(size, 1)}"]

          moved =
            if frame["x"] == 0 and frame["y"] == y,
              do: [],
              else: [move(client, frame, y)]

          {resized ++ moved, y + fitted["height"] + @gap}
        end)

      lines
    end

    defp move(client, frame, y) do
      Client.call!(client, "update_frame", %{frame_id: frame["id"], x: 0, y: y})
      "#{frame["name"]}: board placed at y #{y}"
    end
  end
end
