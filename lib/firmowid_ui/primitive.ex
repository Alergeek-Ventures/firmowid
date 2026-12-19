defmodule FirmowidUI.Primitive do
  @moduledoc """
  Design-system components whose variants are exportable by construction.

      use FirmowidUI.Primitive

      variant :tone, ~w(neutral success danger), default: "neutral"

      styles :tone,
        neutral: "border border-grey-200 bg-white text-grey-900",
        success: "bg-moss-100 text-moss-900",
        danger: "bg-brick-100 text-brick-900"

      def alert(assigns) do
        ~H\"\"\"
        <div data-tone={@tone} class={["fw-alert flex gap-3", @class]}>…</div>
        \"\"\"
      end

  `variant/2,3` declares the Phoenix `attr` (with `values:` and `default:`) and records the
  variant for the next function component; `styles/2,3` maps its values to Tailwind classes.
  The classes never reach the template: at compile time they become rules keyed on the root's
  marker class (`fw-<component>`) and `data-<variant>`, which the `:primitives` Mix compiler
  collects into `assets/css/primitives.css`, where Tailwind's `@apply` builds them:

      :where(.fw-alert[data-tone="neutral"]) { @apply border border-grey-200 bg-white text-grey-900; }

  The condition sits in `:where()`, so a variant style weighs only its state (`:hover`, `>svg`),
  and the rules come after Tailwind's utilities: a caller's plain utility beats a resting variant
  style, and a variant's state style beats a caller's resting utility.

  At compile time the template (the `~H` source of each clause, read through `@on_definition`,
  not Phoenix's private tokenizer) must:

    * render one root element, reflect every variant on it as `data-<variant>={@<variant>}` and
      carry the markers in its `class`. A root that is itself a primitive (`<Module.fun>`) may
      instead pass a variant on as `<variant>={@<variant>}` when that primitive declares the
      variant with all its values: it reflects it as `data-<variant>` (MonthPicker's Button);
    * not read a variant, directly or through an assign the body computes from it, in a class
      expression, in a root attribute other than `data-*`, `role` and `aria-*` (the tag
      included), in a root spread, nor two variants in one `:if`;
    * give every `styles ... part:` an element with the class `fw-<component>-<part>`.

  Every clause with a body keeps its template inline, in `~H`, except a clause whose head matches
  a value listed in `unexported:` directly (`%{variant: "unstyled"} = assigns`): a different
  component in disguise, exempt from the checks. Each unexported value needs such a clause.
  Variant values are lowercase letters, digits, `-` and `_`, or `nil` (no attribute, Doop's
  `none`, so not `"none"` beside it); `styles` cannot key on `nil`. `__doop__/0`
  describes the module's primitives for the Doop export.
  """

  alias FirmowidUI.Primitive.Template

  defmacro __using__(_opts) do
    quote do
      import FirmowidUI.Primitive, only: [variant: 2, variant: 3, styles: 2, styles: 3]

      Module.register_attribute(__MODULE__, :primitive_pending, accumulate: true)
      Module.register_attribute(__MODULE__, :primitive_components, accumulate: true)
      Module.register_attribute(__MODULE__, :primitive_clauses, accumulate: true)
      Module.register_attribute(__MODULE__, :primitive_requires, accumulate: true)
      Module.register_attribute(__MODULE__, :primitive_css, persist: true)
      @on_definition FirmowidUI.Primitive
      @before_compile FirmowidUI.Primitive
    end
  end

  @doc """
  Declares a variant of the next function component: a Phoenix `attr` with `values:` and
  `default:`, reflected on the root as `data-<name>`. `from: Module` takes the values, default
  and styles from a `FirmowidUI.Primitive.Styles` module; `unexported:` lists values the attr
  accepts that are not design variants (each needs its own clause).
  """
  defmacro variant(name, values_or_opts, opts \\ []) do
    caller = __CALLER__

    {values, opts} =
      case Macro.expand(values_or_opts, caller) do
        [{key, _value} | _rest] = opts when is_atom(key) -> {nil, opts}
        values -> {values, opts}
      end

    {values, default, shared} = values!(name, values, opts, caller)
    unexported = Macro.expand(Keyword.get(opts, :unexported, []), caller)

    variant = %{
      name: name,
      values: values,
      default: default,
      unexported: unexported,
      shared: shared
    }

    attr_opts = [values: values ++ unexported, default: default] ++ Keyword.take(opts, [:doc])

    quote do
      @primitive_pending {:variant, unquote(Macro.escape(variant))}
      attr unquote(name), :string, unquote(attr_opts)
    end
  end

  # The values and default, given or from a shared styles module, checked.
  defp values!(name, values, opts, caller) do
    {values, default, shared} =
      case Keyword.fetch(opts, :from) do
        {:ok, module} ->
          module = Macro.expand(module, caller)

          %{values: values, default: default} =
            Code.ensure_compiled!(module).__primitive_variant__(name)

          {values, Keyword.get(opts, :default, default), module}

        :error ->
          {values, Keyword.get(opts, :default), nil}
      end

    check_values!(caller, caller.line, name, values, default)
    {values, default, shared}
  end

  @doc """
  Checks a variant's values and default: a literal list of strings a CSS attribute selector
  carries as written, and `nil` for no attribute (Doop's `none`, so not `"none"` as well).
  """
  @spec check_values!(Macro.Env.t(), pos_integer(), atom(), term(), term()) :: :ok
  def check_values!(env, line, name, values, default) do
    if not (is_list(values) and values != [] and Enum.all?(values, &(is_binary(&1) or is_nil(&1)))),
      do:
        compile_error!(
          env,
          line,
          "variant #{inspect(name)} needs a literal list of string values"
        )

    for value <- values, is_binary(value), not String.match?(value, ~r/\A[a-z0-9_-]+\z/) do
      compile_error!(
        env,
        line,
        "variant #{inspect(name)}: #{inspect(value)} may hold only lowercase letters, digits, - and _"
      )
    end

    if nil in values and "none" in values,
      do:
        compile_error!(
          env,
          line,
          ~s(variant #{inspect(name)} lists nil and "none": Doop names nil "none", so the two would be one)
        )

    if default not in values,
      do:
        compile_error!(
          env,
          line,
          "the default #{inspect(default)} of variant #{inspect(name)} is not one of #{inspect(values)}"
        )

    :ok
  end

  @doc """
  Maps a variant's values to Tailwind classes, for the component's root or, with `part:`, for its
  element carrying `fw-<component>-<part>`. A list of `variant: value` pairs as the first argument
  styles a combination (`styles [variant: "primary", accent: "teal"], "bg-teal-700"`); its rule
  comes after the single values', so it overrides them.
  """
  defmacro styles(key, classes, opts \\ []) do
    entry = %{key: key, classes: classes, part: Keyword.get(opts, :part), line: __CALLER__.line}

    quote do
      @primitive_pending {:styles, unquote(Macro.escape(entry))}
    end
  end

  @doc "Records each clause of a function component after `variant`/`styles` with its `~H` sources."
  # A component is a {name, arity}. The wrapper Phoenix's `attr` defaults define over the
  # component (it calls `super`) is not one of its clauses.
  def __on_definition__(env, :def, name, args, _guards, body) do
    pending = env.module |> Module.get_attribute(:primitive_pending) |> Enum.reverse()
    arity = length(args)

    clause = %{
      head: args,
      body?: body != nil,
      templates: Template.sigils(body),
      derived: Template.derived(body),
      line: env.line
    }

    cond do
      Template.phoenix_wrapper?(args, body) ->
        :ok

      pending != [] ->
        Module.delete_attribute(env.module, :primitive_pending)

        Module.put_attribute(env.module, :primitive_components, %{
          name: name,
          arity: arity,
          variants: for({:variant, variant} <- pending, do: variant),
          styles: for({:styles, styles} <- pending, do: styles),
          clauses: [clause]
        })

      Enum.any?(
        Module.get_attribute(env.module, :primitive_components),
        &({&1.name, &1.arity} == {name, arity})
      ) ->
        Module.put_attribute(env.module, :primitive_clauses, {{name, arity}, clause})

      true ->
        :ok
    end
  end

  def __on_definition__(_env, _kind, _name, _args, _guards, _body), do: :ok

  @doc "Checks the module's primitives and defines `__doop__/0` and the persisted `@primitive_css`."
  defmacro __before_compile__(env) do
    clauses = Module.get_attribute(env.module, :primitive_clauses)

    components =
      for component <- env.module |> Module.get_attribute(:primitive_components) |> Enum.reverse() do
        more =
          for {key, clause} <- Enum.reverse(clauses),
              key == {component.name, component.arity},
              do: clause

        %{component | clauses: component.clauses ++ more}
      end

    Enum.each(components, &check!(env, &1))

    # A root primitive's variants were read at compile time, inside this macro, where the compiler
    # does not see it. The same read in the module body makes this module compile-depend on that
    # one, so a change to its values checks this module again.
    requires =
      for module <- env.module |> Module.get_attribute(:primitive_requires) |> Enum.uniq(),
          do: quote(do: _ = unquote(module).__doop__())

    doop = Map.new(components, &{&1.name, doop(&1)})
    css = components |> Enum.map(&css(&1, env)) |> Enum.reject(&(&1 == "")) |> Enum.join("\n")

    quote do
      unquote_splicing(requires)
      @primitive_css unquote(css)

      @doc """
      The primitives of this module for the Doop export (`FirmowidWeb.Development.Doop`): per
      function component its variants, the enum props a designer picks.
      """
      def __doop__, do: unquote(Macro.escape(doop))
    end
  end

  ## The Doop description

  defp doop(component) do
    props =
      for variant <- component.variants do
        %{name: variant.name, options: variant.values, default: variant.default}
      end

    %{props: props}
  end

  ## CSS

  defp css(%{styles: []}, _env), do: ""

  defp css(component, env) do
    marker = marker(component.name)

    "/* #{inspect(env.module)}.#{component.name}/1 */\n" <>
      rules(component.styles, fn _variant -> marker end)
  end

  @doc """
  The CSS rules of a list of styles: single values first, then combinations, so a combination
  overrides the values it combines. `marker_of` gives the marker class a variant's rules key on.
  """
  @spec rules([map()], (atom() -> String.t())) :: String.t()
  def rules(styles, marker_of) do
    {single, combined} = Enum.split_with(styles, &is_atom(&1.key))

    single_rules =
      for %{key: variant, classes: classes, part: part} <- single,
          {value, utilities} <- classes do
        rule(marker_of.(variant), part, [{variant, to_string(value)}], utilities)
      end

    combined_rules =
      for %{key: [{first, _value} | _rest] = pairs, classes: utilities, part: part} <- combined do
        rule(marker_of.(first), part, pairs, utilities)
      end

    Enum.join(single_rules ++ combined_rules, "\n")
  end

  defp rule(marker, part, pairs, utilities) do
    condition =
      Enum.map_join(pairs, fn {variant, value} -> ~s([data-#{dasherize(variant)}="#{value}"]) end)

    target =
      if part, do: ".#{marker}#{condition} .#{marker}-#{part}", else: ".#{marker}#{condition}"

    ":where(#{target}) { @apply #{utilities}; }"
  end

  ## Checks

  defp check!(env, component) do
    Enum.each(component.styles, &check_styles!(env, component, &1))

    # The checks read the template from the function body; a .heex file or another function
    # rendering it would pass them unread.
    for clause <- component.clauses,
        clause.body?,
        clause.templates == [],
        not exempt?(clause, component) do
      compile_error!(
        env,
        clause.line,
        "#{component.name}: a primitive keeps its template inline, in ~H"
      )
    end

    for variant <- component.variants,
        value <- variant.unexported,
        not Enum.any?(
          component.clauses,
          &({variant.name, value} in Template.head_literals(&1.head))
        ) do
      compile_error!(
        env,
        hd(component.clauses).line,
        ~s(#{component.name}: the unexported #{inspect(value)} of #{inspect(variant.name)} needs its own clause, def #{component.name}(%{#{variant.name}: #{inspect(value)}} = assigns\))
      )
    end

    for clause <- component.clauses,
        not exempt?(clause, component),
        {line, template} <- clause.templates do
      check_template!(env, component, clause, line, template)
    end

    marker = marker(component.name)

    for %{part: part, line: line} <- component.styles,
        part,
        not Enum.any?(component.clauses, fn clause ->
          Enum.any?(clause.templates, fn {_line, template} ->
            Template.class_token?(template, "#{marker}-#{part}")
          end)
        end) do
      compile_error!(
        env,
        line,
        "#{component.name}: styles for the part #{inspect(part)}, but no element has the class #{marker}-#{part}"
      )
    end
  end

  # Doop's props sit on one root element: the template starts with it, renders it once and
  # nothing beside it.
  defp check_one_root!(env, component, template, line, root_line, attributes) do
    if not Template.starts_with_tag?(template),
      do:
        compile_error!(
          env,
          root_line,
          "#{component.name}: a primitive's template starts with its root element; text or an expression comes before it"
        )

    for {attr_line, attr, _expr} <- attributes, attr in [":for", ":if"] do
      compile_error!(
        env,
        attr_line,
        "#{component.name}: #{attr} on the root renders other than one root element; put it inside"
      )
    end

    if sibling = Template.sibling(template, line),
      do:
        compile_error!(
          env,
          sibling,
          "#{component.name}: a primitive renders one root element, which Doop's props sit on; this is beside it"
        )
  end

  defp check_template!(env, component, clause, line, template) do
    names = variant_names(component)
    {root_line, root} = Template.root(template, line)
    reads = &reads(&1, clause.derived, names)
    attributes = Template.attributes(root, root_line)
    inner = inner_variants(env, Template.tag_name(root))

    passed =
      for {_line, attr, _expr} = attribute <- attributes,
          Enum.any?(component.variants, &passes?(attribute, &1, inner)),
          do: attr

    check_one_root!(env, component, template, line, root_line, attributes)

    for variant <- component.variants,
        reflected = "data-#{dasherize(variant.name)}={@#{variant.name}}",
        not Enum.any?(attributes, &(reflects?(&1, variant.name) or passes?(&1, variant, inner))) do
      compile_error!(
        env,
        root_line,
        "#{component.name}: the root must reflect the variant #{inspect(variant.name)}: add #{reflected}#{local_hint(root)}"
      )
    end

    for needed <- markers(component), not Template.class_token?(root, needed) do
      compile_error!(
        env,
        root_line,
        ~s(#{component.name}: the root's class must include "#{needed}")
      )
    end

    # The offenders are listed first and the first one raises: a comprehension whose body always
    # raises has no local return, which Dialyzer reports.
    root_reads =
      for {attr_line, attr, refs} <- Template.attribute_refs(root, root_line),
          not exported_attribute?(attr),
          attr not in passed,
          variant <- reads.(refs),
          do: {attr_line, attr, variant}

    with [{attr_line, attr, variant} | _] <- root_reads do
      what = if attr == "", do: "a spread {…} on the root", else: "the root attribute #{attr}"

      compile_error!(
        env,
        attr_line,
        "#{component.name}: #{what} reads the variant #{inspect(variant)}; Doop sets only data-* on the root"
      )
    end

    class_reads =
      for {class_line, refs} <- Template.class_refs(template, line),
          variant <- reads.(refs),
          do: {class_line, variant}

    with [{class_line, variant} | _] <- class_reads do
      compile_error!(
        env,
        class_line,
        "#{component.name}: a class reads the variant #{inspect(variant)}; give its classes with styles #{inspect(variant)}, …"
      )
    end

    for {if_line, refs} <- Template.if_refs(template, line),
        used = reads.(refs),
        length(used) > 1 do
      compile_error!(
        env,
        if_line,
        "#{component.name}: this :if reads #{Enum.map_join(used, " and ", &inspect/1)}; Doop keeps an element by one variant"
      )
    end
  end

  # Whether a root attribute is `data-<variant>={@<variant>}`, by its exact name.
  defp reflects?({_line, attr, {:@, _meta, [{name, _m, context}]}}, name) when is_atom(context),
    do: attr == "data-#{dasherize(name)}"

  defp reflects?(_attribute, _name), do: false

  # A primitive root reflects what it is passed (`size={@size}`) when it declares the variant
  # with every value of ours: its own data-size then keys our rules too, in Doop as in the app.
  defp passes?({_line, attr, {:@, _meta, [{name, _m, context}]}}, %{name: name, values: values}, inner)
       when is_atom(context), do: attr == Atom.to_string(name) and values -- Map.get(inner, name, []) == []

  defp passes?(_attribute, _variant, _inner), do: false

  # A primitive root passes a variant on only in the remote form, which names its module.
  defp local_hint(root) do
    if String.starts_with?(Template.tag_name(root) || "", "."),
      do: ", or render the primitive root in the remote form <Module.fun> to pass it on",
      else: ""
  end

  # The variants of a primitive the root renders (`<FirmowidUI.Components.Button.button>`, or
  # through an alias), by name with their values; none for an element or another component.
  defp inner_variants(env, tag) do
    with [_tag, alias_name, fun] <- Regex.run(~r/\A([A-Z][\w.]*)\.([a-z_]\w*)\z/, tag || ""),
         {:ok, module} <- aliased(env, String.split(alias_name, ".")),
         {:module, module} <- Code.ensure_compiled(module),
         true <- function_exported?(module, :__doop__, 0),
         :ok <- Module.put_attribute(env.module, :primitive_requires, module),
         {_name, %{props: props}} <-
           Enum.find(module.__doop__(), &(Atom.to_string(elem(&1, 0)) == fun)) do
      Map.new(props, &{&1.name, &1.options})
    else
      _other -> %{}
    end
  end

  # The module a tag names, through the module's aliases; only an existing atom, as the module
  # it names must exist.
  defp aliased(env, [first | rest]) do
    base =
      Enum.find_value(env.aliases, [first], fn {as, full} -> inspect(as) == first && [full] end)

    {:ok, Module.safe_concat(base ++ rest)}
  rescue
    ArgumentError -> :error
  end

  # The variants an expression reads, directly (`@tone`) or through the assigns the body computes
  # from them, transitively (`:classes` from `:color` from `:tone`;
  # `assign(assigns, :classes, classes(assigns))` reads them all).
  defp reads(refs, derived, names) do
    refs
    |> expand(derived, MapSet.new())
    |> then(&if(:all in &1, do: names, else: &1))
    |> Enum.filter(&(&1 in names))
    |> Enum.uniq()
  end

  defp expand(refs, derived, seen) do
    Enum.flat_map(refs, fn ref ->
      cond do
        MapSet.member?(seen, ref) -> []
        Map.get(derived, ref) == :all -> [:all]
        from = Map.get(derived, ref) -> [ref | expand(from, derived, MapSet.put(seen, ref))]
        true -> [ref]
      end
    end)
  end

  # The root attributes a variant may set: Doop renders data-* itself and role and aria-* do not
  # paint; the class has its own check. `tag_name` of a dynamic tag, any other attribute and a
  # spread may not.
  defp exported_attribute?(attr), do: attr in ["class", "role"] or String.starts_with?(attr, ["data-", "aria-"])

  @doc """
  Checks a `styles` entry of `component` (a primitive or a `FirmowidUI.Primitive.Styles`
  module): its variants and values exist and its classes are literal strings `@apply` can carry.
  """
  @spec check_styles!(Macro.Env.t(), map(), map()) :: :ok
  def check_styles!(env, component, %{key: key, classes: classes, line: line}) do
    if is_atom(key) and not (is_list(classes) and Keyword.keyword?(classes)),
      do:
        compile_error!(
          env,
          line,
          "#{component.name}: styles #{inspect(key)} takes literal value: \"classes\" pairs, got #{Macro.to_string(classes)}"
        )

    {pairs, sets} =
      if is_atom(key),
        do:
          {for(
             {value, _set} <- classes,
             do: {key, if(is_nil(value), do: nil, else: to_string(value))}
           ), Keyword.values(classes)},
        else: {key, [classes]}

    Enum.each(pairs, &check_pair!(env, component, line, &1))
    Enum.each(sets, &check_set!(env, component, line, &1))
  end

  defp check_pair!(env, component, line, {variant, nil}) do
    compile_error!(
      env,
      line,
      "#{component.name}: styles cannot key #{inspect(variant)} on nil, which renders no attribute; give those classes to the other values or the base"
    )
  end

  defp check_pair!(env, component, line, {variant, value}) do
    case Enum.find(component.variants, &(&1.name == variant)) do
      nil ->
        compile_error!(
          env,
          line,
          "#{component.name}: styles for #{inspect(variant)}, which is not one of its variants"
        )

      %{values: values} ->
        if value not in values,
          do:
            compile_error!(
              env,
              line,
              "#{component.name}: #{inspect(value)} is not a value of the variant #{inspect(variant)} (#{Enum.join(values, ", ")})"
            )
    end
  end

  defp check_set!(env, component, line, set) do
    if not is_binary(set),
      do:
        compile_error!(
          env,
          line,
          "#{component.name}: styles take literal class strings, got #{Macro.to_string(set)}"
        )

    for token <- String.split(set), unkeyable?(token) do
      compile_error!(
        env,
        line,
        "#{component.name}: #{token} cannot be keyed on a variant: a group/peer marker or marker class belongs in the template"
      )
    end
  end

  # What `@apply` cannot carry: the group and peer markers and our own marker classes.
  defp unkeyable?(token), do: String.match?(token, ~r/^(group|peer)(\/[\w-]+)?$|^fw-|[{}]/)

  ## Helpers

  defp exempt?(%{head: head}, component) do
    literals = Template.head_literals(head)

    Enum.any?(component.variants, fn variant ->
      Enum.any?(variant.unexported, &({variant.name, &1} in literals))
    end)
  end

  defp variant_names(component), do: Enum.map(component.variants, & &1.name)

  defp markers(component) do
    shared =
      for %{shared: module, name: name} <- component.variants,
          module,
          uniq: true,
          do: module.__primitive_variant__(name).marker

    Enum.uniq([marker(component.name) | shared])
  end

  @doc "The marker class of a component: `fw-search-field` for `search_field/1`."
  @spec marker(atom()) :: String.t()
  def marker(name), do: "fw-" <> String.replace(Atom.to_string(name), "_", "-")

  defp dasherize(name), do: name |> Atom.to_string() |> String.replace("_", "-")

  @doc "Raises a compile error at `line` of the module's file."
  @spec compile_error!(Macro.Env.t(), pos_integer(), String.t()) :: no_return()
  def compile_error!(env, line, message), do: raise(CompileError, file: env.file, line: line, description: message)
end
