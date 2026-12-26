defmodule FirmowidWeb.Development.ToastCatalog do
  @moduledoc """
  Reads every toast and flash the app shows from its source, for the development gallery
  (`FirmowidWeb.Development.Views.Toasts`), so the list is always current.

  A message built from data at runtime has no text to show; it is listed as dynamic.
  """

  @calls ~w(send_toast put_toast put_flash undo_toast offer_next_cost)a
  @kinds ~w(info success error)a
  @sources "lib/firmowid_{ui,web}/**/*.ex"

  # Example values for the placeholders in the messages.
  @samples %{
    app: "ChatGPT",
    count: 2,
    date: "8 stycznia",
    error: "stawka musi być większa od zera",
    fields: "kwota, waluta",
    filename: "faktura-12-2026.pdf",
    name: "Acme Sp. z o.o.",
    status: 404,
    titles: "Spotkanie, Przegląd kodu"
  }

  @type entry() :: %{
          optional(:label) => String.t(),
          kind: atom(),
          title: String.t() | nil,
          message: String.t() | nil,
          action: :undo | :view | nil,
          area: String.t(),
          source: String.t()
        }

  @doc "Lists the toasts in the order of their source files."
  @spec list() :: [entry()]
  def list do
    @sources
    |> Path.wildcard()
    |> Enum.reject(&(&1 =~ "/development/" or &1 == "lib/firmowid_web/core/toast.ex"))
    |> Enum.flat_map(&from_file/1)
  end

  # sobelow_skip ["Traversal.FileModule"]
  # The path comes from a wildcard over the repository's own source, in development only.
  defp from_file(path) do
    source = File.read!(path)

    if String.contains?(source, Enum.map(@calls, &Atom.to_string/1)) do
      {_ast, entries} =
        source
        |> Code.string_to_quoted!()
        |> Macro.prewalk([], fn node, entries ->
          case entry(node) do
            nil ->
              {node, entries}

            {line, entry} ->
              {node, [Map.merge(entry, %{area: area(path), source: "#{path}:#{line}"}) | entries]}
          end
        end)

      Enum.reverse(entries)
    else
      []
    end
  end

  # The clause that defines a helper is not a call.
  defp entry({:defp, _meta, _definition}), do: nil

  defp entry({{:., _dot, [_module, name]}, meta, args}) when name in @calls, do: entry(name, meta, args)

  defp entry({name, meta, args}) when name in @calls and is_list(args), do: entry(name, meta, args)

  # A decision taken from the inbox names its toast (`FirmowidWeb.Inbox.Utilities.Decisions`).
  defp entry({outcome, {:gettext, meta, _args} = message}) when outcome in [:done, :settled, :skipped] do
    {meta[:line],
     %{
       kind: if(outcome == :settled, do: :info, else: :success),
       title: nil,
       message: text(message),
       action: if(outcome == :skipped, do: :undo)
     }}
  end

  defp entry({:{}, _tuple, [:put_aside, _days, {:gettext, meta, _args} = message]}),
    do: {meta[:line], %{kind: :success, title: nil, message: text(message), action: nil}}

  defp entry(_node), do: nil

  # Helpers of a view (undoing a step, the next cost): the message is the first text they get.
  defp entry(helper, meta, args) when helper in [:undo_toast, :offer_next_cost] do
    case Enum.find_value(args, &text/1) do
      nil ->
        nil

      message ->
        entry = %{kind: :success, title: nil, message: message, action: :undo}
        {meta[:line], if(helper == :undo_toast, do: entry, else: next_cost(entry))}
    end
  end

  defp entry(_name, meta, args) do
    case Enum.drop_while(args, &(&1 not in @kinds)) do
      [kind, message | options] ->
        options = options |> List.first() |> List.wrap()

        {meta[:line],
         %{
           kind: kind,
           title: text(options[:title]),
           message: text(message),
           action: action(options[:action])
         }}

      _another_flash_key ->
        nil
    end
  end

  defp next_cost(entry), do: Map.merge(entry, %{action: :view, label: Gettext.gettext(Firmowid.Gettext, "Next cost")})

  defp action(nil), do: nil
  defp action(ast), do: if(Macro.to_string(ast) =~ "undo_action", do: :undo, else: :view)

  defp text({:gettext, _meta, [message | _bindings]}) when is_binary(message),
    do: Gettext.gettext(Firmowid.Gettext, message, @samples)

  defp text({:pgettext, _meta, [context, message | _bindings]}) when is_binary(message),
    do: Gettext.pgettext(Firmowid.Gettext, context, message, @samples)

  defp text({:ngettext, _meta, [one, many | _count]}) when is_binary(one),
    do: Gettext.ngettext(Firmowid.Gettext, one, many, 1, @samples)

  defp text(_built_at_runtime), do: nil

  defp area("lib/firmowid_ui/" <> _rest), do: "ksef"
  defp area("lib/firmowid_web/" <> rest), do: rest |> Path.split() |> hd()
end
