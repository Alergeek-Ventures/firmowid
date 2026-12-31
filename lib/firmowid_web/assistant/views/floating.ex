defmodule FirmowidWeb.Assistant.Views.Floating do
  @moduledoc """
  The assistant LiveView: a nonmodal panel that keeps its conversation across product
  navigation, or the full assistant page (`page` session flag) with the conversation list beside
  the chat. Both restore the tab's conversation, so moving between them continues it.
  """
  use FirmowidWeb, :live_view

  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias Firmowid.Assistant
  alias Firmowid.Assistant.Memory
  alias Firmowid.Ksef
  alias FirmowidUI.Invoicing.Issuance
  alias FirmowidWeb.Analysis.Utilities.Navigation, as: AnalysisNavigation
  alias FirmowidWeb.Assistant.Components.AnalysisContext
  alias FirmowidWeb.Assistant.Components.Controls
  alias FirmowidWeb.Assistant.Components.Document
  alias FirmowidWeb.Assistant.Components.History
  alias FirmowidWeb.Assistant.Components.Invoice
  alias FirmowidWeb.Assistant.Components.Records
  alias FirmowidWeb.Assistant.Components.Start
  alias FirmowidWeb.Assistant.Components.Transcript
  alias FirmowidWeb.Assistant.Utilities.PageContext
  alias FirmowidWeb.Assistant.Utilities.Presentation
  alias FirmowidWeb.Infrastructure.Hooks.RequireOrganization
  alias FirmowidWeb.Invoicing.Components.CostInvoiceUpload

  @max_files 10

  @no_notes %{shown?: false, entries: [], more?: false, cursor: nil}

  @impl true
  def mount(_params, session, socket) do
    socket =
      AshAuthentication.Phoenix.LiveSession.assign_new_resources(socket, session, otp_app: :firmowid)

    case RequireOrganization.on_mount(:child, %{}, session, socket) do
      {:cont, socket} ->
        page? = session["page"] == true

        socket =
          socket
          |> assign(
            page?: page?,
            page_path: session["page_path"],
            open: page?,
            open_invoice: nil,
            document_error: nil,
            ksef_subscribed?: false,
            notes: if(Memory.available?(socket.assigns.current_user), do: @no_notes)
          )
          |> allow_files()
          |> load_history()

        # History is ordered by creation; resume the conversation used most recently today.
        conversation =
          case Enum.filter(socket.assigns.history, &Assistant.resumable?/1) do
            [] ->
              nil

            today ->
              latest = Enum.max_by(today, & &1.updated_at, DateTime)
              Assistant.get_conversation!(latest.id, scope: socket.assigns.ash_scope)
          end

        {:ok, select_conversation(socket, conversation), layout: false}

      {:halt, socket} ->
        {:ok, socket, layout: false}
    end
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        conversation_id: client_conversation_id(assigns.conversation),
        conversation_status: if(assigns.conversation, do: assigns.conversation.status, else: :idle),
        conversation_error: assigns.conversation && assigns.conversation.error
      )

    if assigns.page?, do: page(assigns), else: floating(assigns)
  end

  defp page(assigns) do
    ~H"""
    <section
      id="firmowid-assistant"
      class={[
        "relative grid size-full grid-cols-1 grid-rows-[minmax(0,1fr)] bg-grey-100 text-sm text-grey-900 block-[calc(100dvh-var(--navbar-height))]",
        @open_invoice && "md:grid-cols-[minmax(0,1fr)_min(41.25rem,58%)]"
      ]}
      phx-hook="AssistantChat"
      data-page
      data-storage-key={"assistant:#{@current_user.id}:#{@current_org.id}"}
      data-open="true"
      data-conversation-id={@conversation_id}
      data-history-open={to_string(@history_open?)}
      aria-label={gettext("Firmowid assistant")}
    >
      <%!-- The start screen scrolls as a whole; a conversation scrolls its transcript. --%>
      <section
        id="assistant-panel"
        class={[
          "@container/assistant flex flex-col min-block-0 min-inline-0",
          !@conversation && "overflow-y-auto"
        ]}
        aria-label={gettext("Conversation")}
      >
        <Controls.page_header
          history_open?={@history_open?}
          conversation?={@conversation != nil}
          title={@conversation && @conversation.title}
        />
        <.conversation
          start?={!@conversation}
          name={@current_user.member.name}
          role={@current_user.member.role}
          history={@history}
          subject={@subject}
          history_open?={false}
          turns={@turns}
          conversation_id={@conversation_id}
          conversation_status={@conversation_status}
          conversation_error={@conversation_error}
          plan={@plan}
          conversation={@conversation}
          form_error={@form_error}
          upload={assigns[:uploads][:file]}
          invoices={@invoices}
          documents={@documents}
          invites={@invites}
          open_invoice={@open_invoice}
          dismissed_invoices={@dismissed_invoices}
        />
      </section>
      <div
        :if={@history_open?}
        class="absolute inset-0 z-20 bg-black/20 motion-safe:animate-fade-in"
        phx-click="history"
        aria-hidden="true"
      >
      </div>
      <div
        class="absolute inset-y-0 inset-s-0 z-21 flex flex-col bg-white shadow-floating inline-80 max-inline-[86vw] motion-safe:animate-drawer-in"
        hidden={!@history_open?}
      >
        <Controls.page_history_header />
        <History.history
          conversations={@history}
          conversation_id={@conversation_id}
          open={@history_open?}
          more?={@history_more?}
          notes={@notes}
        />
      </div>
      <.invoice_panel
        :if={@open_invoice}
        id={@open_invoice}
        issuance={@invoices[@open_invoice]}
        document={@documents[@open_invoice]}
        error={@document_error}
        class="border-s border-grey-200 max-md:fixed max-md:inset-0 max-md:z-50 max-md:border-0"
      />
    </section>
    """
  end

  defp floating(assigns) do
    ~H"""
    <aside
      id="firmowid-assistant"
      class="fixed inset-e-(--assistant-inset) inset-be-[calc(var(--assistant-inset)+var(--assistant-bottom-obstruction,0px))] z-40 text-sm text-grey-900 [--assistant-inset:clamp(.5rem,2vw,1.5rem)] max-md:z-50"
      phx-hook="AssistantChat"
      data-storage-key={"assistant:#{@current_user.id}:#{@current_org.id}"}
      data-open={to_string(@open)}
      data-conversation-id={@conversation_id}
      data-history-open={to_string(@history_open?)}
      aria-label={gettext("Firmowid assistant")}
    >
      <section
        id="assistant-panel"
        class={
          [
            "@container/assistant relative flex flex-col overflow-clip rounded-lg border border-grey-200 bg-white shadow-floating inline-md max-block-[calc(100dvh-var(--navbar-height)-2*var(--assistant-inset)-var(--assistant-bottom-obstruction,0px))] max-inline-[calc(100vw-2*var(--assistant-inset))] motion-safe:animate-step-in motion-safe:transition-[block-size] motion-safe:duration-300 motion-safe:ease-out max-md:fixed max-md:inset-0 max-md:inset-be-(--assistant-bottom-obstruction,0px) max-md:rounded-none max-md:border-0 max-md:block-auto max-md:inline-auto max-md:max-block-none max-md:max-inline-none",
            # The panel grows taller once the conversation has messages to read.
            if(@turns == [], do: "block-160", else: "block-224")
          ]
        }
        role="dialog"
        aria-label={gettext("Firmowid assistant")}
        hidden={!@open}
      >
        <Controls.header
          history_open?={@history_open?}
          title={@conversation && @conversation.title}
          page_path={@page_path}
        />

        <History.history
          conversations={@history}
          conversation_id={@conversation_id}
          open={@history_open?}
          more?={@history_more?}
          notes={@notes}
        />
        <.conversation
          role={@current_user.member.role}
          subject={@subject}
          history_open?={@history_open?}
          turns={@turns}
          conversation_id={@conversation_id}
          conversation_status={@conversation_status}
          conversation_error={@conversation_error}
          plan={@plan}
          conversation={@conversation}
          form_error={@form_error}
          upload={assigns[:uploads][:file]}
          invoices={@invoices}
          documents={@documents}
          invites={@invites}
          open_invoice={@open_invoice}
          dismissed_invoices={@dismissed_invoices}
        />
        <%!-- The panel is narrow: the invoice opens over the whole of it. --%>
        <.invoice_panel
          :if={@open_invoice}
          id={@open_invoice}
          issuance={@invoices[@open_invoice]}
          document={@documents[@open_invoice]}
          error={@document_error}
          class="absolute inset-0 z-10"
        />
      </section>

      <Controls.launcher open={@open} status={@conversation_status} />
    </aside>
    """
  end

  attr :id, :string, required: true
  attr :issuance, :map, default: nil
  attr :document, :map, default: nil
  attr :error, :string, default: nil
  attr :class, :any, required: true

  # One invoice is open at a time: one to confirm, or an existing one's document.
  defp invoice_panel(%{document: nil} = assigns) do
    ~H"<Invoice.panel id={@id} issuance={@issuance} class={@class} />"
  end

  defp invoice_panel(assigns) do
    ~H"<Document.panel id={@id} document={@document} error={@error} class={@class} />"
  end

  attr :start?, :boolean, default: false, doc: "The page's start screen, before a conversation."
  attr :name, :string, default: nil
  attr :role, :atom, required: true
  attr :history, :list, default: []
  attr :subject, :map, required: true
  attr :history_open?, :boolean, required: true
  attr :turns, :list, required: true
  attr :conversation_id, :string, required: true
  attr :conversation_status, :atom, required: true
  attr :conversation_error, :string, default: nil
  attr :plan, :map, required: true
  attr :conversation, :map, default: nil
  attr :form_error, :string, default: nil
  attr :upload, :map, default: nil
  attr :invoices, :map, required: true
  attr :documents, :map, required: true
  attr :invites, :map, required: true
  attr :open_invoice, :string, default: nil
  attr :dismissed_invoices, :any, required: true

  # The subject, transcript and composer, identical in the panel and on the page. The page's
  # start screen puts its greeting above the composer and its suggestions below it.
  defp conversation(assigns) do
    ~H"""
    <Start.intro :if={@start? and !@history_open?} name={@name} />
    <section
      :if={@subject && !@history_open?}
      class="flex-none border-be border-grey-200 bg-grey-100 px-4"
      aria-label={gettext("Conversation about")}
    >
      <AnalysisContext.card
        :if={@subject.type == "analysis"}
        analysis={@subject.analysis}
        class="mx-auto max-inline-182"
      />
      <Records.preview
        :if={@subject.type != "analysis"}
        record={@subject.record}
        class="mx-auto max-inline-182"
      />
    </section>
    <Transcript.transcript
      start?={@start?}
      role={@role}
      turns={@turns}
      subject={@subject}
      conversation_id={@conversation_id}
      status={@conversation_status}
      error={@conversation_error}
      history_open?={@history_open?}
      invoices={@invoices}
      documents={@documents}
      invites={@invites}
      open_invoice={@open_invoice}
      dismissed_invoices={@dismissed_invoices}
    >
      <Records.approval_plan
        :if={@plan.calls != []}
        plan={@plan}
        version={@conversation.version}
        conversation_id={@conversation_id}
      />
    </Transcript.transcript>
    <Controls.composer
      start?={@start?}
      conversation_id={@conversation_id}
      status={@conversation_status}
      form_error={@form_error}
      history_open?={@history_open?}
      plan_available?={@plan.available?}
      upload={@upload}
    />
    <Start.suggestions
      :if={@start? and !@history_open?}
      role={@role}
      conversation_id={@conversation_id}
      history={@history}
    />
    """
  end

  @impl true
  def handle_event("restore", %{"open" => opened, "conversation_id" => id}, socket) do
    socket = assign(socket, :open, socket.assigns.page? or opened == true)

    # The page may have a question to ask, which must not be replaced by the restored conversation.
    if socket.assigns.page?, do: send(socket.parent_pid, {:assistant_restored, self()})

    case id do
      nil -> {:noreply, socket}
      "new" -> {:noreply, select_conversation(socket, nil)}
      id -> {:noreply, restore_conversation(socket, id)}
    end
  end

  def handle_event("open", _params, socket) do
    {:noreply,
     socket
     |> assign(:open, true)
     |> push_event("assistant-focus", %{open: true})}
  end

  def handle_event("new_conversation", %{"path" => path}, socket) do
    case PageContext.subject(path) do
      nil ->
        {:noreply,
         socket
         |> select_conversation(nil)
         |> assign(:open, true)
         |> push_event("assistant-clear-draft", %{})
         |> push_event("assistant-focus", %{open: true})}

      subject ->
        start_subject_conversation(socket, subject)
    end
  end

  def handle_event("ask", %{"subject_type" => type, "subject_id" => id} = params, socket) do
    subject = %{subject_type: type, subject_id: id}

    case question(params) do
      nil -> start_subject_conversation(socket, subject)
      question -> ask(question, socket, &Assistant.ask_about_subject(subject, &1, &2))
    end
  end

  def handle_event("ask_analysis", params, socket) do
    analysis =
      params
      |> Map.take(~w(view from to month title))
      |> Map.put(
        "tag_filters",
        Enum.map(params["filters"] || [], &AnalysisNavigation.parse_tag_filter/1)
      )

    case question(params) do
      nil ->
        analysis
        |> Assistant.start_analysis_conversation(scope: socket.assigns.ash_scope)
        |> subject_conversation_started(socket)

      question ->
        ask(question, socket, &Assistant.ask_about_analysis(analysis, &1, &2))
    end
  end

  # A question about no single record or view starts a conversation without a subject.
  def handle_event("ask_question", %{"question" => question}, socket) do
    socket = socket |> select_conversation(nil) |> assign(:open, true)
    send_message(String.trim(question), socket)
  end

  def handle_event("history", _params, socket) do
    socket = if socket.assigns.history_open?, do: socket, else: load_history(socket)

    {:noreply,
     assign(socket,
       history_open?: !socket.assigns.history_open?,
       notes: socket.assigns.notes && @no_notes
     )}
  end

  def handle_event("history_view", %{"view" => "notes"}, socket), do: {:noreply, load_notes(socket)}

  def handle_event("history_view", _params, socket), do: {:noreply, assign(socket, :notes, @no_notes)}

  def handle_event("older_notes", _params, socket) do
    {:noreply, load_notes(socket, socket.assigns.notes.cursor)}
  end

  def handle_event("forget_note", %{"id" => id}, socket) do
    case Assistant.forget_notes([id], scope: socket.assigns.ash_scope) do
      :ok ->
        entries = Enum.reject(socket.assigns.notes.entries, &(&1.id == id))
        {:noreply, assign(socket, :notes, %{socket.assigns.notes | entries: entries})}

      {:error, error} ->
        operation_error(error, socket)
    end
  end

  def handle_event("older_conversations", _params, socket) do
    {:noreply, load_history(socket, socket.assigns.history_cursor)}
  end

  def handle_event("select_conversation", %{"id" => id}, socket) do
    case Assistant.get_conversation(id, scope: socket.assigns.ash_scope) do
      {:ok, conversation} ->
        {:noreply,
         socket
         |> select_conversation(conversation)
         |> push_event("assistant-focus", %{open: true})}

      {:error, error} ->
        operation_error(error, socket)
    end
  end

  def handle_event("close", _params, socket) do
    {:noreply, socket |> assign(:open, false) |> push_event("assistant-focus", %{open: false})}
  end

  def handle_event("suggestion", %{"key" => key, "conversation-id" => id}, socket) do
    in_rendered(socket, id, fn ->
      socket.assigns.subject
      |> Presentation.suggestions(socket.assigns.current_user.member.role)
      |> Map.new()
      |> Map.fetch!(key)
    end)
  end

  def handle_event("pick", %{"choice" => choice, "conversation-id" => id}, socket) do
    in_rendered(socket, id, fn -> gettext("This one: %{choice}", choice: choice) end)
  end

  def handle_event("send", %{"message" => message, "conversation_id" => id}, socket) do
    files = files(socket)

    cond do
      id != client_conversation_id(socket.assigns.conversation) ->
        {:noreply, changed_conversation(socket)}

      # Sent now, the message would leave without the file.
      not Enum.all?(files, & &1.done?) ->
        {:noreply, assign(socket, :form_error, gettext("Wait until the files are uploaded."))}

      true ->
        send_message(String.trim(message), socket, files)
    end
  end

  def handle_event("files", _params, socket) do
    {socket, errors} = cancel_rejected_files(socket)
    {:noreply, assign(socket, :form_error, if(errors != [], do: Enum.join(errors, " ")))}
  end

  def handle_event("remove_file", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :file, ref)}
  end

  def handle_event(decision, %{"version" => version, "conversation-id" => id}, socket)
      when decision in ["approve", "deny"] do
    with true <- id == client_conversation_id(socket.assigns.conversation) and id != "new",
         {expected, ""} <- Integer.parse(version),
         {:ok, socket} <- check_plan_again(decision, socket),
         {:ok, conversation} <-
           Assistant.respond_to_plan(
             socket.assigns.conversation,
             %{
               decision: if(decision == "approve", do: :approve, else: :deny),
               expected_version: expected,
               refusals:
                 for(
                   %{id: id, refusal: reason} when reason != nil <- socket.assigns.plan.calls,
                   into: %{},
                   do: {id, reason}
                 )
             },
             scope: socket.assigns.ash_scope
           ) do
      {:noreply,
       socket
       |> assign(:form_error, nil)
       |> assign_conversation(conversation)
       |> push_event("assistant-focus", %{open: true})}
    else
      {:unavailable, socket} -> {:noreply, socket}
      {:error, error} -> operation_error(error, socket)
      false -> {:noreply, changed_conversation(socket)}
      :error -> {:noreply, changed_conversation(socket)}
      {_expected, _suffix} -> {:noreply, changed_conversation(socket)}
    end
  end

  def handle_event("invoice_open", %{"call" => id}, socket) do
    {:noreply,
     assign(socket,
       open_invoice: if(socket.assigns.open_invoice != id, do: id),
       document_error: nil
     )}
  end

  def handle_event("invoice_close", _params, socket), do: {:noreply, assign(socket, :open_invoice, nil)}

  def handle_event("pdf-download-error", _params, socket) do
    # An open panel may cover the composer, where other errors show.
    key =
      if Map.has_key?(socket.assigns.documents, socket.assigns.open_invoice),
        do: :document_error,
        else: :form_error

    {:noreply, assign(socket, key, gettext("Could not generate the PDF."))}
  end

  # Rejecting only puts the card away: the preview saved nothing and issues nothing.
  def handle_event("invoice_reject", %{"call" => id}, socket) do
    {:noreply,
     socket
     |> update(:dismissed_invoices, &MapSet.put(&1, id))
     |> assign(
       :open_invoice,
       if(socket.assigns.open_invoice != id, do: socket.assigns.open_invoice)
     )}
  end

  def handle_event("confirm_issuance", %{"call" => id}, socket), do: confirm_issuance(socket, id, [])

  def handle_event("confirm_issuance_outside_ksef", %{"call" => id}, socket),
    do: confirm_issuance(socket, id, outside_ksef?: true)

  def handle_event("update_invoice_number", %{"invoice_number" => number}, socket) do
    {:noreply, update_open_invoice(socket, &Issuance.select_number(&1, number, socket.assigns.ash_scope))}
  end

  def handle_event("select_invoice_series", %{"number" => number}, socket) do
    {:noreply, update_open_invoice(socket, &Issuance.select_number(&1, number, socket.assigns.ash_scope))}
  end

  def handle_event("update_notes", %{"invoice_note" => note, "internal_note" => comment}, socket) do
    {:noreply, update_open_invoice(socket, &Issuance.update_notes(&1, note, comment))}
  end

  def handle_event("refresh_invoice_status", _params, socket) do
    {:noreply, update_open_invoice(socket, &Issuance.refresh(&1, socket.assigns.ash_scope))}
  end

  @impl true
  def handle_info({:ask, question}, socket), do: handle_event("ask", question, socket)

  def handle_info({:ksef_invoice_status, status}, socket) do
    invoices =
      Map.new(socket.assigns.invoices, fn {id, issuance} ->
        {id, Issuance.ksef_status(issuance, status, socket.assigns.ash_scope)}
      end)

    {:noreply, assign(socket, :invoices, invoices)}
  end

  def handle_info({:assistant_updated, id}, %{assigns: %{conversation: %{id: id}}} = socket) do
    conversation = Assistant.get_conversation!(id, scope: socket.assigns.ash_scope)

    {:noreply, socket |> assign_conversation(conversation) |> push_event("assistant-reset-stream", %{})}
  end

  def handle_info({:assistant_delta, id, text}, %{assigns: %{conversation: %{id: id}}} = socket) do
    {:noreply, push_event(socket, "assistant-token", %{text: text})}
  end

  # Messages already in the mailbox can outlive the previous subscription.
  def handle_info({:assistant_updated, _id}, socket), do: {:noreply, socket}
  def handle_info({:assistant_delta, _id, _text}, socket), do: {:noreply, socket}

  # A message sent from a conversation the tab no longer shows is not sent anywhere.
  defp in_rendered(socket, id, message) do
    if id == client_conversation_id(socket.assigns.conversation),
      do: send_message(message.(), socket),
      else: {:noreply, changed_conversation(socket)}
  end

  defp send_message(message, socket, files \\ [])

  defp send_message("", socket, []) do
    {:noreply, assign(socket, :form_error, gettext("Write a message first."))}
  end

  defp send_message(message, socket, files) do
    params = %{text: message, attachments: Enum.map(files, &read_file(socket, &1))}

    case start_or_continue(socket, params) do
      {:ok, conversation} ->
        # Only now: a message that was not sent keeps its files in the composer.
        files
        |> Enum.reduce(socket, &cancel_upload(&2, :file, &1.ref))
        |> message_sent(conversation)

      {:error, error} ->
        operation_error(error, socket)
    end
  end

  defp start_or_continue(%{assigns: %{conversation: nil}} = socket, params),
    do: Assistant.start_conversation(params, scope: socket.assigns.ash_scope)

  defp start_or_continue(%{assigns: %{conversation: conversation}} = socket, params) do
    params = Map.put(params, :expected_version, conversation.version)
    Assistant.send_message(conversation, params, scope: socket.assigns.ash_scope)
  end

  # Files are for cost invoices, so only who may add those can attach them.
  defp allow_files(socket) do
    if Assistant.can_attach_files?(socket.assigns.ash_scope),
      do:
        allow_upload(
          socket,
          :file,
          Keyword.put(CostInvoiceUpload.upload_options(), :max_entries, @max_files)
        ),
      else: socket
  end

  defp files(%{assigns: %{uploads: %{file: %{entries: entries}}}}), do: entries
  defp files(_socket), do: []

  # sobelow_skip ["Traversal.FileModule"]
  # path is the temporary file LiveView wrote the upload to; the client does not choose it.
  defp read_file(socket, entry) do
    consume_uploaded_entry(socket, entry, fn %{path: path} ->
      {:postpone, %{file_name: entry.client_name, content_type: entry.client_type, data: File.read!(path)}}
    end)
  end

  # Left in place, a rejected file would hold back the others. Returns why each was rejected.
  defp cancel_rejected_files(socket) do
    upload = socket.assigns.uploads.file

    {valid, rejected} = Enum.split_with(upload.entries, & &1.valid?)
    {_kept, surplus} = Enum.split(valid, @max_files)

    errors =
      for entry <- rejected, error <- Enum.take(upload_errors(upload, entry), 1) do
        file_error(error, entry.client_name)
      end

    surplus_error =
      if surplus == [],
        do: [],
        else: [gettext("You can attach up to %{count} files to one message.", count: @max_files)]

    socket = Enum.reduce(rejected ++ surplus, socket, &cancel_upload(&2, :file, &1.ref))
    {socket, errors ++ surplus_error}
  end

  defp file_error(:too_large, name), do: gettext("The file %{name} is larger than 8 MB.", name: name)

  defp file_error(_not_accepted, name),
    do: gettext("The file %{name} is not a PDF or an image (PNG, JPG, WEBP or GIF).", name: name)

  defp start_subject_conversation(socket, subject) do
    subject
    |> Assistant.start_subject_conversation(scope: socket.assigns.ash_scope)
    |> subject_conversation_started(socket)
  end

  defp question(%{"question" => question}) when is_binary(question), do: String.trim(question)
  defp question(_params), do: nil

  # A question the page asks starts a conversation with it, or, when it is refused, none: the
  # question then waits in the message field of a new conversation.
  defp ask("", socket, _start), do: send_message("", assign(socket, :open, true))

  defp ask(question, socket, start) do
    case start.(question, socket.assigns.ash_scope) do
      {:ok, conversation} ->
        # Not from the conversation shown before, whose draft stays.
        {:noreply,
         socket
         |> select_conversation(conversation)
         |> assign(:open, true)
         |> push_event("assistant-sent", %{
           conversation_id: conversation.id,
           source_id: conversation.id
         })}

      {:error, error} ->
        # Selecting a conversation clears the error, so the error comes last.
        {:noreply, socket} =
          operation_error(error, socket |> select_conversation(nil) |> assign(:open, true))

        {:noreply,
         socket
         |> push_event("assistant-draft", %{text: question})
         |> push_event("assistant-focus", %{open: true})}
    end
  end

  defp subject_conversation_started(result, socket) do
    case result do
      {:ok, conversation} ->
        {:noreply,
         socket
         |> select_conversation(conversation)
         |> assign(:open, true)
         |> push_event("assistant-focus", %{open: true})}

      {:error, error} ->
        operation_error(error, socket)
    end
  end

  defp message_sent(socket, conversation) do
    source_id = client_conversation_id(socket.assigns.conversation)

    {:noreply,
     socket
     |> select_conversation(conversation)
     |> push_event("assistant-sent", %{conversation_id: conversation.id, source_id: source_id})}
  end

  # A record may have changed since the card was shown, for example a leave request that someone
  # else decided on: the card then says why the plan cannot be approved any more.
  defp check_plan_again("deny", socket), do: {:ok, socket}

  defp check_plan_again("approve", socket) do
    plan = Presentation.plan(socket.assigns.conversation, socket.assigns.ash_scope)

    if plan.available?, do: {:ok, socket}, else: {:unavailable, assign(socket, :plan, plan)}
  end

  defp operation_error(%Invalid{} = error, socket) do
    if Assistant.question_limit_error?(error),
      do:
        {:noreply,
         assign(
           socket,
           :form_error,
           Gettext.gettext(Firmowid.Gettext, Assistant.question_limit_message())
         )},
      else: {:noreply, changed_conversation(socket)}
  end

  defp operation_error(%Forbidden{}, socket) do
    {:noreply, assign(socket, :form_error, Presentation.failure_message("access_revoked"))}
  end

  defp operation_error(error, _socket), do: raise(Ash.Error.to_error_class(error))

  defp changed_conversation(socket) do
    conversation =
      if socket.assigns.conversation,
        do:
          Assistant.get_conversation!(socket.assigns.conversation.id,
            scope: socket.assigns.ash_scope
          )

    socket
    |> assign_conversation(conversation)
    |> assign(
      :form_error,
      gettext("The conversation changed. Review its current state before continuing.")
    )
  end

  # A tab's conversation last used on an earlier day is not restored: the one mount resumed stays.
  defp restore_conversation(socket, id) do
    case Assistant.get_conversation(id, scope: socket.assigns.ash_scope) do
      {:ok, conversation} ->
        if Assistant.resumable?(conversation),
          do: select_conversation(socket, conversation),
          else: socket

      {:error, %error{}} when error in [Invalid, Forbidden] ->
        select_conversation(socket, nil)

      {:error, error} ->
        raise Ash.Error.to_error_class(error)
    end
  end

  defp select_conversation(socket, conversation) do
    previous = socket.assigns[:conversation]

    if connected?(socket) and
         client_conversation_id(previous) != client_conversation_id(conversation) do
      if previous, do: Phoenix.PubSub.unsubscribe(Firmowid.PubSub, Assistant.topic(previous.id))

      if conversation,
        do: Phoenix.PubSub.subscribe(Firmowid.PubSub, Assistant.topic(conversation.id))
    end

    socket |> assign(history_open?: false, form_error: nil) |> assign_conversation(conversation)
  end

  defp assign_conversation(socket, nil) do
    assign(socket,
      conversation: nil,
      subject: nil,
      turns: [],
      plan: %{
        available?: true,
        readable?: true,
        lists_changes?: false,
        destructive?: false,
        only_removals?: false,
        action: :confirm,
        calls: []
      },
      invoices: %{},
      documents: %{},
      invites: %{},
      open_invoice: nil,
      dismissed_invoices: MapSet.new()
    )
  end

  defp assign_conversation(socket, conversation) do
    messages =
      Assistant.list_messages!(%{conversation_id: conversation.id},
        scope: socket.assigns.ash_scope,
        page: false
      )

    conversation = %{conversation | messages: messages}
    turns = Presentation.turns(conversation)

    socket
    |> assign_invoices(conversation, turns)
    |> assign(
      conversation: conversation,
      subject: Presentation.subject(conversation, socket.assigns.ash_scope),
      turns: turns,
      invites: Presentation.invites(turns, socket.assigns.ash_scope),
      plan: Presentation.plan(conversation, socket.assigns.ash_scope),
      history: put_history_entry(socket.assigns.history, conversation)
    )
  end

  # Each invoice preview in the conversation gets one confirmation, loaded once and then kept:
  # the card and the panel render the same state. An existing invoice is read again on every
  # update, so its card goes when the user's access does.
  defp assign_invoices(socket, conversation, turns) do
    same? = match?(%{id: id} when id == conversation.id, socket.assigns[:conversation])

    {known, dismissed} =
      if same?,
        do: {socket.assigns.invoices, socket.assigns.dismissed_invoices},
        else: {%{}, MapSet.new()}

    scope = socket.assigns.ash_scope
    previews = Presentation.invoice_previews(turns)

    # Before loading, so a KSeF status sent meanwhile reaches the card.
    subscribe? = connected?(socket) and previews != [] and not socket.assigns.ksef_subscribed?
    if subscribe?, do: Ksef.subscribe_ksef_status(scope.tenant)

    invoices =
      Map.new(previews, fn preview ->
        {preview.id,
         known[preview.id] ||
           preview.kind
           |> Issuance.new(
             preview.arguments,
             Presentation.confirmation_id(conversation.id, preview.id),
             %{}
           )
           |> Issuance.load(scope)}
      end)

    documents = Presentation.documents(turns, scope)
    open = socket.assigns.open_invoice

    assign(socket,
      invoices: invoices,
      documents: documents,
      dismissed_invoices: dismissed,
      open_invoice: if(Map.has_key?(invoices, open) or Map.has_key?(documents, open), do: open),
      ksef_subscribed?: socket.assigns.ksef_subscribed? or subscribe?
    )
  end

  defp confirm_issuance(socket, id, opts) do
    socket = update_invoice(socket, id, &Issuance.confirm(&1, socket.assigns.ash_scope, opts))
    {:noreply, renumber_after(socket, socket.assigns.invoices[id])}
  end

  # A series is prepared as several cards proposing the same next number: once one is issued,
  # the others still under review proposing its number load the next free one. The issuance
  # keeps the notes typed into them.
  defp renumber_after(socket, %{phase: phase, invoice: %{invoice_number: number}}) when phase != :review do
    invoices =
      Map.new(socket.assigns.invoices, fn
        {id, %{phase: :review, invoice_number: ^number} = issuance} ->
          {id, Issuance.load(issuance, socket.assigns.ash_scope)}

        entry ->
          entry
      end)

    assign(socket, :invoices, invoices)
  end

  defp renumber_after(socket, _issuance), do: socket

  defp update_open_invoice(socket, fun), do: update_invoice(socket, socket.assigns.open_invoice, fun)

  defp update_invoice(socket, id, fun) do
    case socket.assigns.invoices do
      %{^id => issuance} ->
        assign(socket, :invoices, Map.put(socket.assigns.invoices, id, fun.(issuance)))

      _invoices ->
        socket
    end
  end

  # Keeps the always visible list on the page current without reloading its loaded pages.
  defp put_history_entry(history, conversation) do
    if Enum.any?(history, &(&1.id == conversation.id)),
      do: Enum.map(history, &if(&1.id == conversation.id, do: conversation, else: &1)),
      else: [conversation | history]
  end

  defp client_conversation_id(nil), do: "new"
  defp client_conversation_id(conversation), do: conversation.id

  defp load_notes(socket, cursor \\ nil) do
    pagination = if cursor, do: [limit: 20, after: cursor], else: [limit: 20]
    scope = socket.assigns.ash_scope

    page =
      Assistant.list_notes!(%{user_id: scope.actor.id, level: 0}, scope: scope, page: pagination)

    last = List.last(page.results)

    assign(socket, :notes, %{
      shown?: true,
      entries: if(cursor, do: socket.assigns.notes.entries, else: []) ++ page.results,
      more?: page.more?,
      cursor: if(last, do: last.__metadata__.keyset)
    })
  end

  defp load_history(socket, cursor \\ nil) do
    pagination = if cursor, do: [limit: 20, after: cursor], else: [limit: 20]

    page =
      Assistant.list_conversations!(
        scope: socket.assigns.ash_scope,
        query: [select: [:id, :title, :status, :inserted_at, :updated_at]],
        page: pagination
      )

    # The open conversation may already be listed above its page; list it once.
    history =
      if cursor do
        listed = MapSet.new(socket.assigns.history, & &1.id)
        socket.assigns.history ++ Enum.reject(page.results, &MapSet.member?(listed, &1.id))
      else
        page.results
      end

    last = List.last(page.results)

    assign(socket,
      history: history,
      history_more?: page.more?,
      history_cursor: if(last, do: last.__metadata__.keyset)
    )
  end
end
