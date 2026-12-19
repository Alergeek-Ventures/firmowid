defmodule FirmowidUI.Primitive.Template do
  @moduledoc """
  What `FirmowidUI.Primitive` reads of a component's `~H` source at compile time: the root's
  opening tag, the `class` and `:if={…}` attributes and the elements after the root, found by a
  scan of tags, braces and quotes (each string ends at its own delimiter) and parsed as Elixir.
  Comments are blanked first. It does not tokenize HEEx (Phoenix's tokenizer is private), so it
  sees only what is written literally in the template.
  """

  alias Phoenix.Component.Declarative

  @doc "The `~H` templates of a function body as `{line of their first line, source}`."
  @spec sigils(Macro.t()) :: [{pos_integer(), String.t()}]
  def sigils(body) do
    {_ast, found} =
      Macro.prewalk(body, [], fn
        {:sigil_H, meta, [{:<<>>, _m, parts}, _modifiers]} = node, acc ->
          offset = if meta[:delimiter] == ~s("""), do: 1, else: 0

          {node,
           [
             {(meta[:line] || 1) + offset,
              parts |> Enum.map_join(&if(is_binary(&1), do: &1, else: " ")) |> blank_comments()}
             | acc
           ]}

        node, acc ->
          {node, acc}
      end)

    Enum.reverse(found)
  end

  # HEEx and HTML comments become spaces, their newlines kept, so nothing in them is read and the
  # lines still count.
  defp blank_comments(source) do
    Regex.replace(~r/<%!--.*?--%>|<!--.*?-->/s, source, fn comment ->
      String.replace(comment, ~r/[^\n]/, " ")
    end)
  end

  @doc "The root element's opening tag (up to its `>`) and its line."
  @spec root(String.t(), pos_integer()) :: {pos_integer(), String.t()}
  def root(template, line) do
    start = root_start(template)
    tag = opening(binary_part(template, start, byte_size(template) - start))
    {line + newlines(binary_part(template, 0, start)), tag}
  end

  defp root_start(template), do: byte_size(template) - byte_size(String.trim_leading(template))

  @doc "The name of a tag (`div`, `.link`, `FirmowidUI.Components.Button.button`), from its opening."
  @spec tag_name(String.t()) :: String.t() | nil
  def tag_name(tag) do
    case Regex.run(~r/\A<([A-Za-z.][\w.]*)/, tag) do
      [_match, name] -> name
      nil -> nil
    end
  end

  @doc "Whether the template starts, after comments and whitespace, with an opening tag."
  @spec starts_with_tag?(String.t()) :: boolean()
  def starts_with_tag?(template), do: template |> String.trim_leading() |> String.match?(~r/\A<[A-Za-z.]/)

  @doc """
  The line of what the template renders beside its root element, if anything: a sibling element,
  text or an expression after the root closes.
  """
  @spec sibling(String.t(), pos_integer()) :: pos_integer() | nil
  def sibling(template, line) do
    start = root_start(template)
    finish = start + element_size(binary_part(template, start, byte_size(template) - start))
    rest = binary_part(template, finish, byte_size(template) - finish)
    trimmed = String.trim_leading(rest)

    if trimmed != "" do
      at = byte_size(template) - byte_size(trimmed)
      line + newlines(binary_part(template, 0, at))
    end
  end

  # The bytes of the element that opens the text, up to its closing tag.
  defp element_size(text) do
    tag = opening(text)
    if self_closing?(tag), do: byte_size(tag), else: content_size(text, byte_size(tag), 1)
  end

  @void ~w(area base br col embed hr img input link meta source track wbr)

  defp self_closing?(tag) do
    name =
      case Regex.run(~r/^<([^\s>\/]+)/, tag, capture: :all_but_first) do
        [name] -> String.downcase(name)
        nil -> ""
      end

    String.ends_with?(tag, "/>") or name in @void
  end

  defp content_size(_text, at, 0), do: at
  defp content_size(text, at, _depth) when at >= byte_size(text), do: at

  defp content_size(text, at, depth) do
    rest = binary_part(text, at, byte_size(text) - at)

    cond do
      String.starts_with?(rest, "<%") ->
        [eex | _rest] = :binary.split(rest, "%>")
        content_size(text, at + byte_size(eex) + 2, depth)

      String.starts_with?(rest, "</") ->
        [closing | _rest] = :binary.split(rest, ">")
        content_size(text, at + byte_size(closing) + 1, depth - 1)

      Regex.match?(~r/^<[A-Za-z.:]/, rest) ->
        tag = opening(rest)

        content_size(
          text,
          at + byte_size(tag),
          if(self_closing?(tag), do: depth, else: depth + 1)
        )

      String.starts_with?(rest, "{") ->
        case balanced(binary_part(rest, 1, byte_size(rest) - 1)) do
          {:ok, source} -> content_size(text, at + byte_size(source) + 2, depth)
          :error -> byte_size(text)
        end

      true ->
        content_size(text, at + 1, depth)
    end
  end

  @doc """
  Whether a class token is in a `class` attribute of the text: a quoted `class="…"` or a string
  literal in a `class={…}` expression.
  """
  @spec class_token?(String.t(), String.t()) :: boolean()
  def class_token?(text, token), do: token in Enum.flat_map(class_literals(text), &String.split/1)

  defp class_literals(text) do
    quoted =
      for [_all | values] <- Regex.scan(~r/\sclass=(?:"([^"]*)"|'([^']*)')/, text),
          do: Enum.join(values)

    expressions =
      for {_line, _name, expr} <- expressions(text, 1, ~r/\s(class)=\{/),
          literal <- strings(expr),
          do: literal

    quoted ++ expressions
  end

  defp strings(expr) do
    {_ast, found} =
      Macro.prewalk(expr, [], fn
        literal, acc when is_binary(literal) -> {literal, [literal | acc]}
        node, acc -> {node, acc}
      end)

    found
  end

  @doc "Each `name={expr}` attribute and `{spread}` (named \"\") of an opening tag with its expression."
  @spec attributes(String.t(), pos_integer()) :: [{pos_integer(), String.t(), Macro.t()}]
  def attributes(tag, line), do: expressions(tag, line, ~r/\s([:\w-]*)=?\{/)

  @doc "Each `name={expr}` attribute and `{spread}` (named \"\") of an opening tag with the assigns it reads."
  @spec attribute_refs(String.t(), pos_integer()) :: [{pos_integer(), String.t(), [atom()]}]
  def attribute_refs(tag, line) do
    for {attr_line, name, expr} <- attributes(tag, line), do: {attr_line, name, refs(expr)}
  end

  @doc "The assigns each `class={…}` in the template reads, with its line."
  @spec class_refs(String.t(), pos_integer()) :: [{pos_integer(), [atom()]}]
  def class_refs(template, line),
    do: for({l, _name, expr} <- expressions(template, line, ~r/\s(class)=\{/), do: {l, refs(expr)})

  @doc "The assigns each `:if={…}` in the template reads, with its line."
  @spec if_refs(String.t(), pos_integer()) :: [{pos_integer(), [atom()]}]
  def if_refs(template, line),
    do: for({l, _name, expr} <- expressions(template, line, ~r/\s(:if)=\{/), do: {l, refs(expr)})

  @doc """
  The assigns a function body computes with `assign/2,3` (piped or not), each with the assigns
  its expression reads; `:all` when it passes `assigns` whole (`link_classes(assigns)`).
  """
  @spec derived(Macro.t()) :: %{atom() => [atom()] | :all}
  def derived(body) do
    {_ast, found} =
      Macro.prewalk(body, %{}, fn
        {:assign, _meta, args} = node, acc when is_list(args) ->
          {node, Enum.reduce(assigned(args), acc, &merge_derived/2)}

        node, acc ->
          {node, acc}
      end)

    found
  end

  # An assign set again (`:color` from `assigns.color`) keeps what it was computed from before.
  defp merge_derived({key, refs}, acc), do: Map.update(acc, key, refs, &merge_refs(&1, refs))

  defp merge_refs(:all, _refs), do: :all
  defp merge_refs(_refs, :all), do: :all
  defp merge_refs(earlier, refs), do: Enum.uniq(earlier ++ refs)

  defp assigned([_assigns, key, expr]) when is_atom(key), do: [{key, body_refs(expr)}]
  defp assigned([key, expr]) when is_atom(key), do: [{key, body_refs(expr)}]
  defp assigned([_assigns, pairs]) when is_list(pairs), do: assigned([pairs])

  defp assigned([pairs]) when is_list(pairs), do: for({key, expr} <- pairs, is_atom(key), do: {key, body_refs(expr)})

  defp assigned(_args), do: []

  # `assigns.tone` reads tone; `assigns` anywhere else may read any of them.
  defp body_refs(expr) do
    {_ast, found} =
      Macro.prewalk(expr, [], fn
        {{:., _meta, [{:assigns, _m, context}, field]}, _m2, []}, acc when is_atom(context) ->
          {:ok, [field | acc]}

        {:assigns, _meta, context} = node, acc when is_atom(context) ->
          {node, [:all | acc]}

        node, acc ->
          {node, acc}
      end)

    if :all in found, do: :all, else: Enum.uniq(found)
  end

  @doc ~s|The literal `key: "value"` pairs a clause head matches directly (`%{variant: "unstyled"} = assigns`), not inside a nested map.|
  @spec head_literals([Macro.t()]) :: [{atom(), String.t()}]
  def head_literals(args), do: Enum.flat_map(args, &direct_literals/1)

  defp direct_literals({:=, _meta, [left, right]}), do: direct_literals(left) ++ direct_literals(right)

  # Phoenix.Component wraps a component's map pattern to check it.
  defp direct_literals({{:., _m, [Declarative, :__pattern__!]}, _meta, [_kind, pattern]}), do: direct_literals(pattern)

  defp direct_literals({:%{}, _meta, pairs}) when is_list(pairs),
    do: for({key, value} <- pairs, is_atom(key) and is_binary(value), do: {key, value})

  defp direct_literals(_arg), do: []

  @doc """
  Whether a clause is the wrapper Phoenix's `attr` defaults define over a component through
  `defoverridable`: its one argument is `assigns` from `Phoenix.Component.Declarative` and it
  ends calling `super`.
  """
  @spec phoenix_wrapper?([Macro.t()], Macro.t()) :: boolean()
  def phoenix_wrapper?([{:assigns, _meta, Declarative}], body), do: match?({:super, _m, [_assigns]}, last(body))

  def phoenix_wrapper?(_args, _body), do: false

  defp last(do: expr), do: last(expr)
  defp last({:__block__, _meta, [_first | _rest] = exprs}), do: List.last(exprs)
  defp last(expr), do: expr

  defp expressions(text, line, regex) do
    regex
    |> Regex.scan(text, return: :index)
    |> Enum.flat_map(fn [{start, length}, {name_start, name_length}] ->
      from = start + length

      with {:ok, source} <- balanced(binary_part(text, from, byte_size(text) - from)),
           {:ok, expr} <- Code.string_to_quoted(source) do
        [
          {line + newlines(binary_part(text, 0, start + 1)), binary_part(text, name_start, name_length), expr}
        ]
      else
        _unreadable -> []
      end
    end)
  end

  defp refs(expr) do
    {_ast, found} =
      Macro.prewalk(expr, [], fn
        {:@, _meta, [{name, _m, context}]} = node, acc when is_atom(name) and is_atom(context) ->
          {node, [name | acc]}

        {{:., _meta, [{:assigns, _m, _c}, name]}, _m2, []} = node, acc ->
          {node, [name | acc]}

        node, acc ->
          {node, acc}
      end)

    Enum.reverse(found)
  end

  defp newlines(text), do: text |> :binary.matches("\n") |> length()

  # An Elixir expression up to its closing brace. `quote` is the delimiter of the string being
  # read (" or '), or nil: a string ends only at its own delimiter.
  defp balanced(text), do: balanced(text, 0, nil, [])
  defp balanced(<<>>, _depth, _quote, _acc), do: :error

  defp balanced(<<"\\", char, rest::binary>>, depth, quote, acc) when quote != nil,
    do: balanced(rest, depth, quote, [acc, ?\\, char])

  defp balanced(<<quote, rest::binary>>, depth, quote, acc), do: balanced(rest, depth, nil, [acc, quote])

  defp balanced(<<quote, rest::binary>>, depth, nil, acc) when quote in [?", ?'],
    do: balanced(rest, depth, quote, [acc, quote])

  defp balanced(<<"{", rest::binary>>, depth, nil, acc), do: balanced(rest, depth + 1, nil, [acc, ?{])

  defp balanced(<<"}", _rest::binary>>, 0, nil, acc), do: {:ok, IO.iodata_to_binary(acc)}

  defp balanced(<<"}", rest::binary>>, depth, nil, acc), do: balanced(rest, depth - 1, nil, [acc, ?}])

  defp balanced(<<char, rest::binary>>, depth, quote, acc), do: balanced(rest, depth, quote, [acc, char])

  # An opening tag up to its `>`: attribute values in " or ', expressions in braces.
  defp opening(text), do: opening(text, 0, nil, [])
  defp opening(<<>>, _depth, _quote, acc), do: IO.iodata_to_binary(acc)
  defp opening(<<">", _rest::binary>>, 0, nil, acc), do: IO.iodata_to_binary([acc, ?>])

  defp opening(<<"\\", char, rest::binary>>, depth, quote, acc) when depth > 0 and quote != nil,
    do: opening(rest, depth, quote, [acc, ?\\, char])

  defp opening(<<quote, rest::binary>>, depth, quote, acc), do: opening(rest, depth, nil, [acc, quote])

  defp opening(<<quote, rest::binary>>, depth, nil, acc) when quote in [?", ?'],
    do: opening(rest, depth, quote, [acc, quote])

  defp opening(<<"{", rest::binary>>, depth, nil, acc), do: opening(rest, depth + 1, nil, [acc, ?{])

  defp opening(<<"}", rest::binary>>, depth, nil, acc), do: opening(rest, depth - 1, nil, [acc, ?}])

  defp opening(<<char, rest::binary>>, depth, quote, acc), do: opening(rest, depth, quote, [acc, char])
end
