defmodule FirmowidWeb.Auth.Views.ConfirmEmail do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.AuthPage
  import Phoenix.Component, except: [link: 1]

  alias AshAuthentication.AddOn.Confirmation.Actions
  alias FirmowidWeb.Infrastructure.UserAuth

  def render(assigns) do
    ~H"""
    <%!-- Changing the address happens inside the app, where the benefits of a new
    account make no sense: the black panel keeps the drawing alone. --%>
    <.auth_page
      title={gettext("Confirm your email address")}
      panel={if(@email_change?, do: :plain, else: :benefits)}
      lead={confirmation_instruction(@email_change?)}
    >
      <%!-- Form posts to ash_authentication confirmation endpoint (require_interaction? true
           means GET links are rejected — a button-click POST is required). --%>
      <.form
        for={@form}
        id="confirm_email_form"
        action={~p"/auth/user/confirm"}
        method="post"
        phx-update="ignore"
        data-submit-once
      >
        <input type="hidden" name={@form[:confirm].name} value={@token} />
        <.button variant="special" phx-disable-with={gettext("Confirming...")} class="w-full">
          {confirmation_button_label(@email_change?)}
        </.button>
      </.form>

      <div :if={!@email_change?} class="flex flex-col gap-6">
        <hr class="border-grey-200" />

        <p class="text-sm/normal text-grey-600">
          <.link
            kind="unstyled"
            navigate={~p"/zaloguj"}
            class="font-medium text-black underline"
          >{gettext("Log in")}</.link>
        </p>
      </div>
    </.auth_page>
    """
  end

  def mount(%{"token" => token}, session, socket) do
    socket = load_current_user(socket, session)

    case confirmation_details(token) do
      {:ok, %{email_change?: email_change?}} ->
        form = to_form(%{"confirm" => token}, as: "user")

        {:ok,
         assign(socket,
           form: form,
           token: token,
           email_change?: email_change?,
           no_padding: true,
           page_title: gettext("Confirm email address")
         )}

      :error ->
        {:ok,
         socket
         |> put_flash(:error, gettext("The confirmation link is invalid or has expired."))
         |> redirect(to: ~p"/")}
    end
  end

  defp confirmation_details(token) do
    # Verify JWT signature and that it carries a confirm action claim,
    # then read (without consuming) the change saved under its jti.
    with {:ok, %{"act" => "confirm", "jti" => jti, "sub" => subject}, resource} <-
           AshAuthentication.Jwt.verify(token, :firmowid),
         {:ok, user} <- AshAuthentication.subject_to_user(subject, resource),
         strategy = AshAuthentication.Info.strategy!(resource, :confirm),
         {:ok, changes} <- Actions.get_changes(strategy, jti) do
      {:ok, %{email_change?: Map.get(changes, "email") != to_string(user.email)}}
    else
      _ -> :error
    end
  end

  defp confirmation_instruction(true), do: gettext("To change your email address, click the button below.")

  defp confirmation_instruction(false), do: gettext("To confirm your account, click the button below.")

  defp confirmation_button_label(true), do: gettext("Confirm email address change")
  defp confirmation_button_label(false), do: gettext("Confirm account creation")

  defp load_current_user(socket, session) do
    case socket.assigns[:current_user] &&
           UserAuth.load_member(socket.assigns.current_user, session) do
      nil ->
        assign(socket, :current_user, nil)

      {%{member: nil} = user, _organizations} ->
        assign(socket, :current_user, user)

      {user, organizations} ->
        {loaded_user, org, scope} = UserAuth.load_scope_and_avatars(user)

        assign(socket,
          current_user: loaded_user,
          current_org: org,
          organizations: organizations,
          ash_scope: scope
        )
    end
  end
end
