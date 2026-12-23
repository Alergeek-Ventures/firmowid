defmodule FirmowidWeb.Support.Components.Form do
  @moduledoc """
  Help form that sends the member's message to the Firmowid team as a support request
  (see `Firmowid.Core.SupportRequest`). The reply comes by email.

  The member can add a screenshot of the page with form fields masked, a recording of
  the tab while they show the problem, and files of their own. The `SupportForm` hook
  takes the screenshot, runs the recording and adds what the browser can tell about
  itself when the form is submitted; the screen comes from the LiveView the form sits in.
  """
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Inputs
  import FirmowidWeb.DesignSystem.Components.Alert, only: [alert: 1]
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core
  alias Firmowid.Core.Services.SupportAttachments

  require Logger

  @max_attachments 3

  @impl Phoenix.LiveComponent
  def mount(socket) do
    {:ok,
     socket
     |> assign(
       form: empty_form(),
       loading: false,
       status: nil,
       recording_available: false,
       recording: nil,
       screenshot: nil,
       stored: [],
       max_attachments: @max_attachments
     )
     |> allow_upload(:attachments,
       accept: ~w(.png .jpg .jpeg .webp .gif .pdf .txt .csv .xml .xls .xlsx .doc .docx),
       max_entries: @max_attachments,
       auto_upload: true,
       max_file_size: 10_000_000
     )}
  end

  @impl Phoenix.LiveComponent
  def update(assigns, socket) do
    {:ok, assign(socket, assigns)}
  end

  @impl Phoenix.LiveComponent
  def render(assigns) do
    ~H"""
    <div id={@id} phx-hook="SupportForm">
      <.modal id="support-modal" on_cancel={hide_modal("support-modal")}>
        <:header>
          <h2 class="mb-2 text-xl font-semibold">{gettext("Send us a message")}</h2>
          <p class="text-sm text-grey-700">
            {gettext("Found a bug or have an idea? Share it with us — we read every message.")}
          </p>
        </:header>
        <.alert :if={@status == :sent} tone="success" class="mbe-6">
          {gettext("Message sent. We will reply to %{email}.", email: @current_user.email)}
        </.alert>
        <.alert :if={@status == :error} tone="danger" class="mbe-6">
          {gettext("Could not send your request. Please try again.")}
        </.alert>
        <.form
          for={@form}
          id={"#{@id}-form"}
          phx-change="support_validate"
          phx-submit="support_submit"
          phx-target={@myself}
          class="space-y-6"
        >
          <.input
            type="textarea"
            field={@form[:message]}
            label={gettext("Your message")}
            placeholder={gettext("What happened, or what would make Firmowid more useful for you?")}
            rows={5}
            maxlength="4000"
            readonly={@loading}
            required
          />
          <.attachments
            uploads={@uploads}
            myself={@myself}
            recording={@recording}
            recording_available={@recording_available}
            screenshot={@screenshot}
            stored={@stored}
            full?={length(@uploads.attachments.entries) + length(@stored) >= @max_attachments}
            max_attachments={@max_attachments}
          />
          <input type="hidden" name="support[browser]" value="" />
          <p class="text-sm text-grey-700">
            {gettext(
              "Our support team will reply to %{email} within 24 hours. Watch for an email from %{support_email}.",
              email: @current_user.email,
              support_email: "pomoc@firmowid.pl"
            )}
          </p>
          <div class="flex justify-end gap-3">
            <.button type="button" variant="outline" phx-click={hide_modal("support-modal")}>
              {gettext("Cancel")}
            </.button>
            <.button
              type="submit"
              variant="special"
              disabled={@loading || @screenshot == "taking" || !@form.source.valid?}
            >
              {gettext("Send")}
            </.button>
          </div>
        </.form>
      </.modal>
      <div
        :if={@recording == "running"}
        data-support-bar
        role="status"
        class="fixed inset-x-0 bottom-6 z-50 mx-auto flex w-max max-w-[calc(100%-2rem)] flex-wrap items-center gap-3 rounded-full border border-grey-200 bg-grey-900 py-2 pr-2 pl-4 text-sm text-white shadow-small"
      >
        <span
          class="size-2.5 shrink-0 rounded-full bg-brick-500 motion-safe:animate-pulse"
          aria-hidden="true"
        />
        <span>{gettext("Recording this tab. Show us the problem, then click Done.")}</span>
        <.button
          type="button"
          variant="unstyled"
          data-support-action="discard-recording"
          class="rounded-full px-3 py-1.5 text-grey-300 hover:text-white"
        >
          {gettext("Cancel")}
        </.button>
        <.button
          type="button"
          variant="unstyled"
          data-support-action="finish-recording"
          class="rounded-full bg-white px-3 py-1.5 font-medium text-grey-900"
        >
          {gettext("Done")}
        </.button>
      </div>
    </div>
    """
  end

  attr :uploads, :map, required: true
  attr :myself, :any, required: true
  attr :recording, :string, default: nil
  attr :recording_available, :boolean, required: true
  attr :screenshot, :string, default: nil
  attr :stored, :list, required: true
  attr :full?, :boolean, required: true
  attr :max_attachments, :integer, required: true

  defp attachments(assigns) do
    ~H"""
    <div class="space-y-3">
      <p class="text-sm font-medium text-grey-900">{gettext("Show us what you see (optional)")}</p>
      <div class="flex flex-wrap gap-2">
        <.button
          type="button"
          variant="outline"
          size="small"
          data-support-action="screenshot"
          disabled={@full? or @screenshot == "taking"}
        >
          <Lucideicons.camera class="size-4" aria-hidden="true" />
          {if @screenshot == "taking",
            do: gettext("Taking a screenshot…"),
            else: gettext("Screenshot")}
        </.button>
        <.button
          :if={@recording_available and is_nil(@recording)}
          type="button"
          variant="outline"
          size="small"
          data-support-action="record"
        >
          <Lucideicons.circle_dot class="size-4" aria-hidden="true" />
          {gettext("Record the problem")}
        </.button>
        <.button
          as="label"
          variant="outline"
          size="small"
          for={@uploads.attachments.ref}
          disabled={@full?}
        >
          <Lucideicons.paperclip class="size-4" aria-hidden="true" />
          {gettext("Add a file")}
        </.button>
        <.live_file_input upload={@uploads.attachments} class="sr-only" disabled={@full?} />
      </div>
      <ul
        :if={@uploads.attachments.entries != [] or @stored != [] or @recording == "done"}
        class="space-y-2"
      >
        <li
          :if={@recording == "done"}
          class="flex items-center gap-3 rounded-lg bg-grey-100 px-3 py-2 text-sm"
        >
          <Lucideicons.circle_dot class="size-4 shrink-0 text-brick-500" aria-hidden="true" />
          <span class="min-w-0 flex-1">{gettext("Recording of this tab")}</span>
          <.button
            type="button"
            variant="unstyled"
            data-support-action="discard-recording"
            aria-label={gettext("Remove the recording")}
            class="text-grey-600 hover:text-grey-900"
          >
            <Lucideicons.x class="size-4" />
          </.button>
        </li>
        <li
          :for={{key, filename} <- Enum.map(@stored, &{&1, stored_filename(&1)})}
          class="flex items-center gap-3 rounded-lg bg-grey-100 px-3 py-2 text-sm"
        >
          <Lucideicons.file_text class="size-4 shrink-0" aria-hidden="true" />
          <span class="min-w-0 flex-1 truncate" title={filename}>{filename}</span>
          <.button
            type="button"
            variant="unstyled"
            phx-click="support_remove_stored"
            phx-value-key={key}
            phx-target={@myself}
            aria-label={gettext("Remove %{file}", file: filename)}
            class="text-grey-600 hover:text-grey-900"
          >
            <Lucideicons.x class="size-4" />
          </.button>
        </li>
        <li
          :for={entry <- @uploads.attachments.entries}
          class="flex items-center gap-3 rounded-lg bg-grey-100 px-3 py-2 text-sm"
        >
          <.live_img_preview
            :if={String.starts_with?(entry.client_type, "image/")}
            entry={entry}
            class="size-10 shrink-0 rounded border border-grey-200 object-cover object-top"
          />
          <Lucideicons.file_text
            :if={not String.starts_with?(entry.client_type, "image/")}
            class="size-4 shrink-0"
            aria-hidden="true"
          />
          <span class="min-w-0 flex-1 truncate" title={entry.client_name}>{entry.client_name}</span>
          <span :if={!entry.done?} class="text-xs text-grey-600">{entry.progress}%</span>
          <.button
            type="button"
            variant="unstyled"
            phx-click="support_remove_attachment"
            phx-value-ref={entry.ref}
            phx-target={@myself}
            aria-label={gettext("Remove %{file}", file: entry.client_name)}
            class="text-grey-600 hover:text-grey-900"
          >
            <Lucideicons.x class="size-4" />
          </.button>
        </li>
      </ul>
      <p
        :for={message <- upload_messages(@uploads.attachments, @max_attachments)}
        class="text-sm text-brick-600"
      >
        {message}
      </p>
      <p :if={@screenshot == "failed"} class="text-sm text-brick-600">
        {gettext("The screenshot did not work. Take one with your system and add it as a file.")}
      </p>
    </div>
    """
  end

  @impl Phoenix.LiveComponent
  def handle_event("support_init", params, socket) do
    {:noreply,
     assign(socket,
       recording_available: params["recording_available"] == true,
       recording: recording_state(params["recording"])
     )}
  end

  def handle_event("support_screenshot", %{"state" => state}, socket) when state in ~w(taking taken failed) do
    {:noreply, assign(socket, screenshot: state)}
  end

  def handle_event("support_recording", %{"state" => state}, socket) do
    {:noreply, assign(socket, recording: recording_state(state), status: nil)}
  end

  def handle_event("support_remove_attachment", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :attachments, ref)}
  end

  def handle_event("support_remove_stored", %{"key" => key}, socket) do
    {:noreply, update(socket, :stored, &List.delete(&1, key))}
  end

  def handle_event("support_validate", %{"support" => params}, socket) do
    {:noreply, assign(socket, form: build_form(params), status: nil)}
  end

  def handle_event("support_submit", %{"support" => params}, socket) do
    form = build_form(params)
    %{message: message} = Ecto.Changeset.apply_changes(form.source)
    page = page(socket)
    browser = browser(params["browser"])
    scope = socket.assigns.scope
    organization_id = scope.tenant

    # Stored files stay with the form until a request carries them, so sending again after an
    # error does not lose them.
    attachments =
      socket.assigns.stored ++
        consume_uploaded_entries(socket, :attachments, fn %{path: path}, entry ->
          {:ok, SupportAttachments.store!(organization_id, path, entry.client_name)}
        end)

    {:noreply,
     socket
     |> assign(form: form, loading: true, status: nil, stored: attachments)
     |> start_async(:send, fn ->
       Core.send_support_request(message, page, browser, attachments, scope: scope)
     end)}
  end

  @impl Phoenix.LiveComponent
  def handle_async(:send, {:ok, {:ok, _ticket_number}}, socket) do
    # A file still uploading when the member sent was not part of the request.
    socket =
      Enum.reduce(
        socket.assigns.uploads.attachments.entries,
        socket,
        &cancel_upload(&2, :attachments, &1.ref)
      )

    {:noreply,
     socket
     |> assign(
       form: empty_form(),
       loading: false,
       status: :sent,
       recording: nil,
       screenshot: nil,
       stored: []
     )
     |> push_event("support:sent", %{})}
  end

  def handle_async(:send, {:ok, {:error, error}}, socket) do
    Logger.error("Support request not sent: #{Exception.message(Ash.Error.to_error_class(error))}")

    {:noreply, assign(socket, loading: false, status: :error)}
  end

  def handle_async(:send, {:exit, reason}, socket) do
    Logger.error("Support request not sent: #{Exception.format_exit(reason)}")
    {:noreply, assign(socket, loading: false, status: :error)}
  end

  defp stored_filename(key) do
    {_organization_id, _id, filename} = SupportAttachments.parts(key)
    filename
  end

  defp recording_state(state) when state in ~w(running done), do: state
  defp recording_state(_none), do: nil

  defp upload_messages(upload, max_attachments) do
    errors = upload_errors(upload) ++ Enum.flat_map(upload.entries, &upload_errors(upload, &1))

    errors
    |> Enum.uniq()
    |> Enum.map(fn
      :too_large -> gettext("A file can have up to 10 MB.")
      :too_many_files -> gettext("You can add up to %{count} files.", count: max_attachments)
      :not_accepted -> gettext("Add a picture, a PDF, a text file, a spreadsheet or a document.")
      _other -> gettext("This file cannot be added.")
    end)
  end

  # The LiveView the form sits in tells which screen the member is on.
  defp page(socket) do
    %{
      "path" => socket.assigns.current_uri.path,
      "view" => inspect(socket.view),
      "live_action" => socket.assigns.live_action && Atom.to_string(socket.assigns.live_action)
    }
  end

  # The hook's JSON is the browser's own report; anything else is dropped.
  defp browser(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, %{} = browser} -> browser
      _invalid -> %{}
    end
  end

  defp browser(nil), do: %{}

  defp empty_form do
    build_form(%{})
  end

  defp build_form(params) do
    {%{}, %{message: :string}}
    |> Ecto.Changeset.cast(params, [:message])
    |> Ecto.Changeset.validate_required([:message])
    |> Phoenix.Component.to_form(as: :support)
  end
end
