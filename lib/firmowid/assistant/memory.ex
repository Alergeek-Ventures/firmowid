defmodule Firmowid.Assistant.Memory do
  @moduledoc """
  What the assistant remembers of the user's earlier conversations, and its tools for it:
  `search_notes` finds notes by words and dates, `open_note` goes from a summary to its notes and
  from a note to its conversation, and `forget_notes` deletes notes with the user's approval.

  Notes (`Firmowid.Assistant.Note`) are written once a conversation goes quiet
  (`Firmowid.Assistant.Actions.TakeNotes`). Every later turn is given the open ones, which
  summarize all the others.
  """

  alias Firmowid.Assistant
  alias Firmowid.Assistant.Note
  alias Firmowid.Core
  alias Firmowid.Core.Terms
  alias Firmowid.Core.User
  alias Firmowid.LLM
  alias Firmowid.LLM.Telemetry
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias ReqLLM.Context

  @read_tools ~w(search_notes open_note)
  @forget_tool "forget_notes"

  @max_note_length 300
  @max_found 20
  @max_source_characters 40_000

  # A backstop for what the model is told to leave out: an amount with its currency, and a
  # number long enough for an account, a PESEL, a NIP or a phone.
  @currency "(?:zł|złotych|pln|eur|euro|€|usd|\\$|gbp|£|chf|uah|₴|tys|mln)"

  @doc """
  Whether the assistant remembers the actor's conversations. Not before the company accepted the
  legal texts that bind it since 29 December 2026, the first to describe the notes, and never for a superuser
  signed in as the user: the notes are the user's alone.
  """
  @spec available?(User.t()) :: boolean()
  def available?(%User{member: %{organization: organization}} = actor),
    do: Terms.accepted?(organization) and is_nil(Core.impersonator_id(actor))

  @doc "The user's open notes and summaries, newest first: together they cover everything noted."
  @spec notes(Scope.t()) :: [Note.t()]
  def notes(scope), do: Assistant.list_notes!(%{user_id: scope.actor.id, open?: true}, scope: scope, page: false)

  @doc "The day a note is from, or the first and the last day of a summary."
  @spec period(Note.t()) :: String.t()
  def period(note) do
    [note.first_at, note.last_at]
    |> Enum.map(&(&1 |> LocalDate.of() |> Date.to_iso8601()))
    |> Enum.uniq()
    |> Enum.join("/")
  end

  @doc """
  Asks the model the assistant answers the user with, under the same privacy settings, for an
  object of the `schema`. `record` and `span` mark the request in the telemetry.
  """
  @spec ask(
          %{:id => term(), optional(atom()) => term()},
          Scope.t(),
          String.t(),
          String.t(),
          map(),
          map()
        ) ::
          {:ok, map()} | {:error, term()}
  def ask(record, scope, span, instructions, input, schema) do
    {model, llm_opts} = LLM.assistant_choice(scope)
    telemetry = Telemetry.marker(:assistant, Telemetry.assistant_attribution(record, scope, span))

    with {:ok, response} <-
           ReqLLM.generate_object(
             model,
             [Context.system(instructions), Context.user(Jason.encode!(input))],
             schema,
             Keyword.put(llm_opts, :telemetry, telemetry) ++
               Application.get_env(:firmowid, :assistant_notes_request_options, [])
           ) do
      {:ok, ReqLLM.Response.object(response)}
    end
  end

  @doc "Whether a sentence from the model may be saved: short enough, no amount and no long number."
  @spec storable?(String.t()) :: boolean()
  def storable?(text) do
    String.trim(text) != "" and String.length(text) <= @max_note_length and
      not (text =~ ~r/\d\s*#{@currency}(?!\p{L})|(?<!\p{L})#{@currency}\.?\s*\d/iu) and
      not (text =~ ~r/\d(?:[\s-]?\d){8,}/u)
  end

  @doc """
  What the user and the assistant wrote to each other and what the assistant did meanwhile,
  without any results. `:talk` only names its scripts, in the words the user saw; `:method` gives
  the scripts themselves and the arguments of the other tools.
  """
  @spec transcript([map()], :talk | :method) :: String.t()
  def transcript(messages, detail) do
    for %{role: role, parts: parts} when role in [:user, :assistant] <- messages,
        text =
          parts
          |> Enum.map(&part(&1, detail))
          |> Enum.reject(&(&1 in [nil, ""]))
          |> Enum.join("\n"),
        text != "",
        into: "" do
      speaker = if role == :user, do: "Użytkownik", else: "Asystent"
      "#{speaker}: #{text}\n\n"
    end
  end

  defp part(%{"type" => "text", "text" => text}, _detail), do: text

  # What the assistant reads up on before it looks says nothing about the task.
  defp part(%{"type" => "tool_call", "name" => name}, _detail)
       when name in ["read_skill", "describe_operations" | @read_tools], do: nil

  defp part(%{"type" => "tool_call", "name" => "run_script", "arguments" => arguments}, detail) do
    case Jason.decode(arguments) do
      {:ok, %{"title" => title, "code" => code}} when detail == :method ->
        "[Skrypt: #{title}]\n#{code}"

      {:ok, %{"title" => title}} ->
        "[Sprawdził w danych: #{title}]"

      _malformed ->
        nil
    end
  end

  defp part(%{"type" => "tool_call", "name" => name, "arguments" => arguments}, :method), do: "[#{name}] #{arguments}"

  defp part(_part, _detail), do: nil

  @doc "The name of the tool that needs the user's approval."
  @spec forget_tool() :: String.t()
  def forget_tool, do: @forget_tool

  @doc "The names of the tools that only read."
  @spec read_tools() :: [String.t()]
  def read_tools, do: @read_tools

  @doc "Returns the tools with their callbacks, for the actor's own notes."
  @spec tools(Scope.t()) :: [
          {ReqLLM.Tool.t(), (map(), map() -> {:ok, String.t()} | {:error, String.t()})}
        ]
  def tools(scope) do
    [
      {search_definition(), fn arguments, _context -> search(arguments, scope) end},
      {open_definition(), fn %{"id" => id}, _context -> open(id, scope) end},
      {forget_definition(), fn %{"note_ids" => ids}, _context -> forget(ids, scope) end}
    ]
  end

  defp search(arguments, scope) do
    with {:ok, from} <- date(arguments["from"]),
         {:ok, to} <- date(arguments["to"]) do
      found =
        Assistant.list_notes!(
          %{
            user_id: scope.actor.id,
            level: 0,
            query: arguments["query"],
            from: from && from |> Date.add(-1) |> LocalDate.end_of(),
            before: to && LocalDate.end_of(to)
          },
          scope: scope,
          page: false,
          query: [limit: @max_found + 1]
        )

      notes = found |> Enum.take(@max_found) |> Enum.map(&entry/1)
      {:ok, Jason.encode!(%{notes: notes, more?: length(found) > @max_found})}
    else
      {:error, _reason} -> {:error, Jason.encode!(%{error: "Dates must be YYYY-MM-DD."})}
    end
  end

  defp date(nil), do: {:ok, nil}
  defp date(text), do: Date.from_iso8601(text)

  defp open(id, scope) do
    with {:ok, _uuid} <- Ecto.UUID.cast(id),
         [note] <-
           Assistant.list_notes!(%{user_id: scope.actor.id, ids: [id]}, scope: scope, page: false) do
      {:ok, Jason.encode!(Map.put(entry(note), :source, source(note, scope)))}
    else
      _missing -> {:error, Jason.encode!(%{error: "There is no such note."})}
    end
  end

  defp source(%Note{level: 0} = note, scope) do
    %{conversation_id: note.conversation_id}
    |> Assistant.list_messages!(scope: scope, page: false)
    |> Enum.reject(&DateTime.after?(&1.inserted_at, note.last_at))
    |> transcript(:method)
    |> String.slice(-@max_source_characters..-1//1)
  end

  defp source(summary, scope) do
    %{summary_id: summary.id}
    |> Assistant.list_notes!(scope: scope, page: false)
    |> Enum.map(&entry/1)
  end

  @doc "A note or a summary as the assistant reads it."
  @spec entry(Note.t()) :: map()
  def entry(note) do
    %{id: note.id, date: period(note), kind: note.kind, summary?: note.level > 0, text: note.text}
  end

  defp forget(ids, scope) do
    Assistant.forget_notes!(ids, scope: scope)
    {:ok, Jason.encode!(%{forgotten: length(ids)})}
  end

  defp search_definition do
    ReqLLM.Tool.new!(
      name: "search_notes",
      description: """
      Searches all the notes from the user's earlier conversations, also those only a summary
      mentions, by words, dates or both. Use it when the user refers to something done or agreed
      before, such as "the same analysis as a month ago", and the notes you were given do not
      settle which it was. With words the best matches come first, whatever their age; without
      them the newest. `more?` tells there are further ones: narrow the dates.
      """,
      parameter_schema: %{
        "type" => "object",
        "properties" => %{
          "query" => %{
            "type" => "string",
            "description" =>
              "Words the note may contain: the subject, a counterparty, a project, with synonyms. Endings do not matter"
          },
          "from" => %{"type" => "string", "description" => "The first day, YYYY-MM-DD"},
          "to" => %{"type" => "string", "description" => "The last day, YYYY-MM-DD"}
        },
        "additionalProperties" => false
      },
      callback: &unused/1
    )
  end

  defp open_definition do
    ReqLLM.Tool.new!(
      name: "open_note",
      description: """
      Goes to what a note comes from. For a summary it returns the notes behind it. For a note it
      returns the conversation until then: what the user and you wrote, and the scripts and other
      tools you used, without their results. Use it to repeat a task the same way or to see why
      something was decided. To repeat a task, run it again on current data: the figures in the
      conversation are from that day.
      """,
      parameter_schema: %{
        "type" => "object",
        "properties" => %{
          "id" => %{"type" => "string", "description" => "The id of the note or summary"}
        },
        "required" => ["id"],
        "additionalProperties" => false
      },
      callback: &unused/1
    )
  end

  defp forget_definition do
    ReqLLM.Tool.new!(
      name: @forget_tool,
      description: """
      Deletes notes from earlier conversations for good, after the user approves. It also keeps
      what was said so far, in this conversation and the others, out of new notes. Pass an empty
      list when the user wants something from this conversation forgotten and no note holds it.
      Summaries cannot be passed: find the notes behind them with search_notes or open_note, and
      the summaries go with them.
      """,
      parameter_schema: %{
        "type" => "object",
        "properties" => %{
          "note_ids" => %{
            "type" => "array",
            "items" => %{"type" => "string"},
            "description" => "The ids of the notes to delete"
          }
        },
        "required" => ["note_ids"],
        "additionalProperties" => false
      },
      callback: &unused/1
    )
  end

  # AshAi calls the function paired with each tool, which also gets the run's context.
  defp unused(_arguments), do: {:error, "Not run."}
end
