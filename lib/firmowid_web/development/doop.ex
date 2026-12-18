# phoenix_storybook is a development-only dependency, and so is everything that reads the stories.
if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule FirmowidWeb.Development.Doop do
    @moduledoc """
    The design-system components as Doop, the design canvas, shows them: read from their stories
    in `storybook/components/` (`FirmowidWeb.Storybook`), rendered by this code for every prop
    combination, and turned into static Doop components by `mix doop.sync`
    (`Doop.Generator`). `mix doop.check` compares those components with this code's render
    pixel by pixel, and `mix doop.heex` turns the instances in a Doop frame back into HEEx.

    ## Story convention

    Every `storybook/components/<name>.story.exs` is a Doop component named `<Name>`
    (`search_field.story.exs` is `SearchField`). Its story declares:

      * `function/0`: the function component.
      * `attributes/0`: the props a designer picks in Doop, one `%Attr{}` each, in the order
        Doop lists them. The rest of the component's attributes are not offered.
        * an enum: an attribute with `values`, from its `attr` declaration or set in the
          `%Attr{}`, which may also narrow them to what a designer should pick from or give
          values to an attribute that has none (Button's `accent`, an `:any` attr);
        * a boolean: `type: :boolean`; Doop offers it as the enum `false|true`;
        * a text: `type: :string` without values; the `:default` variation gives its sample.

        A prop's default is the `:default` variation's value, else the `%Attr{}` default
        (story, then component), else an enum's first value.
      * a `%Variation{id: :default}`: the sample everything is rendered from. Its attributes give
        the text props' samples and fix every attribute that is not a prop (`type="button"`,
        `name`, a form field as `{:eval, code}`). A plain-text inner block
        (`slots: ["Zapisz"]`) is offered as the text prop `label`; any other slot markup is
        kept as it is.

    The other variations are for people browsing the storybook; the generator ignores them.
    `combinations/1` derives what is rendered: the defaults, each enum value and boolean on its
    own, every cross-product of two or more of them with at most #{40} combinations, and each
    text prop changed.

    What a component may do for the generator to picture it exactly:

      * Markup that differs between combinations may depend on one prop (an icon per tone,
        `disabled` on an input): Doop keeps an element by a condition on a single prop.
      * Classes may depend on any number of props.
      * The root element's tag and attributes other than `class` must not depend on a prop:
        Doop sets only `data-<prop>` on it (Alert's `role` keeps the default's, a warning).
      * A text prop lands in one text node (its element holds nothing else) or in attributes.
    """

    alias FirmowidWeb.Development.Doop.Css
    alias FirmowidWeb.Development.Doop.Generator
    alias FirmowidWeb.Storybook
    alias PhoenixStorybook.Rendering.ComponentRenderer
    alias PhoenixStorybook.Rendering.RenderingContext
    alias PhoenixStorybook.Rendering.RenderingVariation
    alias PhoenixStorybook.Stories.Attr
    alias PhoenixStorybook.Stories.Variation
    alias PhoenixStorybook.TemplateHelpers

    @max_cross 40
    @probe "Zmieniony tekst"

    @type prop :: %{
            name: String.t(),
            attr: atom() | nil,
            kind: :enum | :boolean | :text,
            options: [String.t() | boolean()],
            default: String.t() | boolean()
          }

    @type component :: %{
            name: String.t(),
            story: module(),
            story_path: String.t(),
            function: function(),
            path: String.t(),
            props: [prop()],
            fixed: map(),
            slots: [String.t()],
            attr_defaults: map()
          }

    @doc "The components, one per story under `storybook/components/`, in path order."
    @spec components() :: [component()]
    def components do
      Storybook.leaves()
      |> Enum.map(& &1.path)
      |> Enum.filter(&String.starts_with?(&1, "/components/"))
      |> Enum.sort()
      |> Enum.map(fn path ->
        {:ok, story} = Storybook.load_story(path)
        component(story, path)
      end)
    end

    @doc "The components with these names (all for none), raising on a name with no story."
    @spec components([String.t()]) :: [component()]
    def components([]), do: components()

    def components(names) do
      all = components()

      case Enum.uniq(names) -- Enum.map(all, & &1.name) do
        [] ->
          Enum.filter(all, &(&1.name in names))

        unknown ->
          Mix.raise("No story for #{Enum.join(unknown, ", ")}; the components are #{Enum.map_join(all, ", ", & &1.name)}")
      end
    end

    defp component(story, path) do
      default =
        Enum.find(story.variations(), &match?(%Variation{id: :default}, &1)) ||
          raise ArgumentError, "#{path}: a Doop component needs a %Variation{id: :default}"

      merged = Map.new(story.merged_attributes(), &{&1.id, &1})
      names = Enum.map(story.attributes(), & &1.id)
      fun = story.function()
      module = Function.info(fun)[:module]
      %{attrs: attrs} = Map.fetch!(module.__components__(), Function.info(fun)[:name])

      %{
        name: path |> Path.basename() |> Macro.camelize(),
        story: story,
        story_path: path,
        function: fun,
        path: Path.relative_to_cwd(to_string(module.__info__(:compile)[:source])),
        props: Enum.map(names, &prop(Map.fetch!(merged, &1), default, path)) ++ label(default),
        fixed: Map.drop(default.attributes, names),
        slots: default.slots,
        attr_defaults: Map.new(attrs, &{&1.name, Keyword.get(&1.opts, :default)})
      }
    end

    defp prop(%Attr{id: id, type: :boolean} = attr, default, _path),
      do: %{
        name: Atom.to_string(id),
        attr: id,
        kind: :boolean,
        options: [false, true],
        default: Map.get(default.attributes, id, attr.default == true)
      }

    defp prop(%Attr{id: id, values: [first | _] = values} = attr, default, _path),
      do: %{
        name: Atom.to_string(id),
        attr: id,
        kind: :enum,
        options: values,
        default: Map.get(default.attributes, id, attr.default || first)
      }

    defp prop(%Attr{id: id, type: :string}, default, path) do
      case Map.fetch(default.attributes, id) do
        {:ok, text} when is_binary(text) ->
          %{name: Atom.to_string(id), attr: id, kind: :text, options: [], default: text}

        _missing ->
          raise ArgumentError,
                "#{path}: the text prop #{id} needs a sample in the :default variation"
      end
    end

    defp prop(%Attr{id: id}, _default, path),
      do: raise(ArgumentError, "#{path}: #{id} is neither an enum, a boolean nor a string")

    # A plain-text inner block is the label a designer types.
    defp label(%Variation{slots: [text]}) when is_binary(text) do
      if String.contains?(text, "<"),
        do: [],
        else: [%{name: "label", attr: nil, kind: :text, options: [], default: text}]
    end

    defp label(_variation), do: []

    @doc """
    The prop combinations a component is generated from and checked against, in a fixed order.
    Each has a `key` naming what it changes from the defaults and its full `args`.
    """
    @spec combinations(component()) :: [%{key: String.t(), kind: String.t(), args: map()}]
    def combinations(%{props: props}) do
      defaults = Map.new(props, &{&1.name, &1.default})
      axes = Enum.reject(props, &(&1.kind == :text))

      single =
        for prop <- axes,
            value <- prop.options,
            value != prop.default,
            do: {"one", %{prop.name => value}}

      cross =
        for subset <- subsets(axes),
            length(subset) > 1,
            subset |> Enum.map(&length(&1.options)) |> Enum.product() <= @max_cross,
            changes <- product(subset),
            do: {"cross", changes}

      text = for %{kind: :text, name: name} <- props, do: {"text", %{name => @probe}}

      [{"default", %{}} | single ++ cross ++ text]
      |> Enum.map(fn {kind, changes} -> {kind, Map.merge(defaults, changes)} end)
      |> Enum.uniq_by(&elem(&1, 1))
      |> Enum.map(fn {kind, args} -> %{key: key(props, args), kind: kind, args: args} end)
    end

    defp subsets([]), do: [[]]

    defp subsets([prop | rest]) do
      without = subsets(rest)
      Enum.map(without, &[prop | &1]) ++ without
    end

    defp product(axes) do
      Enum.reduce(axes, [%{}], fn axis, acc ->
        for changes <- acc, value <- axis.options, do: Map.put(changes, axis.name, value)
      end)
    end

    defp key(props, args) do
      case for(
             prop <- props,
             args[prop.name] != prop.default,
             do: "#{prop.name}=#{args[prop.name]}"
           ) do
        [] -> "default"
        changed -> Enum.join(changed, ",")
      end
    end

    @doc "The app's built stylesheet, which the generated components take their rules from."
    @spec stylesheet() :: Css.t()
    # sobelow_skip ["Traversal.FileModule"]
    # A fixed path in the app's own priv directory.
    def stylesheet, do: :firmowid |> Application.app_dir("priv/static/assets/app.css") |> File.read!() |> Css.parse()

    @doc "The static Doop component generated from every combination's render."
    @spec definition(component(), Css.t()) :: Generator.definition()
    def definition(component, sheet) do
      renders =
        for combination <- combinations(component),
            do: {combination, render(component, combination.args)}

      snippet = heex(component)

      Generator.generate(component, renders, sheet, %{
        snippet: snippet,
        text:
          "#{component.name} from Firmowid's design system (#{component.path}), in code: #{snippet}. " <>
            "A static picture generated from storybook#{component.story_path}.story.exs by mix doop.sync; behaviour lives in code."
      })
    end

    @doc "Renders the component with the given args, through the story as the storybook does."
    @spec render(component(), map()) :: String.t()
    def render(%{story: story} = component, args) do
      variation = %RenderingVariation{
        id: :doop,
        dom_id: "doop",
        attributes: attributes(component, args),
        slots: slots(component, args),
        let: nil
      }

      %RenderingContext{
        group_id: :single,
        dom_id: "doop",
        type: :component,
        story: story,
        function: story.function(),
        variations: [variation],
        template: TemplateHelpers.default_template(),
        options: [imports: story.imports(), aliases: story.aliases()],
        backend_module: Storybook
      }
      |> ComponentRenderer.render()
      |> Phoenix.HTML.Safe.to_iodata()
      |> IO.iodata_to_binary()
    end

    defp attributes(component, args) do
      for %{attr: attr, name: name} <- component.props,
          attr,
          into: component.fixed,
          do: {attr, Map.fetch!(args, name)}
    end

    defp slots(component, args) do
      if label_slot?(component), do: [Map.fetch!(args, "label")], else: component.slots
    end

    defp label_slot?(component), do: Enum.any?(component.props, &(&1.name == "label" and &1.attr == nil))

    @doc """
    The HEEx call that renders what a Doop instance with these prop values shows: the handoff
    from a design to code. `values` are Doop's (strings, booleans as "true"/"false"); a prop
    left out takes its Doop default, and an attribute equal to the component's own default is
    left out of the call.
    """
    @spec heex(component(), map()) :: String.t()
    def heex(component, values \\ %{}) do
      name = Function.info(component.function)[:name]

      props =
        for %{attr: attr} = prop <- component.props,
            attr,
            value = value(prop, values),
            value != component.attr_defaults[attr],
            do: {attr, value}

      attrs =
        component.fixed
        |> Enum.sort()
        |> Enum.concat(props)
        |> Enum.map_join(&(" " <> attr_heex(&1)))

      slots =
        if label_slot?(component),
          do: [slot_heex(value(Enum.find(component.props, &(&1.name == "label")), values))],
          else: component.slots

      case slots do
        [] -> "<.#{name}#{attrs} />"
        slots -> "<.#{name}#{attrs}>#{Enum.join(slots)}</.#{name}>"
      end
    end

    defp value(%{kind: :boolean} = prop, values), do: to_string(Map.get(values, prop.name, prop.default)) == "true"

    defp value(prop, values), do: Map.get(values, prop.name, prop.default)

    defp attr_heex({name, {:eval, code}}), do: "#{name}={#{code}}"

    # HEEx passes a quoted attribute and slot text as written, so text with markup or entity
    # characters goes in as an Elixir string instead.
    defp attr_heex({name, value}) when is_binary(value) do
      if literal?(value), do: ~s(#{name}="#{value}"), else: "#{name}={#{string(value)}}"
    end

    defp attr_heex({name, value}), do: "#{name}={#{inspect(value)}}"

    defp slot_heex(text), do: if(literal?(text), do: text, else: "{#{string(text)}}")

    defp literal?(text), do: not String.contains?(text, ["\"", "&", "<", ">", "{", "}"])

    # An Elixir string literal for text in HEEx, whose tokenizer counts braces and reads `<%`
    # inside strings too.
    defp string(text) do
      text
      |> inspect(binaries: :as_strings, limit: :infinity, printable_limit: :infinity)
      |> String.replace(["{", "}", "<"], fn
        "{" -> "\\x7B"
        "}" -> "\\x7D"
        "<" -> "\\x3C"
      end)
    end
  end
end
