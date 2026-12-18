if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule FirmowidWeb.Development.Doop.Generator do
    @moduledoc """
    A static Doop component from this code's render of every prop combination
    (`FirmowidWeb.Development.Doop.combinations/1`), using Doop's own mechanisms only.

      * Markup: the combinations' trees aligned position by position. An element whose markup
        (tag, attributes, children; classes aside) differs between combinations becomes one
        alternative per markup, each kept by `data-doop-if` on the one prop that decides it.
      * Text: where a text prop's probe value lands (a text node, attributes) is bound with
        `data-doop-prop`.
      * Classes: a class every combination has stays in the markup with the stylesheet's rules
        for it as written. A class only some have leaves the markup; its rules are rewritten onto
        the element's marker class under `:where(<the root's data-* in those combinations>)`,
        so specificity and source order, and with them the cascade, stay the stylesheet's.
      * CSS: only the rules the renders use, theme tokens resolved, the `@property` initial
        values declared on every element (Doop drops `@property` from component CSS), and on
        the root what it inherits on an app page.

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
      axes = for %{kind: kind} = prop <- component.props, kind != :text, do: prop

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
        warnings: []
      }

      {[root], state} = build(Enum.map(variants, &{&1, &1.tree}), [], true, state)
      elements = Enum.reverse(state.elements)
      css = stylesheet(elements, variants, sheet, root_marker, axes)
      props = doop_props(component.props)

      code = %{
        path: component.path,
        name: Atom.to_string(Function.info(component.function)[:name]),
        snippet: description.snippet
      }

      html = fn extra -> LazyHTML.Tree.to_html([add_attrs(root, extra)]) end

      hash =
        :sha256
        |> :crypto.hash(Jason.encode!([html.([]), css, props, description.text, code]))
        |> Base.encode16(case: :lower)
        |> binary_part(0, 12)

      %{
        html: html.([{"data-fw-gen", hash}]),
        css: css,
        props: props,
        description: description.text,
        code: code,
        hash: hash,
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

    defp without_comments(nodes) do
      for node <- nodes, not match?({:comment, _text}, node) do
        case node do
          {tag, attrs, children} -> {tag, attrs, without_comments(children)}
          text -> text
        end
      end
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

        Enum.reduce(found, acc, fn {path, attr}, acc ->
          Map.update(acc, path, [{attr, prop}], &(&1 ++ [{attr, prop}]))
        end)
      end)
    end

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

    defp shape(text, path, state) when is_binary(text) do
      bound =
        Enum.any?(Map.get(state.bindings, Enum.drop(path, -1), []), &match?({nil, _prop}, &1))

      if bound, do: "#bound", else: "#" <> String.replace(text, ~r/\s+/, " ")
    end

    defp shape({tag, attrs, children}, path, state) do
      bound = for {attr, _prop} <- Map.get(state.bindings, path, []), attr, do: attr

      kept =
        attrs
        |> Enum.reject(fn {name, _value} -> name == "class" or name in bound end)
        |> Enum.sort()

      kids =
        children
        |> Enum.with_index()
        |> Enum.map_join(fn {child, i} -> shape(child, path ++ [i], state) end)

      "<#{tag} #{inspect(kept)}>#{kids}</>"
    end

    # One template node for a group of combinations whose markup here is the same.
    defp build([{_combo, text} | _group], _path, _root?, state) when is_binary(text), do: {[text], state}

    defp build([{_combo, {tag, attrs, children}} | _rest] = group, path, root?, state) do
      {attrs, marker, state} = element_basics(group, attrs, root?, state)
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

      attrs =
        Enum.reject(attrs, fn {name, _value} -> name == "class" end) ++
          class_attr(marked) ++ prop_attr(Map.get(state.bindings, path, []))

      {children, state} =
        children
        |> Enum.with_index()
        |> Enum.flat_map_reduce(state, fn {_child, i}, state ->
          kids =
            Enum.map(group, fn {combo, {_tag, _attrs, kids}} -> {combo, Enum.at(kids, i)} end)

          alternatives(kids, path ++ [i], state)
        end)

      {[{tag, attrs, children}], state}
    end

    # The root keeps the default's attributes (Doop varies only its data-*) and the root marker.
    # Below the root, a position's elements share a shape, children included; the root's children
    # must line up too, since the root cannot be an alternative.
    defp element_basics(group, _attrs, true, state) do
      counts = Enum.uniq(for {_combo, {_tag, _attrs, kids}} <- group, do: length(kids))

      if length(counts) > 1,
        do:
          raise(
            ArgumentError,
            "the root's children differ between combinations; wrap the optional part in an element"
          )

      {default_props(elem(state.default.tree, 1), state.axes), state.root_marker, root_warnings(group, state)}
    end

    defp element_basics(_group, attrs, false, state), do: {attrs, "#{state.root_marker}-#{length(state.elements)}", state}

    # Doop sets data-<prop> on an instance's root, but its main is the template as written: the
    # root carries every enum prop's default, so the main renders the default combination.
    defp default_props(attrs, axes) do
      Enum.reduce(axes, attrs, fn prop, attrs ->
        name = "data-#{prop.name}"
        if attr(attrs, name), do: attrs, else: attrs ++ [{name, to_string(prop.default)}]
      end)
    end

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

    defp root_warnings(group, state) do
      names =
        group
        |> Enum.flat_map(fn {_combo, {_tag, attrs, _kids}} -> Enum.map(attrs, &elem(&1, 0)) end)
        |> Enum.uniq()

      warnings =
        for name <- names,
            name != "class",
            values =
              group
              |> Enum.map(fn {_combo, {_tag, attrs, _kids}} -> attr(attrs, name) end)
              |> Enum.uniq(),
            length(values) > 1,
            do: "root attribute #{name} varies (#{Enum.join(values, " / ")}); the template keeps the default's"

      %{state | warnings: Enum.reverse(warnings, state.warnings)}
    end

    # The markup at one position: one node when every combination has the same, else one
    # alternative per markup, kept by data-doop-if on the prop that decides between them.
    defp alternatives(kids, path, state) do
      groups =
        kids
        |> Enum.group_by(fn {_combo, node} -> shape(node, path, state) end)
        |> Map.values()
        |> Enum.sort_by(&elem(hd(&1), 0).index)

      case groups do
        [group] -> build(group, path, false, state)
        groups -> conditional(groups, path, state)
      end
    end

    defp conditional(groups, path, state) do
      decider =
        Enum.find(state.axes, fn prop ->
          groups
          |> Enum.with_index()
          |> Enum.flat_map(fn {group, gi} ->
            Enum.map(group, &{value(elem(&1, 0), prop.name), gi})
          end)
          |> Enum.uniq()
          |> Enum.frequencies_by(&elem(&1, 0))
          |> Enum.all?(fn {_value, count} -> count == 1 end)
        end) ||
          raise ArgumentError,
                "the markup at #{inspect(path)} varies with more than one prop; data-doop-if takes one condition"

      Enum.flat_map_reduce(groups, state, fn group, state ->
        values = group |> Enum.map(&value(elem(&1, 0), decider.name)) |> Enum.uniq()
        others = Enum.map(decider.options, &to_string/1) -- values

        conditions =
          if length(others) == 1 and length(values) > 1,
            do: ["#{decider.name}!=#{hd(others)}"],
            else: Enum.map(values, &"#{decider.name}=#{&1}")

        Enum.flat_map_reduce(conditions, state, fn condition, state ->
          {nodes, state} = build(group, path, false, state)
          {Enum.map(nodes, &conditioned(&1, condition, path)), state}
        end)
      end)
    end

    # data-doop-if sits on an element; a bare text node cannot carry it.
    defp conditioned(text, _condition, path) when is_binary(text),
      do:
        raise(
          ArgumentError,
          "the text at #{inspect(path)} varies with a prop; make it a text prop or wrap it in an element"
        )

    defp conditioned(node, condition, _path), do: add_attrs(node, [{"data-doop-if", condition}])

    defp add_attrs({tag, attrs, children}, extra), do: {tag, attrs ++ extra, children}
    defp add_attrs(text, _extra), do: text

    ## CSS

    defp stylesheet(elements, variants, sheet, root_marker, axes) do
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
        tags: tags,
        used: used,
        invariant: invariant,
        varying: varying,
        form?: Enum.any?(~w(input select textarea), &MapSet.member?(tags, &1))
      }

      kept =
        for rule <- sheet.rules,
            rule.layer not in ["theme", "properties"],
            selectors = Enum.flat_map(rule.selectors, &keep(&1, rule.layer, context)),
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

      blocks =
        emit.("base") ++ [root] ++ emit.("components") ++ emit.("utilities") ++ emit.("unlayered")

      Enum.join(initial_values(blocks, sheet.properties) ++ blocks, "\n")
    end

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
              Enum.map_join(subset, &~s([data-#{&1.name}="#{value(combo, &1.name)}"]))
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

    defp utility(selector, classes, context) do
      if Enum.all?(classes, fn {_offset, _size, name} -> MapSet.member?(context.used, name) end) do
        classes
        |> Enum.map(fn {offset, size, name} ->
          kept = if MapSet.member?(context.invariant, name), do: [nil], else: []
          Enum.map(kept ++ Map.get(context.varying, name, []), &{offset, size, &1})
        end)
        |> cartesian()
        |> Enum.map(fn picks ->
          picks
          |> Enum.reject(&is_nil(elem(&1, 2)))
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

      own = if rule.decls == [], do: [], else: [body.(selectors, rule.decls)]

      # A nested at-rule (`@media …` inside a rule) applies the rule's own selectors under it.
      nested =
        for {nested, decls} <- rule.nested do
          if String.starts_with?(nested, "@"),
            do: "#{nested} {\n#{body.(selectors, decls)}\n}",
            else: body.(Enum.map(selectors, &String.replace(nested, "&", &1)), decls)
        end

      text = Enum.join(own ++ nested, "\n")

      Enum.reduce(Enum.reverse(rule.chain), text, fn prelude, acc -> "#{prelude} {\n#{acc}\n}" end)
    end

    # Doop keeps no @property in a component's CSS, so the --tw-* vars get their initial values
    # as Tailwind's own fallback gives them: declared on every element, which is what a
    # non-inheriting @property amounts to.
    defp initial_values(blocks, properties) do
      used =
        blocks
        |> Enum.join()
        |> then(&Regex.scan(~r/var\((--tw-[\w-]+)/, &1))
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
