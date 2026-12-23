# phoenix_storybook is a development-only dependency, and so is everything that reads the stories.
if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule FirmowidWeb.Development.Doop do
    @moduledoc """
    The design-system components as Doop, the design canvas, shows them: read from their stories
    in `storybook/components/` (`FirmowidWeb.Storybook`), rendered by this code for every prop
    combination, and turned into static Doop components by `mix doop.sync`
    (`Doop.Generator`). `mix doop.check` compares those components with this code's render
    pixel by pixel, and `mix doop.heex` turns the instances in a Doop frame back into HEEx.

    ## The library canvas

    `mix doop.sync` lays the canvas's Components page out in boards, one per category, which
    `category/1` gives a component (`Doop.Library`): a new component's category goes in the list
    there.

    ## Story convention

    Every `storybook/components/<name>.story.exs` is a Doop component named `<Name>`
    (`search_field.story.exs` is `SearchField`). Its story declares:

      * `function/0`: the function component.
      * `attributes/0`: the props a designer picks in Doop, one `%Attr{}` each, in the order
        Doop lists them, named as the attribute with hyphens and without a trailing `?`
        (`icon_only` is `icon-only`, `offline?` is `offline`). The rest of the component's
        attributes are not offered.
        * an enum: a `variant` of a `FirmowidUI.Primitive` (`__doop__/0`), with the values and
          default the component declares and its `nil` as `none` (Button's `accent`); else an
          attribute with `values`, from its `attr` declaration or set in the `%Attr{}`, which
          may also narrow them to what a designer should pick from or give values to an
          attribute that has none (an `:any` attr);
        * a boolean: `type: :boolean`; Doop offers it as the enum `false|true`;
        * a text: `type: :string` without values; the `:default` variation gives its sample.

        A prop's default is the `:default` variation's value, else the `%Attr{}` default
        (story, then component), else an enum's first value.
      * a `%Variation{id: :default}`: the sample everything is rendered from. Its attributes give
        the text props' samples and fix every attribute that is not a prop (`type="button"`,
        `name`, a form field as `{:eval, code}`). A plain-text inner block
        (`slots: ["Zapisz"]`) is offered as the text prop `label`, or `text` when the
        component has a `label` attribute of its own; any other slot markup is kept as it is.
      * `doop?/0` returning `false`, optionally: the story stays in the storybook but out of Doop,
        for a component the generator cannot picture. `mix doop.sync` skips it, and naming it
        reports why.

    The other variations are for people browsing the storybook; the generator ignores them.
    `combinations/1` derives what is rendered: the defaults, each enum value and boolean on its
    own, every cross-product of two or more of them with at most #{80} combinations, and each
    text prop changed.

    What a component may do for the generator to picture it exactly:

      * Markup that differs between combinations (an icon per tone, the error message, an
        optional child such as Card's `dimmed` overlay) is kept by `data-doop-if`, which takes
        a condition on one prop. Markup that depends on two props (a status box inside each
        method's panel) works when the props act at different depths; at the same place the
        alternatives are split by one prop first, inside a `display: contents` span carrying
        its condition, which a child or sibling combinator does not reach through
        (`mix doop.check` shows it). Text that comes and goes is wrapped in a `span`.
      * An attribute that varies is set by Doop when it follows one prop: one carrying the
        prop's value (`aria-selected="true"` with `selected`), or a boolean attribute present
        exactly when a boolean prop that is off by default is on (`disabled`, `checked`). Any
        other varying attribute below the root makes alternatives; on the root, which cannot be
        one, it keeps the default's value, with a warning (Alert's `role`). The root carries
        every enum prop's default as `data-<prop>`, as Doop's main shows the template as
        written.
      * Classes may depend on any number of props.
      * A text prop lands in a text node or in attributes. A text node beside other elements
        is wrapped in a `span` in Doop, so filling it in leaves its siblings in place.
      * An `<img>` from `priv/static` (`src="/images/…"`) is uploaded to Doop by
        `mix doop.sync`, as Doop refuses `data:` URIs; so is a font of the app's
        `@font-face` rules the CSS names, into the canvas's font library, except a family
        Doop serves itself (Geist). The library takes one file per face, so a face split into
        unicode-range subsets gets its Basic Latin one (Lexend's other characters fall back).
      * Text is rendered in Polish: `mix doop.sync` and `mix doop.check` stop when
        `priv/gettext/pl` is missing (`ensure_polish!/0`).
      * A JS-only state (an open modal or dropdown) is not pictured: Doop shows the markup the
        server renders.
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

    @max_cross 80
    @probe "Zmieniony tekst"
    @none "none"

    @type prop :: %{
            optional(:none) => boolean(),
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

    @doc """
    The components with these names, or every story under `storybook/components/` for none, in
    path order. Only those stories are loaded, one by one: a story that fails to load or breaks
    the convention lands in the failures with its message, so it does not stop the others. A
    story opted out with `doop?/0` is left out, and a failure when named. A name with no story
    raises.
    """
    @spec components([String.t()]) :: {[component()], [{String.t(), String.t()}]}
    def components(names \\ []) do
      paths =
        Storybook.leaves()
        |> Enum.map(& &1.path)
        |> Enum.filter(&String.starts_with?(&1, "/components/"))
        |> Enum.sort()

      all = Enum.map(paths, &name/1)

      case Enum.uniq(names) -- all do
        [] ->
          :ok

        unknown ->
          Mix.raise("No story for #{Enum.join(unknown, ", ")}; the components are #{Enum.join(all, ", ")}")
      end

      paths
      |> Enum.filter(&(names == [] or name(&1) in names))
      |> Enum.map(&{name(&1), load(&1)})
      |> Enum.reduce({[], []}, fn
        {_name, {:ok, component}}, {ok, failed} ->
          {[component | ok], failed}

        {name, :opted_out}, {ok, failed} when names != [] ->
          {ok, [{name, "stays out of Doop (doop?/0)"} | failed]}

        {_name, :opted_out}, acc ->
          acc

        {name, {:error, message}}, {ok, failed} ->
          {ok, [{name, message} | failed]}
      end)
      |> then(fn {ok, failed} -> {Enum.reverse(ok), Enum.reverse(failed)} end)
    end

    defp name(path), do: path |> Path.basename() |> Macro.camelize()

    defp load(path) do
      case Storybook.load_story(path) do
        {:ok, story} ->
          if function_exported?(story, :doop?, 0) and not story.doop?(),
            do: :opted_out,
            else: {:ok, component(story, path)}

        # The details are a formatted exception with its stacktrace; its first line says what broke.
        {:error, message, details} ->
          {:error, "#{message}: #{details |> String.split("\n", parts: 2) |> hd()}"}
      end
    rescue
      # A story's own code (doop?/0, its function, its metadata) may raise anything, and one story
      # must not stop the others.
      error -> {:error, Exception.message(error)}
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
      doop = primitive(module, Function.info(fun)[:name])
      check_variants!(doop, default, path)

      props =
        Enum.map(names, &prop(Map.fetch!(merged, &1), default, path, doop)) ++
          slot_text(default, attrs, path)

      for {name, [_one, _other | _rest] = same} <- Enum.group_by(props, & &1.name) do
        raise ArgumentError,
              "#{path}: #{Enum.map_join(same, " and ", &inspect(&1.attr || :inner_block))} are all the Doop prop #{name}; rename one"
      end

      %{
        name: name(path),
        story: story,
        story_path: path,
        function: fun,
        path: Path.relative_to_cwd(to_string(module.__info__(:compile)[:source])),
        props: props,
        fixed: Map.drop(default.attributes, names),
        slots: default.slots,
        attr_defaults: Map.new(attrs, &{&1.name, Keyword.get(&1.opts, :default)})
      }
    end

    # Every variant the :default variation sets, offered as a prop or fixed, takes a design value:
    # an unexported one (Button's unstyled) is another component in disguise.
    defp check_variants!(nil, _default, _path), do: :ok

    defp check_variants!(primitive, default, path) do
      for variant <- primitive.props,
          {:ok, value} <- [Map.fetch(default.attributes, variant.name)],
          value not in variant.options do
        raise ArgumentError,
              "#{path}: the :default variation sets #{variant.name} to #{inspect(value)}, which is no design variant (#{Enum.map_join(variant.options, ", ", &inspect/1)})"
      end

      :ok
    end

    # A FirmowidUI.Primitive declares its variants (`__doop__/0`): they are its enum props, with
    # the values and default the component declares, whatever the story's %Attr{} lists.
    defp primitive(module, name) do
      if function_exported?(module, :__doop__, 0), do: Map.get(module.__doop__(), name)
    end

    defp prop(%Attr{id: id} = attr, default, path, primitive) do
      case primitive && Enum.find(primitive.props, &(&1.name == id)) do
        nil ->
          prop(attr, default, path)

        variant ->
          value = Map.get(default.attributes, id, variant.default)

          %{
            name: prop_name(id),
            attr: id,
            kind: :enum,
            options: Enum.map(variant.options, &option/1),
            default: option(value),
            none: nil in variant.options
          }
      end
    end

    # Doop's enum values are strings: a variant's nil (Button with no accent) is "none", and
    # rendering or writing the call turns it back into nil. Only such a prop has none: true, so
    # a text or another enum keeps "none" as it is.
    defp option(nil), do: @none
    defp option(value), do: value

    defp arg(%{none: true}, @none), do: nil
    defp arg(_prop, value), do: value

    defp prop(%Attr{id: id, type: :boolean} = attr, default, _path),
      do: %{
        name: prop_name(id),
        attr: id,
        kind: :boolean,
        options: [false, true],
        default: Map.get(default.attributes, id, attr.default == true)
      }

    defp prop(%Attr{id: id, values: [first | _] = values} = attr, default, _path),
      do: %{
        name: prop_name(id),
        attr: id,
        kind: :enum,
        options: values,
        default: Map.get(default.attributes, id, attr.default || first)
      }

    defp prop(%Attr{id: id, type: :string}, default, path) do
      case Map.fetch(default.attributes, id) do
        {:ok, text} when is_binary(text) ->
          %{name: prop_name(id), attr: id, kind: :text, options: [], default: text}

        _missing ->
          raise ArgumentError,
                "#{path}: the text prop #{id} needs a sample in the :default variation"
      end
    end

    defp prop(%Attr{id: id}, _default, path),
      do: raise(ArgumentError, "#{path}: #{id} is neither an enum, a boolean nor a string")

    # Doop's prop names are lowercase letters, digits and hyphens: icon_only is icon-only, and
    # offline? is offline (heex/2 writes the attribute, offline?, back).
    defp prop_name(id), do: id |> Atom.to_string() |> String.trim_trailing("?") |> String.replace("_", "-")

    # A plain-text inner block is the text a designer types: `label`, or `text` beside a label
    # attribute (FieldRow's), so the prop never shares a name with one.
    defp slot_text(%Variation{slots: [text]}, attrs, path) when is_binary(text) do
      taken = MapSet.new(attrs, &prop_name(&1.name))

      cond do
        String.contains?(text, "<") ->
          []

        name = Enum.find(~w(label text), &(not MapSet.member?(taken, &1))) ->
          [%{name: name, attr: nil, kind: :text, options: [], default: text}]

        true ->
          raise ArgumentError,
                "#{path}: the inner block's text prop needs a name, but label and text are attributes"
      end
    end

    defp slot_text(_variation, _attrs, _path), do: []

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

    # The library canvas's boards, in this order, and the components each holds
    # (`Doop.Library`). The stories' folder is flat, so this is where a component's category is
    # said; one missing from here goes to the board "Other", with a warning from mix doop.sync.
    @categories [
      {"Foundations", ~w(FigmaIcon)},
      {"Actions", ~w(Button IconButton Link LinkText Back PageActions)},
      {"Forms and inputs", ~w(InputText InputTextarea InputSelect InputCheckbox InputDate RadioGroup Switch SearchField
          SearchableSelect SegmentedControl FieldRow SimpleForm FileUpload MonthPicker
          MonthRangePicker YearPicker)},
      {"Feedback", ~w(Alert Badge EmptyState Tooltip UploadErrorMessages)},
      {"Navigation", ~w(Navbar Menu MenuItem Tabs SegmentBar FilterTabs FilterPills)},
      {"Overlays", ~w(Modal Dropdown DropdownOption Popover)},
      {"Data display", ~w(Card Avatar BankBadge InvoiceSourceBadge ExpectedTransactionBadge KsefConnection
          KsefConnectionConnected EntriesTable)},
      {"Layout", ~w(Header)}
    ]

    @category_of for {category, names} <- @categories,
                     name <- names,
                     into: %{},
                     do: {name, category}

    @doc "The library canvas's categories, in the order of its boards."
    @spec categories() :: [String.t()]
    def categories, do: Enum.map(@categories, &elem(&1, 0))

    @doc ~s(A component's category on the library canvas: "Other" for one the list lacks.)
    @spec category(String.t()) :: String.t()
    def category(name), do: Map.get(@category_of, name, "Other")

    @doc """
    Raises unless the app's Polish translations are in: without `priv/gettext/pl` Gettext renders
    the English msgids, and every component would be synced or checked in the wrong language.
    One known msgid is enough to tell.
    """
    @spec ensure_polish!() :: :ok
    def ensure_polish! do
      msgid = "Expected transaction"

      case Gettext.with_locale(Firmowid.Gettext, "pl", fn ->
             Gettext.gettext(Firmowid.Gettext, msgid)
           end) do
        ^msgid ->
          Mix.raise("Gettext has no Polish for #{inspect(msgid)}: copy priv/gettext/pl into this checkout")

        _polish ->
          :ok
      end
    end

    @doc "The app's built stylesheet, which the generated components take their rules from."
    @spec stylesheet() :: Css.t()
    # sobelow_skip ["Traversal.FileModule"]
    # A fixed path in the app's own priv directory.
    def stylesheet, do: :firmowid |> Application.app_dir("priv/static/assets/app.css") |> File.read!() |> Css.parse()

    @doc """
    `definition/2`, or the message of what it raised: a story's own code (its slots' HEEx, the
    component it renders) may raise anything, and one story must not stop the others.
    """
    @spec build(component(), Css.t()) :: {:ok, Generator.definition()} | {:error, String.t()}
    def build(component, sheet) do
      {:ok, definition(component, sheet)}
    rescue
      error -> {:error, Exception.message(error)}
    end

    @doc "The props as Doop offers them and the number of combinations, for a report."
    @spec signature(component()) :: String.t()
    def signature(component) do
      props =
        Enum.map_join(component.props, ", ", fn
          %{kind: :text, name: name} -> "#{name}: text"
          %{name: name, options: options} -> "#{name}: #{Enum.join(options, "|")}"
        end)

      "(#{props}) #{length(combinations(component))} combinations"
    end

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
      for %{attr: attr, name: name} = prop <- component.props,
          attr,
          into: component.fixed,
          do: {attr, arg(prop, Map.fetch!(args, name))}
    end

    defp slots(component, args) do
      case slot_prop(component) do
        nil -> component.slots
        prop -> [Map.fetch!(args, prop.name)]
      end
    end

    # The text prop typed into the inner block, the one prop that is no attribute.
    defp slot_prop(component), do: Enum.find(component.props, &is_nil(&1.attr))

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
            value <- [value(prop, values)],
            value != component.attr_defaults[attr],
            do: {attr, value}

      attrs =
        component.fixed
        |> Enum.sort()
        |> Enum.concat(props)
        |> Enum.map_join(&(" " <> attr_heex(&1)))

      slots =
        case slot_prop(component) do
          nil -> component.slots
          prop -> [slot_heex(value(prop, values))]
        end

      case slots do
        [] -> "<.#{name}#{attrs} />"
        slots -> "<.#{name}#{attrs}>#{Enum.join(slots)}</.#{name}>"
      end
    end

    defp value(%{kind: :boolean} = prop, values), do: to_string(Map.get(values, prop.name, prop.default)) == "true"

    # Doop has an enum's options as strings; the call takes the story's own term (:token, a list
    # of errors), the option whose string Doop's value is.
    defp value(%{kind: :enum} = prop, values) do
      case Map.fetch(values, prop.name) do
        {:ok, value} ->
          case Enum.find_index(prop.options, &(to_string(&1) == to_string(value))) do
            nil -> raise ArgumentError, "#{inspect(value)} is no option of #{prop.name}"
            index -> arg(prop, Enum.at(prop.options, index))
          end

        :error ->
          arg(prop, prop.default)
      end
    end

    defp value(prop, values), do: Map.get(values, prop.name, prop.default)

    defp attr_heex({name, {:eval, code}}), do: "#{name}={#{code}}"

    # HEEx passes a quoted attribute and slot text as written, so text with markup or entity
    # characters goes in as an Elixir string instead.
    defp attr_heex({name, value}) when is_binary(value) do
      if literal?(value), do: ~s(#{name}="#{value}"), else: "#{name}={#{string(value)}}"
    end

    defp attr_heex({name, value}), do: "#{name}={#{term(value)}}"

    defp term(value) when is_binary(value), do: string(value)
    defp term(list) when is_list(list), do: "[" <> Enum.map_join(list, ", ", &term/1) <> "]"
    # Maps sorted by key: the snippet is hashed, and a map's atom keys otherwise come in the order
    # the VM created the atoms in.
    defp term(value), do: inspect(value, custom_options: [sort_maps: true])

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
