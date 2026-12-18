if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule FirmowidWeb.Development.Doop.Css do
    @moduledoc """
    The app's built stylesheet (`priv/static/assets/app.css`, Tailwind's output) read as far as
    a Doop component needs it: its rules in order with the layer and the `@media`/`@supports`
    they sit in, the theme tokens `:root` declares, the `@property` initial values, the
    `@font-face` descriptors, and what the page's root elements give a component to inherit.

    The reader handles CSS as Tailwind writes it: blocks, declarations, strings, comments,
    escapes and parentheses. It is not a general CSS parser.
    """

    @type item :: {:decl, String.t()} | {:block, String.t(), [item()]}
    @type rule :: %{
            layer: String.t() | nil,
            chain: [String.t()],
            selectors: [String.t()],
            nesting: [String.t()],
            decls: [String.t()]
          }
    @type t :: %{
            rules: [rule()],
            theme: %{String.t() => String.t()},
            properties: %{String.t() => String.t()},
            fonts: [%{String.t() => String.t()}]
          }

    @inherited ~w(font-family font-size font-weight font-style line-height letter-spacing word-spacing color
                  text-transform text-rendering -webkit-font-smoothing font-feature-settings
                  font-variation-settings tab-size font-kerning)

    # What a root inherits where no rule says otherwise: the browser's initial values.
    @initial %{
      "font-size" => "16px",
      "font-weight" => "400",
      "font-style" => "normal",
      "line-height" => "normal",
      "letter-spacing" => "normal",
      "word-spacing" => "normal",
      "color" => "#000",
      "text-transform" => "none",
      "text-rendering" => "auto",
      "-webkit-font-smoothing" => "auto",
      "font-feature-settings" => "normal",
      "font-variation-settings" => "normal",
      "tab-size" => "8",
      "font-kerning" => "auto"
    }

    @doc "Reads a stylesheet."
    @spec parse(String.t()) :: t()
    def parse(css) do
      {items, _rest} = items(css, [], [])
      rules = rules(items, [], nil)

      %{
        rules: rules,
        theme: theme(rules),
        properties:
          for(
            {:block, "@property " <> name, body} <- items,
            into: %{},
            do: {String.trim(name), initial_value(body)}
          ),
        fonts:
          for(
            {:block, "@font-face", body} <- items,
            do: Map.new(for({:decl, decl} <- body, do: split_decl(decl)))
          )
      }
    end

    defp initial_value(body) do
      Enum.find_value(body, "initial", fn
        {:decl, "initial-value" <> _ = decl} -> decl |> split_decl() |> elem(1)
        _item -> nil
      end)
    end

    # Items of a block body, up to its closing brace.
    defp items(<<>>, buffer, acc), do: {Enum.reverse(add_decl(buffer, acc)), <<>>}

    defp items("/*" <> rest, buffer, acc), do: rest |> :binary.split("*/") |> List.last() |> items(buffer, acc)

    defp items("\\" <> <<char::utf8, rest::binary>>, buffer, acc), do: items(rest, [buffer, ?\\, <<char::utf8>>], acc)

    defp items(<<quote, _rest::binary>> = css, buffer, acc) when quote in [?", ?'] do
      {string, rest} = string(css)
      items(rest, [buffer, string], acc)
    end

    defp items("(" <> _rest = css, buffer, acc) do
      {group, rest} = balanced(css)
      items(rest, [buffer, group], acc)
    end

    defp items(";" <> rest, buffer, acc), do: items(rest, [], add_decl(buffer, acc))

    defp items("{" <> rest, buffer, acc) do
      {children, rest} = items(rest, [], [])

      items(rest, [], [{:block, buffer |> IO.iodata_to_binary() |> String.trim(), children} | acc])
    end

    defp items("}" <> rest, buffer, acc), do: {Enum.reverse(add_decl(buffer, acc)), rest}

    defp items(<<char::utf8, rest::binary>>, buffer, acc), do: items(rest, [buffer, <<char::utf8>>], acc)

    defp add_decl(buffer, acc) do
      case buffer |> IO.iodata_to_binary() |> String.trim() do
        "" -> acc
        text -> [{:decl, text} | acc]
      end
    end

    defp string(<<quote, rest::binary>>), do: string(rest, quote, [quote])

    defp string("\\" <> <<char::utf8, rest::binary>>, quote, acc), do: string(rest, quote, [acc, ?\\, <<char::utf8>>])

    defp string(<<quote, rest::binary>>, quote, acc), do: {IO.iodata_to_binary([acc, quote]), rest}

    defp string(<<char::utf8, rest::binary>>, quote, acc), do: string(rest, quote, [acc, <<char::utf8>>])

    # A parenthesised group with what it nests, as written.
    defp balanced(css), do: balanced(css, 0, [])
    defp balanced("(" <> rest, depth, acc), do: balanced(rest, depth + 1, [acc, ?(])
    defp balanced(")" <> rest, 1, acc), do: {IO.iodata_to_binary([acc, ?)]), rest}
    defp balanced(")" <> rest, depth, acc), do: balanced(rest, depth - 1, [acc, ?)])

    defp balanced("\\" <> <<char::utf8, rest::binary>>, depth, acc), do: balanced(rest, depth, [acc, ?\\, <<char::utf8>>])

    defp balanced(<<quote, _rest::binary>> = css, depth, acc) when quote in [?", ?'] do
      {string, rest} = string(css)
      balanced(rest, depth, [acc, string])
    end

    defp balanced(<<char::utf8, rest::binary>>, depth, acc), do: balanced(rest, depth, [acc, <<char::utf8>>])

    defp rules(items, chain, layer) do
      Enum.flat_map(items, fn
        {:block, "@layer " <> name, children} ->
          rules(children, chain, String.trim(name))

        {:block, "@" <> at = prelude, children} ->
          if String.starts_with?(at, ["media", "supports", "container"]),
            do: rules(children, chain ++ [prelude], layer),
            else: []

        {:block, selector, children} ->
          style_rules(
            %{layer: layer, chain: chain, selectors: split_list(selector), nesting: []},
            children
          )

        {:decl, _statement} ->
          []
      end)
    end

    # A style rule and what it nests, flattened in order: Tailwind's development build keeps the
    # nesting `@apply` writes (`&:hover` inside `@media` inside the rule, `&::before`). Each run of
    # declarations is a rule in its place between the nested blocks, so the cascade order holds.
    # A rule keeps its top-level selectors, which decide whether it applies to a component, and the
    # path of nested selectors (`nesting`, joined by `nest/2`); a nested `@media`/`@supports`
    # joins the chain.
    defp style_rules(scope, children) do
      children
      |> Enum.chunk_by(&match?({:decl, _decl}, &1))
      |> Enum.flat_map(fn
        [{:decl, _decl} | _rest] = decls ->
          [Map.put(scope, :decls, for({:decl, decl} <- decls, do: decl))]

        blocks ->
          Enum.flat_map(blocks, fn
            {:block, "@" <> _at = prelude, kids} ->
              style_rules(%{scope | chain: scope.chain ++ [prelude]}, kids)

            {:block, nested, kids} ->
              style_rules(%{scope | nesting: scope.nesting ++ [nested]}, kids)
          end)
      end)
    end

    @doc """
    Selectors with a nesting path applied: each nested selector takes each parent for its `&`, or
    has it as its ancestor.
    """
    @spec nest([String.t()], [String.t()]) :: [String.t()]
    def nest(selectors, nesting) do
      Enum.reduce(nesting, selectors, fn nested, parents ->
        for parent <- parents, selector <- split_list(nested) do
          if String.contains?(selector, "&"),
            do: String.replace(selector, "&", parent),
            else: "#{parent} #{selector}"
        end
      end)
    end

    # Theme tokens: the custom properties :root declares outside @media and @supports.
    defp theme(rules) do
      for %{chain: [], nesting: [], selectors: selectors, decls: decls} <- rules,
          ":root" in selectors,
          decl <- decls,
          String.starts_with?(decl, "--"),
          into: %{},
          do: split_decl(decl)
    end

    @doc "A declaration as `{property, value}`, the value as written (with any `!important`)."
    @spec split_decl(String.t()) :: {String.t(), String.t()}
    def split_decl(decl) do
      [name, value] = String.split(decl, ":", parts: 2)
      {String.trim(name), String.trim(value)}
    end

    @doc "`var(--token)` and `var(--token, fallback)` with theme tokens replaced by their values."
    @spec resolve(String.t(), map()) :: String.t()
    def resolve(value, theme), do: resolve(value, theme, 0)

    defp resolve(value, _theme, 8), do: value

    defp resolve(value, theme, depth) do
      case :binary.split(value, "var(") do
        [_no_var] ->
          value

        [before, rest] ->
          {group, after_var} = balanced("(" <> rest)
          inner = binary_part(group, 1, byte_size(group) - 2)
          {name, fallback} = var_parts(inner)

          replaced =
            case {Map.fetch(theme, name), fallback} do
              {{:ok, token}, _fallback} -> resolve(token, theme, depth + 1)
              {:error, nil} -> "var(#{name})"
              {:error, fallback} -> "var(#{name}, #{resolve(fallback, theme, depth + 1)})"
            end

          before <> replaced <> resolve(after_var, theme, depth)
      end
    end

    defp var_parts(inner) do
      case String.split(inner, ",", parts: 2) do
        [name] -> {String.trim(name), nil}
        [name, fallback] -> {String.trim(name), String.trim(fallback)}
      end
    end

    @doc """
    What a component's root inherits on an app page: the initial values, then what the rules for
    `html` (and `:host`) and `body` declare, outside `@media` and `@supports`.
    """
    @spec inherited(t()) :: [{String.t(), String.t()}]
    def inherited(%{rules: rules, theme: theme}) do
      declared =
        for element <- [["html", ":host"], ["body"]],
            %{chain: [], nesting: [], selectors: selectors, decls: decls} <- rules,
            Enum.any?(selectors, &(&1 in element)),
            decl <- decls,
            {name, value} = split_decl(decl),
            name in @inherited,
            do: {name, resolve(value, theme)}

      values = Enum.into(declared, @initial)
      for name <- @inherited, Map.has_key?(values, name), do: {name, values[name]}
    end

    @doc "A selector list split at its top-level commas."
    @spec split_list(String.t()) :: [String.t()]
    def split_list(selector), do: selector |> split_list(0, [], []) |> Enum.map(&String.trim/1)

    defp split_list(<<>>, _depth, current, acc), do: Enum.reverse([IO.iodata_to_binary(current) | acc])

    defp split_list("," <> rest, 0, current, acc), do: split_list(rest, 0, [], [IO.iodata_to_binary(current) | acc])

    defp split_list("\\" <> <<char::utf8, rest::binary>>, depth, current, acc),
      do: split_list(rest, depth, [current, ?\\, <<char::utf8>>], acc)

    defp split_list(<<open, rest::binary>>, depth, current, acc) when open in [?(, ?[],
      do: split_list(rest, depth + 1, [current, open], acc)

    defp split_list(<<close, rest::binary>>, depth, current, acc) when close in [?), ?]],
      do: split_list(rest, depth - 1, [current, close], acc)

    defp split_list(<<char::utf8, rest::binary>>, depth, current, acc),
      do: split_list(rest, depth, [current, <<char::utf8>>], acc)

    @doc """
    The class selectors in a selector: `{offset, length, name}` with the name unescaped
    (`.hover\\:bg-grey-200` is `hover:bg-grey-200`). Attribute selectors are skipped.
    """
    @spec classes(String.t()) :: [{non_neg_integer(), pos_integer(), String.t()}]
    def classes(selector), do: classes(selector, 0, [])

    defp classes(<<>>, _offset, acc), do: Enum.reverse(acc)

    defp classes("[" <> rest, offset, acc) do
      [inside, after_attr] = :binary.split(rest, "]")
      classes(after_attr, offset + byte_size(inside) + 2, acc)
    end

    defp classes("\\" <> <<char::utf8, rest::binary>>, offset, acc),
      do: classes(rest, offset + 1 + byte_size(<<char::utf8>>), acc)

    defp classes("." <> rest, offset, acc) do
      case ident(rest, []) do
        "" ->
          classes(rest, offset + 1, acc)

        name ->
          size = byte_size(name)

          classes(binary_part(rest, size, byte_size(rest) - size), offset + 1 + size, [
            {offset, size + 1, unescape(name)} | acc
          ])
      end
    end

    defp classes(<<char::utf8, rest::binary>>, offset, acc), do: classes(rest, offset + byte_size(<<char::utf8>>), acc)

    # An identifier as written, escapes and all; it does not start with a digit.
    defp ident(<<char, _rest::binary>>, []) when char in ?0..?9, do: ""

    defp ident("\\" <> <<char::utf8, rest::binary>>, acc), do: ident(rest, [acc, ?\\, <<char::utf8>>])

    defp ident(<<char::utf8, rest::binary>>, acc)
         when char in ?a..?z or char in ?A..?Z or char in ?0..?9 or char in [?-, ?_] or char > 127,
         do: ident(rest, [acc, <<char::utf8>>])

    defp ident(_rest, acc), do: IO.iodata_to_binary(acc)

    defp unescape(name) do
      Regex.replace(~r/\\([0-9a-fA-F]{1,6}) ?|\\(.)/u, name, fn
        _all, hex, "" -> <<String.to_integer(hex, 16)::utf8>>
        _all, "", char -> char
      end)
    end

    @doc "The element names a selector requires (type selectors), states and classes aside."
    @spec tags(String.t()) :: [String.t()]
    def tags(selector) do
      bare =
        selector
        |> String.replace(~r/\[[^\]]*\]/, " ")
        |> String.replace(~r/\\./, "")
        |> String.replace(~r/::?[\w-]+/, " ")
        |> String.replace(~r/[.#][\w-]+/, " ")

      ~r/(?:^|[\s>+~,()])([a-zA-Z][\w-]*)/
      |> Regex.scan(bare)
      |> Enum.map(fn [_all, tag] -> String.downcase(tag) end)
    end
  end
end
