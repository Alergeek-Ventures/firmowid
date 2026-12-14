defmodule FirmowidWeb.Auth.Views.ForgotPassword do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.AuthPage
  import Phoenix.Component, except: [link: 1]

  def render(assigns) do
    ~H"""
    <.auth_page
      title={gettext("Can't remember your password?")}
      lead={gettext("We will send a password reset link to your inbox")}
    >
      <%!-- Form posts to ash_authentication password reset request endpoint --%>
      <.form
        for={@form}
        id="reset_password_form"
        action={~p"/auth/user/password/reset_request"}
        method="post"
        phx-update="ignore"
      >
        <.auth_field
          id={@form[:email].id}
          name={@form[:email].name}
          value={@form[:email].value}
          type="email"
          label={gettext("Email")}
          placeholder="jan@twojafirma.pl"
          autocomplete="email"
          required
        />

        <div class="mt-6">
          <.button
            variant="special"
            phx-disable-with={gettext("Sending...")}
            class="w-full"
          >
            {gettext("Send password reset instructions")}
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

  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       form: to_form(%{}, as: "user"),
       no_padding: true,
       page_title: gettext("Forgot your password?")
     )}
  end
end
