defmodule FirmowidWeb.Assistant.Components.History do
  @moduledoc """
  Scrollable conversation history with selection and pagination actions, and next to it the notes
  the assistant took from those conversations.
  """
  use FirmowidWeb, :html

  import FirmowidWeb.DesignSystem.Components.EmptyState, only: [empty_state: 1]

  alias Firmowid.LocalDate
  alias FirmowidUI.Components.Button
  alias FirmowidWeb.Assistant.Utilities.Presentation
  alias Phoenix.LiveView.Rendered

  attr :conversations, :list, required: true
  attr :conversation_id, :string, required: true
  attr :open, :boolean, required: true
  attr :more?, :boolean, required: true

  attr :notes, :map,
    default: nil,
    doc: "The notes with `entries`, `more?` and whether they are `shown?`; nil without memory."

  @doc "Renders history without owning its loading, selection or pagination state."
  @spec history(map()) :: Rendered.t()
  def history(assigns) do
    ~H"""
    <div id="assistant-history" class="flex flex-1 flex-col min-block-0" hidden={!@open}>
      <div :if={@notes} class="flex flex-none px-4 py-2">
        <.segment_bar id="assistant-history-view" label={gettext("What to show")}>
          <:segment
            active={!@notes.shown?}
            phx-click={JS.push("history_view", value: %{view: "conversations"})}
          >
            {gettext("Conversations")}
          </:segment>
          <:segment
            active={@notes.shown?}
            phx-click={JS.push("history_view", value: %{view: "notes"})}
          >
            {gettext("Notes")}
          </:segment>
        </.segment_bar>
      </div>
      <.notes :if={@notes && @notes.shown?} notes={@notes} />
      <.conversations
        :if={!@notes || !@notes.shown?}
        conversations={@conversations}
        conversation_id={@conversation_id}
        more?={@more?}
      />
    </div>
    """
  end

  attr :notes, :map, required: true

  defp notes(assigns) do
    ~H"""
    <section
      id="assistant-notes"
      class="flex flex-1 scrollbar-gutter-stable flex-col gap-0.5 overflow-y-auto overscroll-contain p-2 min-block-0"
      aria-label={gettext("Assistant's notes")}
    >
      <.empty_state
        :if={@notes.entries == []}
        size="small"
        title={gettext("No notes yet.")}
        class="m-2"
      >
        {gettext(
          "After a conversation the assistant notes what you decided, how you like to work and what tasks it did for you, and uses it in the next ones."
        )}
      </.empty_state>
      <p :if={@notes.entries != []} class="px-3 pbe-2 text-xs/snug text-grey-600">
        {gettext(
          "The assistant writes these after a conversation and reads them in the next ones. Only you can see them."
        )}
      </p>
      <article
        :for={note <- @notes.entries}
        id={"assistant-note-#{note.id}"}
        class="grid flex-none grid-cols-[minmax(0,1fr)_auto] items-start gap-x-2 rounded-lg py-2 ps-3 pe-1"
      >
        <p class="pbs-1 text-sm/snug wrap-anywhere text-grey-900">{note.text}</p>
        <.icon_button
          label={gettext("Forget this note")}
          class="row-span-2 min-block-9 min-inline-9 pointer-coarse:min-block-11 pointer-coarse:min-inline-11"
          phx-click="forget_note"
          phx-value-id={note.id}
          data-confirm={gettext("Forget this note for good?")}
        ><Lucideicons.trash_2 aria-hidden="true" /></.icon_button>
        <p class="flex flex-wrap items-center gap-x-3 text-xs/[1.35] text-grey-600">
          <span>{Calendar.strftime(LocalDate.of(note.last_at), "%d.%m.%Y")}</span>
          <span>{kind_label(note.kind)}</span>
          <Button.button
            type="button"
            variant="unstyled"
            class="cursor-pointer py-1 text-xs/[1.35] font-normal underline underline-offset-4 hover:text-grey-900 pointer-coarse:py-3"
            phx-click="select_conversation"
            phx-value-id={note.conversation_id}
          >{gettext("Open the conversation")}</Button.button>
        </p>
      </article>
      <Button.button
        :if={@notes.more?}
        id="assistant-notes-more"
        type="button"
        variant="outline"
        size="small"
        class="mx-3 my-2 self-start"
        phx-click="older_notes"
      >{gettext("Show older notes")}</Button.button>
    </section>
    """
  end

  defp kind_label(:arrangement), do: gettext("Arrangement")
  defp kind_label(:activity), do: gettext("Completed task")

  attr :conversations, :list, required: true
  attr :conversation_id, :string, required: true
  attr :more?, :boolean, required: true

  defp conversations(assigns) do
    ~H"""
    <section
      id="assistant-conversations"
      class="flex flex-1 scrollbar-gutter-stable flex-col gap-0.5 overflow-y-auto overscroll-contain p-2 min-block-0"
      aria-label={gettext("Conversation history")}
    >
      <p :if={@conversations == []} class="p-3 text-grey-700">
        {gettext("No conversations yet.")}
      </p>
      <Button.button
        :for={conversation <- @conversations}
        id={"assistant-history-#{conversation.id}"}
        type="button"
        variant="unstyled"
        class="group flex flex-none cursor-pointer flex-col items-stretch justify-center gap-0.5 rounded-lg border border-transparent px-3 py-2.5 text-start text-sm/[1.35] font-normal whitespace-normal select-none inline-full min-block-11 hover:bg-grey-100 active:bg-grey-200 aria-current:bg-grey-100 phx-click-loading:opacity-75"
        phx-click="select_conversation"
        phx-value-id={conversation.id}
        aria-current={if(conversation.id == @conversation_id, do: "true")}
      >
        <span class="line-clamp-2 overflow-clip wrap-anywhere group-aria-current:font-medium">
          {conversation.title || gettext("New conversation")}
        </span>
        <span class="flex flex-wrap gap-x-3 text-xs/[1.35] text-grey-600">
          <span>{Calendar.strftime(conversation.inserted_at, "%d.%m.%Y")}</span>
          <span :if={conversation.status != :idle} class="text-grey-700">
            {Presentation.status_label(conversation.status)}
          </span>
        </span>
      </Button.button>
      <Button.button
        :if={@more?}
        id="assistant-history-more"
        type="button"
        variant="outline"
        size="small"
        class="mx-3 my-2 self-start"
        phx-click="older_conversations"
      >{gettext("Show older conversations")}</Button.button>
    </section>
    """
  end
end
