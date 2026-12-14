defmodule FirmowidWeb.Auth.Views.Login do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.AuthPage
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Auth.Utilities.PendingAuthorization

  def render(assigns) do
    ~H"""
    <.auth_page
      connecting_client={@connecting_client}
      title={gettext("Log in")}
      lead={
        @connecting_client &&
          gettext("Log in or create an account to use Firmowid in %{client}.",
            client: @connecting_client.name
          )
      }
    >
      <%!-- The box belongs to the password form, so the browser shows the Google
      button that carries it while it is ticked. --%>
      <div class="[body:has(#remember-me:checked)_&]:hidden">
        <.google_button label={gettext("Continue with Google")} page={:login} />
      </div>
      <div class="hidden [body:has(#remember-me:checked)_&]:block">
        <.google_button label={gettext("Continue with Google")} page={:login} remember_me />
      </div>
      <.auth_divider />

      <.form
        for={@form}
        id="login_form"
        action={~p"/auth/user/password/sign_in"}
        phx-update="ignore"
        method="post"
      >
        <div class="flex flex-col gap-4">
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
          <.auth_field
            id={@form[:password].id}
            name={@form[:password].name}
            value={@form[:password].value}
            type="password"
            label={gettext("Password")}
            autocomplete="current-password"
            required
          />
        </div>

        <div class="mt-4 flex items-center justify-between gap-4">
          <.input
            id="remember-me"
            name="user[remember_me]"
            checked={false}
            type="checkbox"
            label={gettext("Remember me")}
          />
          <.link
            kind="unstyled"
            redirect={~p"/resetuj-haslo"}
            class="text-sm/normal font-medium text-black underline"
          >{gettext("Forgot your password?")}</.link>
        </div>

        <div class="mt-6">
          <.button variant="special" phx-disable-with={gettext("Signing in...")} class="w-full">
            {gettext("Log in")}
          </.button>
        </div>
      </.form>

      <%!-- Above the Google button, which may create the account, so that whenever the
      button can be seen (also above the cookie banner) the sentence can too. --%>
      <.terms_acceptance>
        {gettext("If you do not have an account yet, logging in with Google creates one.")}
      </.terms_acceptance>

      <hr class="border-grey-200" />

      <p class="text-sm/normal text-grey-600">
        {gettext("Don't have an account?")}
        <.link
          kind="unstyled"
          navigate={~p"/zarejestruj"}
          class="font-medium text-black underline"
        >{gettext("Sign up")}</.link>
      </p>
    </.auth_page>
    """
  end

  def mount(_params, session, socket) do
    email = Phoenix.Flash.get(socket.assigns.flash, :email)
    form = to_form(%{"email" => email}, as: "user")

    socket =
      socket
      |> assign(form: form)
      |> assign(:connecting_client, PendingAuthorization.client(session))
      |> assign(no_padding: true)
      |> assign(:page_title, gettext("Log in"))

    {:ok, socket, temporary_assigns: [form: form]}
  end
end
