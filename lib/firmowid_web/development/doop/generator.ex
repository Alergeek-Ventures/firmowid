if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule FirmowidWeb.Development.Doop.Generator do
    @moduledoc """
    A static Doop component from this code's render of every prop combination
    (`FirmowidWeb.Development.Doop.combinations/1`), using Doop's own mechanisms only.

      * Markup: the combinations' trees aligned position by position. Nodes at a position with
        the same own markup (tag and attributes, classes aside) are one template node, whose
        children are aligned in turn: by index where every combination has as many, else along
        their most similar common subsequence (same markup, then same own markup, then same
        tag), merged in an order of the combinations' own so the story's prop order does not
        matter. An attribute that varies but follows one prop is bound to it
        (`data-doop-prop="disabled:disabled"`) rather than told apart. Nodes whose own markup
        differs become one alternative each, kept by `data-doop-if` on the one prop that
        decides between them (absent is an alternative too); where no prop does alone, they
        are split by one prop's values first, several alternatives under one value wrapped in a
        `display: contents` span carrying its condition. Text kept by a condition is wrapped in
        a `span`. The root keeps the default's attributes and every enum prop's default as
        `data-<prop>`, which Doop's main lacks otherwise.
      * Text: where a text prop's probe value lands (a text node, attributes) is bound with
        `data-doop-prop`: on the text's element while the text is all it holds, else, in an
        alternative or a combination where the element holds more (an optional icon), on a
        `span` around the text, so filling it in keeps the rest.
      * Images: an `<img>` whose `src` is a file in `priv/static` carries its content hash as
        `data-fw-asset` and is listed in `assets`; `mix doop.sync` uploads it and swaps the URL in.
      * Fonts: the files of the app's `@font-face` rules for the families the CSS names, one
        per face, listed in `fonts` and their hashes on the root as `data-fw-fonts`, for
        `mix doop.sync` to put in the canvas's font library.
      * Classes: a class every combination has stays in the markup with the stylesheet's rules
        for it as written. A class only some have leaves the markup; its rules are rewritten onto
        the element's marker class under `:where(<the root's data-* in those combinations>)`,
        so specificity and source order, and with them the cascade, stay the stylesheet's.
      * CSS: only the rules the renders use, theme tokens resolved, in the app's cascade
        layers (`properties`, `base`, `components`, `utilities`, then the unlayered rules), the
        `@property` initial values declared on every element (Doop drops `@property` from
        component CSS), and on the root what it inherits on an app page. Every class rule is
        kept to the component's own elements (`:where(.root, .root *)`, no specificity added),
        as the mains of a library board share one document.

    The result's `hash` covers everything sent to Doop and rides on the root as `data-fw-gen`,
    so a sync can tell an unchanged component without comparing Doop's normalised copy.
    """

    alias FirmowidWeb.Development.Doop.Css

    @type definition :: %{
            html: String.t(),
            css: String.t(),
            props: [map()],
            description: String.t(),
            code: map(),
            hash: String.t(),
            assets: [%{src: String.t(), path: String.t(), hash: String.t()}],
            fonts: [%{family: String.t(), src: String.t(), path: String.t(), hash: String.t()}],
            warnings: [String.t()]
          }

    @doc """
    Builds the definition from a component, its combinations each with its rendered HTML
    (`[{combination, html}]`, the default first) and the parsed app stylesheet.
    """
    @spec generate(map(), [{map(), String.t()}], Css.t(), %{snippet: String.t(), text: String.t()}) ::
            definition()
    def generate(component, renders, sheet, description) do
      root_marker = String.replace("fw-" <> Macro.underscore(component.name), "_", "-")
      # By name, so which prop a condition names does not follow the story's prop order.
      axes =
        for %{kind: kind} = prop <- Enum.sort_by(component.props, & &1.name),
            kind != :text,
            do: prop

      combos =
        renders
        |> Enum.with_index()
        |> Enum.map(fn {{combo, html}, index} ->
          Map.merge(combo, %{index: index, tree: tree(html)})
        end)

      {variants, probes} = Enum.split_with(combos, &(&1.kind != "text"))
      [default | _variants] = variants
      bindings = bindings(default, probes)

      state = %{
        axes: axes,
        bindings: bindings,
        default: default,
        root_marker: root_marker,
        elements: [],
        conditions: [],
        warnings: []
      }

      {[root], state} = build(Enum.map(variants, &{&1, &1.tree}), [], true, state)
      elements = Enum.reverse(state.elements)

      css =
        stylesheet(
          elements,
          variants,
          sheet,
          root_marker,
          axes,
          hidden(state.conditions, root_marker)
        )

      fonts = fonts(css, sheet)
      props = doop_props(component.props)

      code = %{
        path: component.path,
        name: Atom.to_string(Function.info(component.function)[:name]),
        snippet: description.snippet
      }

      font_attrs =
        if fonts == [], do: [], else: [{"data-fw-fonts", Enum.map_join(fonts, " ", & &1.hash)}]

      html = fn extra -> LazyHTML.Tree.to_html([add_attrs(root, font_attrs ++ extra)]) end

      hash =
        :sha256
        |> :crypto.hash(Jason.encode!(stable([html.([]), css, props, description.text, code])))
        |> Base.encode16(case: :lower)
        |> binary_part(0, 12)

      %{
        html: html.([{"data-fw-gen", hash}]),
        css: css,
        props: props,
        description: description.text,
        code: code,
        hash: hash,
        assets: root |> assets() |> Enum.uniq(),
        fonts: fonts,
        warnings: Enum.reverse(state.warnings)
      }
    end

    defp tree(html) do
      [root] =
        html
        |> LazyHTML.from_fragment()
        |> LazyHTML.to_tree()
        |> without_comments()
        |> Enum.filter(&is_tuple/1)

      root
    end

    # Every element's attributes are sorted by name: a component's {@rest} is a map, whose atom
    # keys the VM orders by when each atom was created, which differs between builds, and
    # attribute order means nothing in HTML. The template, and with it the hash, stays the same.
    defp without_comments(nodes) do
      for node <- nodes, not match?({:comment, _text}, node) do
        case node do
          {"img", attrs, children} ->
            {"img", attrs |> drop_runtime() |> asset_attrs() |> sorted(), without_comments(children)}

          {tag, attrs, children} ->
            {tag, attrs |> drop_runtime() |> sorted(), without_comments(children)}

          text ->
            text
        end
      end
    end

    # What only runs in the browser, which Doop's static template never does: what a JS hook
    # reads that the component fills from the clock (AirDatepicker's starting month, today
    # without a selection), as the day must not change the component's content and hash; and
    # LiveView's bindings (phx-click, phx-remove, ...), whose JS commands are JSON in the order
    # of their atoms. phx-hook stays: its value is a name, and the app's CSS selects on it.
    @runtime_attrs ~w(data-initial-date)

    defp sorted(attrs), do: Enum.sort_by(attrs, fn {name, _value} -> name end)

    # What the hash is taken over, with every map as its pairs sorted by key: JSON would write a
    # map's atom keys in the order the VM created the atoms in, which differs between builds.
    defp stable(map) when is_map(map),
      do: map |> Enum.map(fn {key, value} -> [to_string(key), stable(value)] end) |> Enum.sort()

    defp stable(list) when is_list(list), do: Enum.map(list, &stable/1)
    defp stable(value), do: value

    defp drop_runtime(attrs), do: Enum.reject(attrs, fn {name, _value} -> runtime?(name) end)

    defp runtime?("phx-hook"), do: false
    defp runtime?("phx-" <> _binding), do: true
    defp runtime?(name), do: name in @runtime_attrs

    # An image the app serves from priv/static is marked with its content's hash: a changed file
    # changes the component, and a sync finds its upload again by the hash.
    defp asset_attrs(attrs) do
      case attr(attrs, "src") do
        "/" <> _rest = src -> attrs ++ [{"data-fw-asset", asset(src).hash}]
        _other -> attrs
      end
    end

    # sobelow_skip ["Traversal.FileModule"]
    # The path is the app's own rendered src, kept inside priv/static by Path.safe_relative/2.
    defp asset(src) do
      static = Application.app_dir(:firmowid, "priv/static")
      relative = src |> URI.parse() |> Map.fetch!(:path) |> String.trim_leading("/")

      with {:ok, relative} <- Path.safe_relative(relative, static),
           path = Path.join(static, relative),
           {:ok, content} <- File.read(path) do
        hash =
          :sha256 |> :crypto.hash(content) |> Base.encode16(case: :lower) |> binary_part(0, 12)

        %{src: src, path: path, hash: hash}
      else
        _missing -> raise ArgumentError, "the image #{src} is no file in priv/static"
      end
    end

    @doc """
    The definition's HTML with each marked image's `src` set to its URL on Doop, by content hash
    (`data-fw-asset`); an image without a URL keeps its `src`.
    """
    @spec with_asset_urls(String.t(), %{String.t() => String.t()}) :: String.t()
    def with_asset_urls(html, urls) do
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.to_tree()
      |> Enum.map(&asset_url(&1, urls))
      |> LazyHTML.Tree.to_html()
    end

    defp asset_url({"img", attrs, children}, urls) do
      case Map.fetch(urls, attr(attrs, "data-fw-asset")) do
        {:ok, url} ->
          {"img",
           Enum.map(attrs, fn {name, value} ->
             if name == "src", do: {name, url}, else: {name, value}
           end), children}

        :error ->
          {"img", attrs, children}
      end
    end

    defp asset_url({tag, attrs, children}, urls), do: {tag, attrs, Enum.map(children, &asset_url(&1, urls))}

    defp asset_url(text, _urls), do: text

    defp assets({"img", attrs, _children}) do
      case attr(attrs, "data-fw-asset") do
        nil -> []
        _hash -> [asset(attr(attrs, "src"))]
      end
    end

    defp assets({_tag, _attrs, children}), do: Enum.flat_map(children, &assets/1)
    defp assets(_text), do: []

    # The app's font files the CSS names, one per face, marked on the root by hash (data-fw-fonts)
    # for `mix doop.sync` to upload. Doop's font library holds one file per family, weight and
    # style, so of a face the app splits into unicode-range subsets it gets the one with Basic
    # Latin; the face's other characters fall back in Doop.
    defp fonts(css, sheet) do
      families =
        ~r/font-family:([^;}]+)/
        |> Regex.scan(css, capture: :all_but_first)
        |> Enum.flat_map(fn [list] -> list |> String.split(",") |> Enum.map(&family/1) end)
        |> MapSet.new()

      sheet.fonts
      |> Enum.filter(&MapSet.member?(families, family(&1["font-family"] || "")))
      |> Enum.group_by(&{family(&1["font-family"]), &1["font-weight"], &1["font-style"]})
      |> Enum.sort()
      |> Enum.flat_map(fn {{family, _weight, _style}, faces} ->
        face = Enum.find(faces, &covers?(&1["unicode-range"], ?a)) || hd(faces)

        case Regex.run(~r/url\(["']?(\/[^"')]+)/, face["src"] || "", capture: :all_but_first) do
          [src] -> [Map.put(asset(src), :family, family)]
          nil -> []
        end
      end)
    end

    defp family(name), do: name |> String.trim() |> String.trim(~s(")) |> String.trim("'")

    defp covers?(nil, _char), do: true

    defp covers?(ranges, char) do
      ranges
      |> String.split(",")
      |> Enum.any?(fn range ->
        {from, to} =
          case range |> String.trim() |> String.trim_leading("U+") |> String.split("-") do
            [from, to] -> {from, to}
            [one] -> {String.replace(one, "?", "0"), String.replace(one, "?", "F")}
          end

        String.to_integer(from, 16) <= char and char <= String.to_integer(to, 16)
      end)
    end

    defp doop_props(props) do
      for prop <- props do
        case prop.kind do
          :text ->
            %{name: prop.name, type: "text"}

          _enum ->
            %{
              name: prop.name,
              type: "enum",
              options: Enum.map(prop.options, &to_string/1),
              default: to_string(prop.default)
            }
        end
      end
    end

    defp value(combo, name), do: to_string(Map.fetch!(combo.args, name))

    ## Text props

    # Where each text prop's probe lands: %{path => [{attribute | nil, prop}]}.
    defp bindings(default, probes) do
      Enum.reduce(probes, %{}, fn probe, acc ->
        {prop, text} = Enum.find(probe.args, fn {name, value} -> value != default.args[name] end)
        found = pair(default.tree, probe.tree, [], text, [])

        if found == [],
          do: raise(ArgumentError, "the text prop #{prop} lands nowhere in the markup")

        # A text node binds its element; build/4 decides, per alternative, whether the element
        # or a span around the text carries the binding.
        Enum.reduce(found, acc, fn {path, attr}, acc ->
          Map.update(acc, path, [{attr, prop}], &(&1 ++ [{attr, prop}]))
        end)
      end)
    end

    defp blank?(node), do: is_binary(node) and String.trim(node) == ""

    defp pair(a, b, path, text, found) when is_binary(a) and is_binary(b) do
      if String.trim(a) != String.trim(b) and String.trim(b) == text,
        do: [{Enum.drop(path, -1), nil} | found],
        else: found
    end

    defp pair({_tag, attrs_a, kids_a}, {_tag_b, attrs_b, kids_b}, path, text, found) do
      found =
        for(
          {name, value} <- attrs_b,
          value == text,
          attr(attrs_a, name) != value,
          do: {path, name}
        ) ++ found

      if length(kids_a) == length(kids_b),
        do:
          [kids_a, kids_b, 0..(length(kids_a) - 1)//1]
          |> Enum.zip()
          |> Enum.reduce(found, fn {a, b, i}, acc -> pair(a, b, path ++ [i], text, acc) end),
        else: found
    end

    defp pair(_a, _b, _path, _text, found), do: found

    ## Markup

    defp attr(attrs, name), do: Enum.find_value(attrs, fn {key, value} -> key == name && value end)

    # A node's markup, children included: what the alignment of children prefers to match.
    defp shape(nil), do: "#absent"
    defp shape(text) when is_binary(text), do: "#" <> String.replace(text, ~r/\s+/, " ")

    defp shape({tag, attrs, children}),
      do: "<#{tag} #{inspect(own_attrs(attrs, []))}>#{Enum.map_join(children, &shape/1)}</>"

    # A node's own markup, children aside: what decides whether nodes at one position are one
    # template node. Every combination built from has the text props' samples, so a bound text
    # reads the same in all; `free` are the attributes bound to a prop there.
    defp shallow(nil, _free), do: "#absent"
    defp shallow(text, _free) when is_binary(text), do: shape(text)
    defp shallow({tag, attrs, _children}, free), do: "<#{tag} #{inspect(own_attrs(attrs, free))}>"

    defp own_attrs(attrs, free),
      do: attrs |> Enum.reject(fn {name, _value} -> name == "class" or name in free end) |> Enum.sort()

    # One template node for a group of combinations whose own markup here is the same (none for
    # the group that lacks the node).
    defp build([{_combo, nil} | _group], _path, _root?, state), do: {[], state}

    defp build([{_combo, text} | _group], path, _root?, state) when is_binary(text) do
      case Map.get(state.bindings, path, []) do
        [] -> {[text], state}
        bound -> {[{"span", prop_attr(bound), [text]}], state}
      end
    end

    defp build([{_combo, {tag, attrs, _children}} | _rest] = group, path, root?, state) do
      {attrs, marker, attr_bound, state} = element_basics(group, attrs, root?, state)
      classes = classes(group)
      invariant = for {class, holders} <- classes, length(holders) == length(group), do: class

      element = %{
        marker: marker,
        root?: root?,
        classes: classes,
        combos: Enum.map(group, &elem(&1, 0))
      }

      state = %{state | elements: [element | state.elements]}

      marked =
        if root? or length(invariant) < length(classes),
          do: invariant ++ [marker],
          else: invariant

      columns = columns(group, path, state)
      {bound, texts} = place_texts(Map.get(state.bindings, path, []), columns, state)

      attrs =
        Enum.reject(attrs, fn {name, _value} -> name == "class" end) ++
          class_attr(marked) ++ prop_attr(attr_bound ++ bound)

      {children, children_state} =
        Enum.flat_map_reduce(
          columns,
          %{state | bindings: Map.merge(state.bindings, texts)},
          fn {kids, path}, state ->
            alternatives(kids, path, state)
          end
        )

      {[{tag, attrs, children}], %{children_state | bindings: state.bindings}}
    end

    # A text prop bound to this element fills it whole while its text is all the element holds in
    # this group. When any combination here holds more beside it, the binding moves to a span
    # around the text, found by the prop's sample, so filling it in keeps the rest; a group whose
    # markup lacks the text drops it. Returns the element's bindings and the moved ones by path.
    defp place_texts(bindings, columns, state) do
      Enum.reduce(bindings, {[], %{}}, fn
        {nil, prop} = binding, {kept, texts} ->
          sample = state.default.args |> Map.fetch!(prop) |> to_string() |> String.trim()

          {text, others} =
            Enum.split_with(columns, fn {kids, _path} -> Enum.any?(kids, &holds?(&1, sample)) end)

          cond do
            text == [] -> {kept, texts}
            Enum.all?(others, &blank_column?/1) -> {kept ++ [binding], texts}
            true -> {kept, Map.update(texts, elem(hd(text), 1), [binding], &(&1 ++ [binding]))}
          end

        binding, {kept, texts} ->
          {kept ++ [binding], texts}
      end)
    end

    defp holds?({_combo, node}, sample), do: is_binary(node) and String.trim(node) == sample

    defp blank_column?({kids, _path}), do: Enum.all?(kids, fn {_combo, node} -> is_nil(node) or blank?(node) end)

    # The children position by position, each as {[{combo, node | nil}], path}. Children as many
    # in every combination line up by index. Otherwise (an optional child, an element with other
    # children in some combinations) they are aligned along the most similar common subsequence,
    # a combination lacking a node where it is nil: the same markup matches best, then the same
    # own markup, then the same tag. The combinations are merged in an order of their own (the
    # default, then by their values in prop name order), so the story's prop order does not
    # change the result. A position keeps the default's path, which the text bindings use; one
    # the default lacks gets a path no binding has.
    defp columns([{_combo, {_tag, _attrs, kids}} | _rest] = group, path, state) do
      counts = Enum.uniq(for {_combo, {_tag, _attrs, kids}} <- group, do: length(kids))

      if length(counts) > 1 do
        group
        |> Enum.sort_by(fn {combo, _node} ->
          {combo.index != state.default.index, canonical(combo)}
        end)
        |> Enum.reduce([], fn {combo, {_tag, _attrs, kids}}, slots ->
          kids
          |> Enum.with_index()
          |> Enum.map(fn {kid, i} -> Map.put(keys(kid), :nodes, %{combo.index => {kid, i}}) end)
          |> then(&merge(slots, &1))
        end)
        |> Enum.with_index()
        |> Enum.map(fn {slot, k} ->
          kids =
            Enum.map(group, fn {combo, _node} ->
              {combo, elem(Map.get(slot.nodes, combo.index, {nil, nil}), 0)}
            end)

          case Map.fetch(slot.nodes, state.default.index) do
            {:ok, {_kid, i}} -> {kids, path ++ [i]}
            :error -> {kids, path ++ [{:slot, k}]}
          end
        end)
      else
        for i <- 0..(length(kids) - 1)//1,
            do: {Enum.map(group, fn {combo, {_tag, _attrs, kids}} -> {combo, Enum.at(kids, i)} end), path ++ [i]}
      end
    end

    defp canonical(combo), do: combo.args |> Enum.sort() |> Enum.map(fn {name, value} -> {name, to_string(value)} end)

    defp keys({tag, attrs, _children} = node), do: %{tag: tag, own: shallow(node, []), shape: shape(node), attrs: attrs}

    defp keys(text), do: %{tag: if(blank?(text), do: "#blank", else: "#text"), own: shape(text), shape: shape(text)}

    defp weight(a, b) do
      cond do
        a.shape == b.shape -> 3
        a.own == b.own -> 2
        a.tag == b.tag -> 1
        true -> 0
      end
    end

    # The slots so far merged with one combination's children along their heaviest common
    # subsequence (weight/2): a match joins its slot, the rest become slots of their own in order.
    defp merge(slots, kids) do
      a = List.to_tuple(slots)
      b = List.to_tuple(kids)

      scores =
        for i <- tuple_size(a)..0//-1, j <- tuple_size(b)..0//-1, reduce: %{} do
          scores ->
            score =
              if i == tuple_size(a) or j == tuple_size(b) do
                0
              else
                matched =
                  case weight(elem(a, i), elem(b, j)) do
                    0 -> 0
                    weight -> weight + scores[{i + 1, j + 1}]
                  end

                Enum.max([matched, scores[{i + 1, j}], scores[{i, j + 1}]])
              end

            Map.put(scores, {i, j}, score)
        end

      walk(a, b, 0, 0, scores, [])
    end

    defp walk(a, b, i, j, scores, acc) do
      case step(a, b, i, j, scores) do
        :done ->
          Enum.reverse(acc)

        :both ->
          slot = Map.update!(elem(a, i), :nodes, &Map.merge(&1, elem(b, j).nodes))
          walk(a, b, i + 1, j + 1, scores, [slot | acc])

        :slot ->
          walk(a, b, i + 1, j, scores, [elem(a, i) | acc])

        :kid ->
          walk(a, b, i, j + 1, scores, [elem(b, j) | acc])
      end
    end

    defp step(a, b, i, j, _scores) when i == tuple_size(a) and j == tuple_size(b), do: :done
    defp step(a, _b, i, _j, _scores) when i == tuple_size(a), do: :kid
    defp step(_a, b, _i, j, _scores) when j == tuple_size(b), do: :slot

    defp step(a, b, i, j, scores) do
      weight = weight(elem(a, i), elem(b, j))

      cond do
        weight > 0 and scores[{i, j}] == weight + scores[{i + 1, j + 1}] -> :both
        scores[{i + 1, j}] >= scores[{i, j + 1}] -> :slot
        true -> :kid
      end
    end

    # The root keeps the default's attributes and the root marker: it cannot be an alternative,
    # so an attribute no prop sets keeps the default's value, with a warning.
    defp element_basics(group, _attrs, true, state) do
      {bound, fixed} = attr_bindings(group, state)

      warnings =
        for name <- fixed do
          shown =
            group
            |> Enum.map(fn {_combo, {_tag, attrs, _kids}} -> attr(attrs, name) || "absent" end)
            |> Enum.uniq()
            |> Enum.join(" / ")

          "root attribute #{name} varies (#{shown}); the template keeps the default's"
        end

      state = %{state | warnings: Enum.reverse(warnings, state.warnings)}

      {default_props(bound_attrs(elem(state.default.tree, 1), bound), state.axes), state.root_marker, bindings(bound),
       state}
    end

    defp element_basics(group, attrs, false, state) do
      {bound, []} = attr_bindings(group, state)

      {bound_attrs(attrs, bound), "#{state.root_marker}-#{length(state.elements)}", bindings(bound), state}
    end

    # Doop sets data-<prop> on an instance's root, but its main is the template as written: the
    # root carries every enum prop's default, so the main renders the default combination.
    defp default_props(attrs, axes) do
      Enum.reduce(axes, attrs, fn prop, attrs ->
        name = "data-#{prop.name}"
        if attr(attrs, name), do: attrs, else: attrs ++ [{name, to_string(prop.default)}]
      end)
    end

    # The attributes that vary between the elements at one position but follow one prop, so
    # Doop sets them (data-doop-prop) instead of keeping alternatives: one that carries the prop's
    # value (aria-selected="true" with selected=true; the template has the default's; its own
    # data-<prop> absent for "none"), or a boolean attribute present exactly when a boolean prop that is off by default
    # is on (disabled, checked; the template leaves it out, Doop sets it to "true"). Returns them as
    # {attribute, prop, :value | :presence} and the names of the varying attributes no prop sets.
    defp attr_bindings(kids, state) do
      elements = for {combo, {_tag, attrs, _children}} <- kids, do: {combo, attrs}

      elements
      |> Enum.flat_map(fn {_combo, attrs} -> Enum.map(attrs, &elem(&1, 0)) end)
      |> Enum.uniq()
      |> Enum.reject(&(&1 == "class"))
      |> Enum.reduce({[], []}, fn name, {bound, fixed} ->
        values = Enum.map(elements, fn {combo, attrs} -> {combo, attr(attrs, name)} end)

        cond do
          values |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length() == 1 ->
            {bound, fixed}

          binding = Enum.find_value(state.axes, &carried(values, name, &1)) ->
            {bound ++ [binding], fixed}

          true ->
            {bound, fixed ++ [name]}
        end
      end)
    end

    # The prop's own data-<prop> carries "none", Doop's name for an enum's nil, by being absent
    # (Button's data-accent); any other attribute carries a value only when present.
    defp carried(values, name, prop) do
      own? = name == "data-#{prop.name}"

      cond do
        Enum.all?(values, fn {combo, value} ->
          if(own? and is_nil(value), do: "none", else: value) == value(combo, prop.name)
        end) ->
          {name, prop, :value}

        prop.kind == :boolean and prop.default == false and
            Enum.all?(values, fn {combo, value} ->
              if value(combo, prop.name) == "true", do: value in ["", "true"], else: is_nil(value)
            end) ->
          {name, prop, :presence}

        true ->
          nil
      end
    end

    defp bound_attrs(attrs, bound) do
      Enum.reduce(bound, attrs, fn
        {name, _prop, :presence}, attrs ->
          Enum.reject(attrs, &(elem(&1, 0) == name))

        {name, prop, :value}, attrs ->
          List.keystore(attrs, name, 0, {name, to_string(prop.default)})
      end)
    end

    defp bindings(bound), do: Enum.map(bound, fn {name, prop, _kind} -> {name, prop.name} end)

    defp class_attr([]), do: []
    defp class_attr(classes), do: [{"class", Enum.join(classes, " ")}]

    defp prop_attr([]), do: []

    defp prop_attr(bound),
      do: [
        {"data-doop-prop", Enum.map_join(bound, ",", fn {attr, prop} -> if attr, do: "#{attr}:#{prop}", else: prop end)}
      ]

    defp classes(group) do
      group
      |> Enum.flat_map(fn {combo, {_tag, attrs, _children}} ->
        for class <- Enum.uniq(String.split(attr(attrs, "class") || "")), do: {class, combo}
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort_by(fn {class, _holders} -> first_seen(group, class) end)
    end

    defp first_seen(group, class) do
      Enum.find_value(Enum.with_index(group), fn {{_combo, {_tag, attrs, _kids}}, gi} ->
        index = Enum.find_index(String.split(attr(attrs, "class") || ""), &(&1 == class))
        index && {gi, index}
      end)
    end

    # The markup at one position: one node when every combination has the same own markup (their
    # children aligned in turn), else one alternative per own markup, kept by data-doop-if.
    defp alternatives(kids, path, state) do
      present = for {_combo, node} <- kids, node, do: node

      # Whitespace only some combinations have is kept for all: beside other whitespace it collapses.
      if length(present) < length(kids) and Enum.all?(present, &blank?/1),
        do: {[hd(present)], state},
        else: grouped(kids, path, state)
    end

    defp grouped(kids, path, state) do
      {bound, _fixed} = attr_bindings(kids, state)
      free = Enum.map(bound, &elem(&1, 0))

      groups =
        kids
        |> Enum.group_by(fn {_combo, node} -> shallow(node, free) end)
        |> Map.values()
        |> Enum.sort_by(&elem(hd(&1), 0).index)

      case groups do
        [group] -> build(group, path, false, state)
        groups -> conditional(groups, path, state)
      end
    end

    # Alternatives kept by a condition on the one prop that decides between them. When no prop
    # does alone, the alternatives are split by one prop's values first (nest/3).
    defp conditional(groups, path, state) do
      case decider(groups, state) do
        nil -> nest(groups, path, state)
        decider -> decided(groups, decider, path, state)
      end
    end

    defp decider(groups, state) do
      Enum.find(state.axes, fn prop ->
        groups
        |> Enum.with_index()
        |> Enum.flat_map(fn {group, gi} ->
          Enum.map(group, &{value(elem(&1, 0), prop.name), gi})
        end)
        |> Enum.uniq()
        |> Enum.frequencies_by(&elem(&1, 0))
        |> Enum.all?(fn {_value, count} -> count == 1 end)
      end)
    end

    defp decided(groups, decider, path, state) do
      Enum.flat_map_reduce(groups, state, fn group, state ->
        values = group |> Enum.map(&value(elem(&1, 0), decider.name)) |> Enum.uniq()
        others = Enum.map(decider.options, &to_string/1) -- values

        conditions =
          if length(others) == 1 and length(values) > 1,
            do: [{decider.name, "!=", hd(others)}],
            else: Enum.map(values, &{decider.name, "=", &1})

        Enum.flat_map_reduce(conditions, state, fn condition, state ->
          {nodes, state} = build(group, path, false, state)
          conditioned(nodes, condition, state)
        end)
      end)
    end

    # data-doop-if takes one condition, so markup that depends on two props is split by one of
    # them, preferably one under whose every value a single prop decides the rest. A value with
    # one alternative puts its condition on it; one with more wraps them, conditioned in turn, in
    # an element that leaves the layout alone (display: contents). Selectors that cross the
    # wrapper (a child or sibling combinator, :first-child) no longer reach through it, which
    # `mix doop.check` shows.
    defp nest(groups, path, state) do
      combos = for group <- groups, {combo, _node} <- group, do: combo

      varying =
        Enum.filter(state.axes, fn prop ->
          combos |> Enum.map(&value(&1, prop.name)) |> Enum.uniq() |> length() > 1
        end)

      split =
        Enum.find(varying, fn prop ->
          Enum.all?(parts(groups, prop), &(length(&1) == 1 or decider(&1, state)))
        end) || hd(varying)

      split.options
      |> Enum.map(&to_string/1)
      |> Enum.zip(parts(groups, split, :all))
      |> Enum.flat_map_reduce(state, fn
        {_value, []}, state ->
          {[], state}

        {value, [part]}, state ->
          {nodes, state} = build(part, path, false, state)
          conditioned(nodes, {split.name, "=", value}, state)

        {value, parts}, state ->
          {nodes, state} = conditional(parts, path, state)

          conditioned(
            [{"span", [{"style", "display: contents"}], nodes}],
            {split.name, "=", value},
            state
          )
      end)
    end

    # The groups restricted to each value of the prop, empty ones dropped: per value, or only
    # the values that have any.
    defp parts(groups, prop, all \\ :present) do
      per_value =
        for option <- prop.options do
          for group <- groups,
              part = Enum.filter(group, &(value(elem(&1, 0), prop.name) == to_string(option))),
              part != [],
              do: part
        end

      if all == :all, do: per_value, else: Enum.reject(per_value, &(&1 == []))
    end

    # data-doop-if sits on an element, so a bare text node gets a span to carry it. Doop's main
    # applies no data-doop-if and shows every alternative, so each conditioned node also gets a
    # class that hidden/2 hides unless the root's data-<prop> meets the condition; in an instance
    # Doop has dropped the alternatives that fail it already.
    defp conditioned(nodes, {name, op, value}, state) do
      Enum.map_reduce(nodes, state, fn node, state ->
        class = "#{state.root_marker}-if-#{length(state.conditions)}"
        attrs = [{"data-doop-if", "#{name}#{op}#{value}"}]

        node =
          case node do
            text when is_binary(text) -> {"span", [{"class", class} | attrs], [text]}
            {tag, node_attrs, children} -> {tag, with_class(node_attrs, class) ++ attrs, children}
          end

        {node, %{state | conditions: [{class, {name, op, value}} | state.conditions]}}
      end)
    end

    defp with_class(attrs, class) do
      case attr(attrs, "class") do
        nil -> attrs ++ [{"class", class}]
        classes -> List.keystore(attrs, "class", 0, {"class", "#{classes} #{class}"})
      end
    end

    defp add_attrs({tag, attrs, children}, extra), do: {tag, attrs ++ extra, children}
    defp add_attrs(text, _extra), do: text

    ## CSS

    # What hides each conditioned node where the root's data-<prop> fails its condition (Doop's
    # main). The rules go in the first layer: an important declaration of an earlier layer
    # outranks one of a later layer or none, so an important utility (`inline!`) does not show
    # the node again. The node's class leads, as in the other rewritten rules, since Doop scopes a
    # selector to the elements below an instance's root.
    defp hidden([], _root_marker), do: []

    defp hidden(conditions, root_marker) do
      rules =
        for {class, {name, op, value}} <- Enum.reverse(conditions) do
          data = data_selector(name, value)
          root = if op == "=", do: ".#{root_marker}:not(#{data})", else: ".#{root_marker}#{data}"
          ".#{class}:where(#{root} *) {\n  display: none !important;\n}"
        end

      ["/* the data-doop-if alternatives a root's props rule out, for Doop's main */" | rules]
    end

    # An attribute selector on a prop's value, quoted as a CSS string.
    defp data_selector(name, value),
      do: ~s([data-#{name}="#{value |> to_string() |> String.replace(["\\", "\""], &("\\" <> &1))}"])

    # The app's layer order, theme aside (its tokens are resolved). Doop drops the `@layer a, b;`
    # statement and empty layer blocks, and a layer's first block anywhere on a page fixes its
    # place, so every component opens with all four in order, an empty one holding a rule that
    # matches nothing.
    @layers ~w(properties base components utilities)

    defp stylesheet(elements, variants, sheet, root_marker, axes, hidden) do
      tags = variants |> Enum.flat_map(&tags(&1.tree)) |> MapSet.new()

      used =
        elements
        |> Enum.flat_map(&Enum.map(&1.classes, fn {class, _holders} -> class end))
        |> MapSet.new()

      invariant =
        for %{classes: classes, combos: combos} <- elements,
            {class, holders} <- classes,
            length(holders) == length(combos),
            into: MapSet.new(),
            do: class

      varying =
        Enum.reduce(elements, %{}, fn element, acc ->
          for {class, holders} <- element.classes,
              length(holders) < length(element.combos),
              reduce: acc do
            acc ->
              where = condition(element.combos, MapSet.new(holders, & &1.index), axes)

              replacement =
                if element.root?,
                  do: ".#{element.marker}:where(#{where})",
                  else: ".#{element.marker}:where(.#{root_marker}:is(#{where}) *)"

              Map.update(acc, class, [replacement], &(&1 ++ [replacement]))
          end
        end)

      context = %{
        root_marker: root_marker,
        tags: tags,
        used: used,
        invariant: invariant,
        varying: varying,
        form?: Enum.any?(~w(input select textarea), &MapSet.member?(tags, &1))
      }

      kept =
        for rule <- sheet.rules,
            rule.layer not in ["theme", "properties"],
            # The top-level selectors decide, as written; the nesting applies to what they keep.
            selectors =
              rule.selectors
              |> Enum.flat_map(&keep(&1, rule.layer, context))
              |> Css.nest(rule.nesting),
            selectors != [],
            do: {rule, selectors}

      by_layer =
        Enum.group_by(kept, fn {rule, _selectors} ->
          if rule.layer in ["base", "components", "utilities"], do: rule.layer, else: "unlayered"
        end)

      emit = fn layer ->
        Enum.map(Map.get(by_layer, layer, []), fn {rule, selectors} ->
          emit(rule, selectors, sheet.theme)
        end)
      end

      inherited =
        Enum.map_join(Css.inherited(sheet), "\n", fn {name, value} -> "  #{name}: #{value};" end)

      root = "/* what the root inherits on an app page */\n.#{root_marker} {\n#{inherited}\n}"

      layered = %{
        "base" => emit.("base") ++ [root],
        "components" => emit.("components"),
        "utilities" => emit.("utilities")
      }

      used = Enum.join(Enum.flat_map(Map.values(layered), & &1) ++ emit.("unlayered"))
      layered = Map.put(layered, "properties", initial_values(used, sheet.properties) ++ hidden)

      Enum.map_join(@layers, "\n", &layer(&1, Map.fetch!(layered, &1))) <>
        Enum.map_join(emit.("unlayered"), &("\n" <> &1))
    end

    defp layer(name, []), do: layer(name, [":where(.fw-layer-order) {\n  --fw-layer: #{name};\n}"])

    defp layer(name, blocks), do: "@layer #{name} {\n#{Enum.join(blocks, "\n")}\n}"

    defp tags({tag, _attrs, children}), do: [tag | Enum.flat_map(children, &tags/1)]
    defp tags(_text), do: []

    # The root condition under which a class is present, as a selector list: the fewest props
    # whose values decide presence across the combinations the element renders in.
    defp condition(combos, present, axes) do
      Enum.find_value(1..length(axes)//1, fn size ->
        Enum.find_value(combinations(axes, size), fn subset ->
          decided =
            combos
            |> Enum.map(&{Enum.map(subset, fn prop -> value(&1, prop.name) end), MapSet.member?(present, &1.index)})
            |> Enum.uniq()
            |> Enum.frequencies_by(&elem(&1, 0))
            |> Enum.all?(fn {_values, count} -> count == 1 end)

          if decided do
            combos
            |> Enum.filter(&MapSet.member?(present, &1.index))
            |> Enum.map(fn combo ->
              Enum.map_join(subset, &data_selector(&1.name, value(combo, &1.name)))
            end)
            |> Enum.uniq()
            |> Enum.join(", ")
          end
        end)
      end) || raise ArgumentError, "no prop decides a class"
    end

    defp combinations(_list, 0), do: [[]]
    defp combinations([], _size), do: []

    defp combinations([first | rest], size),
      do: Enum.map(combinations(rest, size - 1), &[first | &1]) ++ combinations(rest, size)

    # A selector as kept for the component: none, as written, or rewritten per varying holder.
    defp keep(selector, layer, context) do
      classes = Css.classes(selector)

      if layer == "base" or classes == [],
        do: if(preflight?(selector, context), do: [selector], else: []),
        else: utility(selector, classes, context)
    end

    defp preflight?(selector, context) do
      not String.match?(selector, ~r/(^|[^-\w])(html|body|:root|:host)\b/) and
        (context.form? or
           not String.match?(selector, ~r/::?-(webkit|moz)-|::file-selector-button/)) and
        Enum.all?(Css.tags(selector), &MapSet.member?(context.tags, &1))
    end

    # A class every holder has stays, kept to the component's own elements by a :where() that
    # adds no specificity: several mains share a board's document on the library canvas
    # (Doop.Library), where another component's copy of a rule (`.flex`) would otherwise follow
    # this one's later rule (`.max-md\:grid`) and undo it.
    defp utility(selector, classes, context) do
      root = context.root_marker

      if Enum.all?(classes, fn {_offset, _size, name} -> MapSet.member?(context.used, name) end) do
        classes
        |> Enum.map(fn {offset, size, name} ->
          kept =
            if MapSet.member?(context.invariant, name),
              do: [binary_part(selector, offset, size) <> ":where(.#{root}, .#{root} *)"],
              else: []

          Enum.map(kept ++ Map.get(context.varying, name, []), &{offset, size, &1})
        end)
        |> cartesian()
        |> Enum.map(fn picks ->
          picks
          |> Enum.sort_by(&elem(&1, 0), :desc)
          |> Enum.reduce(selector, fn {offset, size, replacement}, acc ->
            binary_part(acc, 0, offset) <>
              replacement <> binary_part(acc, offset + size, byte_size(acc) - offset - size)
          end)
        end)
      else
        []
      end
    end

    defp cartesian(lists),
      do: Enum.reduce(Enum.reverse(lists), [[]], fn list, acc -> for item <- list, rest <- acc, do: [item | rest] end)

    defp emit(rule, selectors, theme) do
      body = fn selectors, decls ->
        lines =
          Enum.map_join(decls, "\n", fn decl ->
            {name, value} = Css.split_decl(decl)
            "  #{name}: #{Css.resolve(value, theme)};"
          end)

        "#{Enum.join(selectors, ",\n")} {\n#{lines}\n}"
      end

      Enum.reduce(Enum.reverse(rule.chain), body.(selectors, rule.decls), fn prelude, acc ->
        "#{prelude} {\n#{acc}\n}"
      end)
    end

    # Doop keeps no @property in a component's CSS, so the --tw-* vars get their initial values
    # as Tailwind's own fallback gives them: declared on every element, which is what a
    # non-inheriting @property amounts to.
    defp initial_values(css, properties) do
      used =
        ~r/var\((--tw-[\w-]+)/
        |> Regex.scan(css)
        |> Enum.map(&List.last/1)
        |> Enum.uniq()
        |> Enum.sort()

      case for(
             name <- used,
             Map.has_key?(properties, name),
             do: "  #{name}: #{properties[name]};"
           ) do
        [] ->
          []

        lines ->
          [
            "/* @property initial values (Doop keeps no @property) */\n*, ::before, ::after, ::backdrop {\n#{Enum.join(lines, "\n")}\n}"
          ]
      end
    end
  end
end
