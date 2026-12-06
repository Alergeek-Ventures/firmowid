defmodule FirmowidWeb.Auth.Views.Registration do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.AuthPage
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Analytics
  alias Firmowid.Core
  alias Firmowid.Core.User
  alias FirmowidWeb.Auth.Utilities.PendingAuthorization
  alias FirmowidWeb.Infrastructure.Utilities.PosthogVisitor
  alias FirmowidWeb.Infrastructure.Utilities.TelemetryPath

  def render(assigns) do
    ~H"""
    <.auth_page
      connecting_client={@connecting_client}
      title={gettext("Sign up")}
      lead={
        @connecting_client &&
          gettext(
            "Create an account and fill in a short form to use Firmowid in %{client}. Then you will return to %{client}.",
            client: @connecting_client.name
          )
      }
    >
      <div id="registration-consent-sync" phx-hook="ConsentSync">
        <.simple_form
          for={@form}
          id="registration_form"
          phx-submit="save"
          phx-change="validate"
          phx-trigger-action={@trigger_submit}
          action={~p"/auth/user/password/register"}
          method="post"
        >
          <.input
            id={@form[:email].id}
            name={@form[:email].name}
            value={@form[:email].value}
            errors={email_errors(@form[:email], @email_error)}
            type="email"
            label={gettext("Email")}
            required
          />
          <.input
            id={@form[:password].id}
            name={@form[:password].name}
            value={@form[:password].value}
            errors={password_errors(@form[:password])}
            type="password"
            label={gettext("Password")}
            required
          />
          <%!-- Above both ways of creating the account: this button and Google's below. --%>
          <.terms_acceptance class="mb-4" />

          <:actions>
            <.button
              variant="special"
              phx-disable-with={gettext("Creating account...")}
              class="w-full"
            >
              {gettext("Create account")}
            </.button>
          </:actions>
        </.simple_form>
      </div>

      <p class="mt-4 text-center">
        {gettext("Already have an account?")}
        <.link
          kind="unstyled"
          navigate={~p"/zaloguj"}
          class="font-semibold text-rust-700 hover:underline"
        >
          {gettext("Log in")}
        </.link>
      </p>

      <.google_button label={gettext("Sign up with Google")} page={:registration} />
    </.auth_page>
    """
  end

  def mount(_params, session, socket) do
    # After a failed sign-up the controller sends back the email and, when it is taken, why.
    email = Phoenix.Flash.get(socket.assigns.flash, :email)
    email_error = Phoenix.Flash.get(socket.assigns.flash, :email_error)

    form =
      User
      |> AshPhoenix.Form.for_create(:register_with_password,
        domain: Core,
        as: "user",
        params: %{"email" => email}
      )
      |> to_form()

    socket =
      socket
      |> assign(trigger_submit: false)
      |> assign(:form, form)
      |> assign(:email_error, email_error)
      |> assign(:returned_after_error, not is_nil(email) or not is_nil(email_error))
      |> assign(:visitor, PosthogVisitor.from_connect_params(get_connect_params(socket)))
      |> assign(no_padding: true)
      |> assign(:page_title, gettext("Sign up"))
      |> assign(:connecting_client, PendingAuthorization.client(session))

    capture_page_view(socket)

    {:ok, socket}
  end

  def handle_event("save", %{"user" => user_params}, socket) do
    form = AshPhoenix.Form.validate(socket.assigns.form, user_params)

    if !form.source.valid? do
      Analytics.capture_registration_submitted(
        %{outcome: submission_outcome(form)},
        socket.assigns.visitor
      )
    end

    {:noreply,
     socket
     |> assign(:form, form)
     |> assign(:trigger_submit, form.source.valid?)}
  end

  # The banner in the root layout cannot push to this view, so a hook forwards its answer
  # (see assets/js/hooks/consent_sync.js). Keep the event properties honest for this attempt.
  def handle_event("consent_changed", %{"consent" => consent}, socket) do
    visitor = %{socket.assigns.visitor | consent: Analytics.consent_status(consent)}
    {:noreply, assign(socket, :visitor, visitor)}
  end

  def handle_event("validate", %{"user" => user_params}, socket) do
    form = AshPhoenix.Form.validate(socket.assigns.form, user_params)

    socket =
      socket
      |> assign(:form, form)
      |> assign(:email_error, nil)
      |> assign(:trigger_submit, false)

    {:noreply, socket}
  end

  # The view is captured once, on the first connected mount: a reconnect keeps the socket and
  # must not count the visitor again.
  defp capture_page_view(socket) do
    params = get_connect_params(socket)

    if connected?(socket) and params["_mounts"] == 0 do
      Analytics.capture_registration_page_viewed(
        %{
          returned_after_error: socket.assigns.returned_after_error,
          referrer_path: referrer_path(params)
        },
        socket.assigns.visitor
      )
    end
  end

  # After a live navigation document.referrer still points at the first document, so the
  # socket's _live_referer (the page it navigated from) wins when the browser sends one.
  defp referrer_path(params) do
    live_referer_path(params["_live_referer"]) || TelemetryPath.sanitize(params["referrer_path"])
  end

  defp live_referer_path(url) when is_binary(url) do
    if String.starts_with?(url, "/") do
      TelemetryPath.sanitize(url)
    else
      case URI.parse(url) do
        %URI{scheme: scheme, host: host, path: path}
        when scheme in ["http", "https"] and is_binary(host) and is_binary(path) ->
          TelemetryPath.sanitize(path)

        _uri ->
          nil
      end
    end
  end

  defp live_referer_path(_url), do: nil

  # The password argument only has a minimum length (see AshAuthentication's password
  # transformer); a form rejected for anything else counts as other.
  defp submission_outcome(form) do
    if Enum.any?(AshPhoenix.Form.raw_errors(form), &password_length_error?/1),
      do: :password_too_short,
      else: :other
  end

  defp password_length_error?(%Ash.Error.Changes.InvalidArgument{field: :password, vars: vars}) when is_list(vars),
    do: Keyword.has_key?(vars, :min)

  defp password_length_error?(_error), do: false

  # A taken email comes back from the controller; the rest from the form.
  defp email_errors(_field, email_error) when is_binary(email_error), do: [email_error]

  defp email_errors(field, nil) do
    if Phoenix.Component.used_input?(field),
      do: Enum.map(field.errors, &translate_error/1),
      else: []
  end

  # The password strategy only requires a length, so one plain sentence says what to fix.
  defp password_errors(field) do
    if Phoenix.Component.used_input?(field) and field.errors != [],
      do: [gettext("The password needs at least 8 characters.")],
      else: []
  end
end
