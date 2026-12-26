defmodule Firmowid.Assistant.MemoryTest do
  @moduledoc false
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures

  alias Firmowid.Assistant
  alias Firmowid.Assistant.Condenser
  alias Firmowid.Assistant.Conversation
  alias Firmowid.Assistant.Memory
  alias Firmowid.Assistant.Message
  alias Firmowid.Assistant.Note
  alias Firmowid.Core
  alias Firmowid.LocalDate
  alias Firmowid.Repo
  alias Firmowid.Scope

  @moduletag capture_log: true

  setup do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    %{owner: owner, scope: Scope.new!(owner, owner.member.organization_id)}
  end

  test "a quiet conversation becomes notes for its author in its organization only", %{
    owner: owner,
    scope: scope
  } do
    conversation = quiet_conversation(scope, "Raport chcę zawsze w tabeli.")

    expect_notes([
      "Użytkownik woli raporty w tabeli.",
      "Czynsz to 4 500 zł.",
      "Konto 11 2222 3333 4444 5555 6666 7777."
    ])

    assert [note] = take_notes(scope)
    assert %{kind: :arrangement, level: 0} = note
    # The amount and the account number the model wrote anyway are dropped.
    assert note.text == "Użytkownik woli raporty w tabeli."
    assert note.conversation_id == conversation.id
    assert_received {:notes_input, input}
    assert input =~ "Raport chcę zawsze w tabeli."
    refute input =~ "wynik narzędzia"
    assert input =~ "Koszty według projektów"
    refute input =~ "tools.list_cost_records"

    # What was noted once is not read again.
    assert [_note] = take_notes(scope)
    refute_received {:notes_input, _input}

    colleague = admin_fixture(%{organization_id: scope.tenant})
    assert [] == Memory.notes(Scope.new!(colleague, scope.tenant))
    assert [] == Assistant.list_notes!(scope: Scope.new!(colleague, scope.tenant), page: false)

    other = admin_fixture(%{plan: :przedsiebiorca})
    Core.join_organization!(owner.id, other.member.organization_id, :admin, "Jan Kowalski")

    elsewhere =
      owner
      |> Core.load_member(other.member.organization_id)
      |> Scope.new!(other.member.organization_id)

    assert [] == Memory.notes(elsewhere)
    assert %{"notes" => []} = search(elsewhere, %{"query" => "raporty"})
    assert %{"notes" => []} = search(Scope.new!(colleague, scope.tenant), %{"query" => "raporty"})
    assert {:error, _} = run_tool(elsewhere, "open_note", %{"id" => note.id})

    assert {:error, _} =
             run_tool(Scope.new!(colleague, scope.tenant), "open_note", %{"id" => note.id})

    # To repeat the task the assistant needs what was asked and its script, not the old figures.
    assert {:ok, source} = run_tool(scope, "open_note", %{"id" => note.id})
    assert source =~ "Raport chcę zawsze w tabeli."
    assert source =~ "tools.list_cost_records"
    refute source =~ "wynik narzędzia"

    assert :ok = Assistant.forget_notes([note.id], scope: Scope.new!(colleague, scope.tenant))
    assert [_note] = Memory.notes(scope)

    assert [] ==
             Assistant.list_notes!(
               scope: Scope.new!(impersonated(owner), scope.tenant),
               page: false
             )
  end

  test "notes disappear with their conversation, account and organization", %{
    owner: owner,
    scope: scope
  } do
    colleague = user_in_org_fixture(scope.tenant)
    kept = note_of(scope)
    from_account = note_of(Scope.new!(colleague, scope.tenant))
    from_conversation = note_of(scope)
    assert note_ids() == Enum.sort([kept.id, from_account.id, from_conversation.id])

    # The app has no way to delete a single conversation yet; the database cascades.
    Repo.query!("DELETE FROM assistant_conversations WHERE id = $1", [
      Ecto.UUID.dump!(from_conversation.conversation_id)
    ])

    assert note_ids() == Enum.sort([kept.id, from_account.id])

    assert :ok = Core.destroy_user(colleague, actor: with_session_claims(colleague))
    assert note_ids() == [kept.id]

    organization = Core.get_organization!(scope.tenant, scope: scope)
    assert :ok = Core.destroy_organization(organization, actor: with_session_claims(owner))
    assert note_ids() == []
  end

  test "a superuser's turn keeps the whole conversation out of the notes", %{
    owner: owner,
    scope: scope
  } do
    support = Scope.new!(impersonated(owner), scope.tenant)
    quiet_conversation(support, "Pytanie zespołu.")

    joined = quiet_conversation(scope, "Pytanie użytkownika.")

    Oban.Testing.with_testing_mode(:manual, fn ->
      joined = Assistant.get_conversation!(joined.id, scope: support)

      joined
      |> Assistant.send_message!(%{text: "Dopisek zespołu.", expected_version: joined.version},
        scope: support
      )
      |> settle()
    end)

    assert [] == take_notes(scope)
  end

  test "a company that did not accept the current legal texts gets no notes", %{owner: owner} do
    owner = without_terms_acceptance(owner, nil)
    actor = Core.load_member(owner, owner.member.organization_id)
    scope = Scope.new!(actor, actor.member.organization_id)
    refute Memory.available?(actor)
    quiet_conversation(scope, "Pytanie.")
    assert [] == take_notes(scope)
  end

  test "a forgotten note is not written again from the same messages", %{scope: scope} do
    conversation = quiet_conversation(scope, "Zawsze pisz krótko.")
    note = seed_note(conversation, "Użytkownik woli krótkie odpowiedzi.")

    assert :ok = Assistant.forget_notes([note.id], scope: scope)
    assert [] == take_notes(scope)
  end

  test "notes written while the user was forgetting are dropped", %{scope: scope} do
    conversation = quiet_conversation(scope, "Zawsze pisz krótko.")
    old = seed_note(conversation, "Użytkownik woli krótkie odpowiedzi.")

    expect_notes(["Użytkownik nadal woli krótkie odpowiedzi."], fn ->
      :ok = Assistant.forget_notes([old.id], scope: scope)
    end)

    assert [] == take_notes(scope)
  end

  test "a newer note replaces the one it makes outdated", %{scope: scope} do
    conversation = quiet_conversation(scope, "Jednak pisz dłużej.")
    old = seed_note(conversation, "Użytkownik woli krótkie odpowiedzi.")
    expect_notes(["Użytkownik woli długie odpowiedzi."], fn -> :ok end, [old.id])

    assert [%{text: "Użytkownik woli długie odpowiedzi."}] = take_notes(scope)
  end

  test "however many notes there are, few stay open and all can be found", %{scope: scope} do
    conversation = quiet_conversation(scope, "Zrób to co zwykle.")
    start = DateTime.shift(DateTime.utc_now(), day: -300)

    for n <- 1..199 do
      seed_note(conversation, "Zestawienie numer #{n}.", :activity, DateTime.shift(start, day: n))
    end

    seed_note(
      conversation,
      "Uzgodnienie prowizji agencji.",
      :activity,
      DateTime.shift(start, day: 50)
    )

    expect_notes([])
    open = take_notes(scope)

    assert open |> Enum.frequencies_by(& &1.level) |> Enum.sort() == [{0, 10}, {1, 19}]
    # The assistant is given every note once, in the note itself or in a summary.
    assert open |> Enum.flat_map(&leaves(&1, scope)) |> Enum.uniq() |> length() == 200

    # An old note is found by an inflected word, and from its days alone.
    assert %{"notes" => [%{"text" => "Uzgodnienie prowizji agencji."} = old | _]} =
             search(scope, %{"query" => "prowizja agencja"})

    day = start |> DateTime.shift(day: 50) |> LocalDate.of() |> Date.to_iso8601()
    assert %{"notes" => [_, _], "more?" => false} = search(scope, %{"from" => day, "to" => day})

    # Nothing written from a forgotten note is left; the others are summarized anew.
    [summary_id] = for note <- open, old["id"] in leaves(note, scope), do: note.id
    assert :ok = Assistant.forget_notes([old["id"]], scope: scope)
    assert [] == Assistant.list_notes!(%{ids: [summary_id]}, scope: scope, page: false)
    assert scope |> Memory.notes() |> Enum.flat_map(&leaves(&1, scope)) |> length() == 199
  end

  test "a summary written while the user was forgetting one of its notes is dropped", %{
    scope: scope
  } do
    conversation = quiet_conversation(scope, "Pytanie.")
    [oldest | _] = for n <- 1..20, do: seed_note(conversation, "Notatka #{n}.")
    expect_notes([], fn -> :ok = Assistant.forget_notes([oldest.id], scope: scope) end)

    opts = [
      tenant: scope.tenant,
      actor: %{assistant_worker?: true},
      context: %{private: %{ash_oban?: true}}
    ]

    assert {:error, %Ash.Error.Invalid{}} = Condenser.condense(conversation, scope, opts)
    assert scope |> Memory.notes() |> Enum.map(& &1.level) |> Enum.uniq() == [0]
    assert length(note_ids()) == 19
  end

  test "deleting a note deletes the summaries of every level above it", %{scope: scope} do
    conversation = quiet_conversation(scope, "Pytanie.")
    note = seed_note(conversation, "Notatka.")
    first = seed_note(conversation, "Skrót.", :arrangement, note.last_at, 1)
    second = seed_note(conversation, "Skrót skrótów.", :arrangement, note.last_at, 2)
    Ash.Seed.update!(note, %{summary_id: first.id})
    Ash.Seed.update!(first, %{summary_id: second.id})

    assert :ok = Assistant.forget_notes([note.id], scope: scope)
    assert note_ids() == []
  end

  defp leaves(%{level: 0, id: id}, _scope), do: [id]

  defp leaves(summary, scope) do
    %{summary_id: summary.id}
    |> Assistant.list_notes!(scope: scope, page: false)
    |> Enum.flat_map(&leaves(&1, scope))
  end

  defp search(scope, arguments) do
    {:ok, found} = run_tool(scope, "search_notes", arguments)
    Jason.decode!(found)
  end

  defp take_notes(scope) do
    AshOban.schedule(Conversation, :take_notes)
    Memory.notes(scope)
  end

  defp run_tool(scope, name, arguments) do
    {_tool, run} = Enum.find(Memory.tools(scope), fn {tool, _run} -> tool.name == name end)
    run.(arguments, %{})
  end

  # The model's answer, as OpenRouter sends it.
  defp expect_notes(notes, while_writing \\ fn -> :ok end, outdated_ids \\ []) do
    test = self()

    notes = Enum.map(notes, &%{kind: :arrangement, text: &1})

    Req.Test.stub(:assistant_notes, fn conn ->
      input = Req.Test.raw_body(conn)
      # Each request takes one answer: the notes of a conversation or a summary of notes.
      summary? = input =~ "\"points\""
      if !summary?, do: send(test, {:notes_input, input})
      while_writing.()

      answer =
        if summary?,
          do: %{points: ["Zestawienia."]},
          else: %{notes: notes, outdated_ids: outdated_ids}

      Req.Test.json(conn, %{
        id: "gen-1",
        model: "test",
        choices: [
          %{
            finish_reason: "tool_calls",
            message: %{
              role: "assistant",
              content: nil,
              tool_calls: [
                %{
                  id: "call-1",
                  type: "function",
                  function: %{
                    name: "structured_output",
                    arguments: Jason.encode!(answer)
                  }
                }
              ]
            }
          }
        ],
        usage: %{prompt_tokens: 1, completion_tokens: 1, total_tokens: 2}
      })
    end)
  end

  defp quiet_conversation(scope, text) do
    Oban.Testing.with_testing_mode(:manual, fn ->
      conversation = Assistant.start_conversation!(%{text: text}, scope: scope)

      for {role, part} <- [
            assistant: %{
              "type" => "tool_call",
              "id" => "1",
              "name" => "run_script",
              "arguments" =>
                Jason.encode!(%{
                  title: "Koszty według projektów",
                  code: "return tools.list_cost_records({})"
                })
            },
            tool: %{"type" => "tool_result", "id" => "1", "result" => "wynik narzędzia"},
            assistant: %{"type" => "text", "text" => "Dobrze."}
          ] do
        Ash.Seed.seed!(Message, %{
          conversation_id: conversation.id,
          organization_id: scope.tenant,
          role: role,
          parts: [part]
        })
      end

      settle(conversation)
    end)
  end

  defp settle(conversation) do
    Ash.Seed.update!(conversation, %{
      status: :idle,
      updated_at: DateTime.shift(DateTime.utc_now(), minute: -11)
    })
  end

  defp seed_note(conversation, text, kind \\ :arrangement, at \\ DateTime.utc_now(), level \\ 0) do
    Ash.Seed.seed!(Note, %{
      conversation_id: if(level == 0, do: conversation.id),
      user_id: conversation.user_id,
      organization_id: conversation.organization_id,
      text: text,
      kind: kind,
      level: level,
      first_at: at,
      last_at: at
    })
  end

  defp note_of(scope), do: scope |> quiet_conversation("Pytanie.") |> seed_note("Notatka.")

  defp note_ids, do: Note |> Repo.all(skip_org_id: true) |> Enum.map(& &1.id) |> Enum.sort()
end
