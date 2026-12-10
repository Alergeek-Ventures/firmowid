defmodule FirmowidWeb.Support.Components.Form do
  @moduledoc """
  Help form that sends the member's message to the Firmowid team as a support request
  (see `Firmowid.Core.SupportRequest`). The reply comes by email.

  The `SupportForm` hook adds what the browser can tell about itself when the form is
  submitted; the screen comes from the LiveView the form sits in.
  """
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Inputs
  import FirmowidWeb.DesignSystem.Components.Alert, only: [alert: 1]
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core

  require Logger

  @impl Phoenix.LiveComponent
  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign_new(:form, &empty_form/0)
     |> assign_new(:loading, fn -> false end)
     |> assign_new(:status, fn -> nil end)}
  end

  @impl Phoenix.LiveComponent
  def render(assigns) do
    ~H"""
    <div id={@id}>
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
          phx-hook="SupportForm"
          phx-target={@myself}
          class="space-y-6"
        >
          <fieldset>
            <legend class="mb-2 text-sm font-medium text-grey-900">
              {gettext("What is it about?")}
            </legend>
            <.radio_group field={@form[:category]} class="flex-wrap gap-x-4">
              <:radio value="bug">
                {pgettext("support request category", "Something is not working")}
              </:radio>
              <:radio value="idea">{pgettext("support request category", "Idea")}</:radio>
              <:radio value="question">{pgettext("support request category", "Question")}</:radio>
            </.radio_group>
          </fieldset>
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
          <input type="hidden" name="support[browser]" value="" />
          <p class="text-sm text-grey-700">
            {gettext(
              "We will add the screen you are on and your browser details so we do not have to ask. We reply by email."
            )}
          </p>
          <div class="flex justify-end gap-3">
            <.button type="button" variant="outline" phx-click={hide_modal("support-modal")}>
              {gettext("Cancel")}
            </.button>
            <.button type="submit" variant="special" disabled={@loading || !@form.source.valid?}>
              {gettext("Send")}
            </.button>
          </div>
        </.form>
      </.modal>
    </div>
    """
  end

  @impl Phoenix.LiveComponent
  def handle_event("support_validate", %{"support" => params}, socket) do
    {:noreply, assign(socket, form: build_form(params), status: nil)}
  end

  def handle_event("support_submit", %{"support" => params}, socket) do
    form = build_form(params)
    %{message: message, category: category} = Ecto.Changeset.apply_changes(form.source)
    page = page(socket)
    browser = browser(params["browser"])
    scope = socket.assigns.scope

    {:noreply,
     socket
     |> assign(form: form, loading: true, status: nil)
     |> start_async(:send, fn ->
       Core.send_support_request(message, category, page, browser, scope: scope)
     end)}
  end

  @impl Phoenix.LiveComponent
  def handle_async(:send, {:ok, {:ok, _ticket_number}}, socket) do
    {:noreply, assign(socket, form: empty_form(), loading: false, status: :sent)}
  end

  def handle_async(:send, {:ok, {:error, error}}, socket) do
    Logger.error("Support request not sent: #{Exception.message(Ash.Error.to_error_class(error))}")

    {:noreply, assign(socket, loading: false, status: :error)}
  end

  def handle_async(:send, {:exit, reason}, socket) do
    Logger.error("Support request not sent: #{Exception.format_exit(reason)}")
    {:noreply, assign(socket, loading: false, status: :error)}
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
    build_form(%{"category" => "bug"})
  end

  defp build_form(params) do
    {%{},
     %{
       message: :string,
       category: Ecto.ParameterizedType.init(Ecto.Enum, values: Core.SupportRequest.categories())
     }}
    |> Ecto.Changeset.cast(params, [:message, :category])
    |> Ecto.Changeset.validate_required([:message, :category])
    |> Phoenix.Component.to_form(as: :support)
  end
end
