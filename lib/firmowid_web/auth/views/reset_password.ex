defmodule FirmowidWeb.Auth.Views.ResetPassword do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.AuthPage
  import Phoenix.Component, except: [link: 1]

  def render(assigns) do
    ~H"""
    <.auth_page
      title={gettext("Reset password")}
      lead={gettext("Enter a new password, at least 8 characters.")}
    >
      <%!-- Form posts to ash_authentication password reset endpoint --%>
      <.form
        for={@form}
        id="reset_password_form"
        action={~p"/auth/user/password/reset"}
        method="post"
        phx-update="ignore"
        data-submit-once
      >
        <p :if={@form.errors != []} class="mb-4 text-sm/normal text-brick-600">
          {gettext("Oops, something went wrong! Check the errors below.")}
        </p>

        <input type="hidden" name={@form[:reset_token].name} value={@reset_token} />
        <.auth_field
          id={@form[:password].id}
          name={@form[:password].name}
          value={@form[:password].value}
          type="password"
          label={gettext("New password")}
          placeholder={gettext("Minimum 8 characters")}
          autocomplete="new-password"
          required
        />

        <div class="mt-6">
          <.button
            variant="special"
            phx-disable-with={gettext("Resetting...")}
            class="w-full"
          >
            {gettext("Reset password")}
          </.button>
        </div>
      </.form>

      <hr class="border-grey-200" />

      <p class="text-sm/normal text-grey-600">
        <.link
          kind="unstyled"
          navigate={~p"/zarejestruj"}
          class="font-medium text-black underline"
        >{gettext("Sign up")}</.link>
        <span class="text-grey-300">|</span>
        <.link
          kind="unstyled"
          navigate={~p"/zaloguj"}
          class="font-medium text-black underline"
        >{gettext("Log in")}</.link>
      </p>
    </.auth_page>
    """
  end

  def mount(%{"token" => token}, _session, socket) do
    # Verify token is valid by attempting to get user from it
    case verify_reset_token(token) do
      {:ok, _token} ->
        form = to_form(%{"reset_token" => token}, as: "user")

        {:ok,
         assign(socket,
           form: form,
           reset_token: token,
           no_padding: true,
           page_title: gettext("Reset password")
         )}

      :error ->
        # The request form explains the expired link above its field, where a new one can be
        # asked for; the landing page has nowhere to show it.
        {:ok, redirect(socket, to: ~p"/resetuj-haslo?link=nieprawidlowy")}
    end
  end

  defp verify_reset_token(token) do
    # Verify the JWT signature and claims without triggering the actual reset action.
    # The previous implementation called Strategy.action(:reset, ...) which could
    # consume the token before the user submits the form.
    case AshAuthentication.Jwt.verify(token, :firmowid) do
      {:ok, %{"act" => "password_reset_with_password"}, _resource} -> {:ok, token}
      _ -> :error
    end
  end
end
