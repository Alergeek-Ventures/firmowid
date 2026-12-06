defmodule FirmowidWeb.Auth.Views.Login do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.AuthPage
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Auth.Utilities.PendingAuthorization

  def render(assigns) do
    ~H"""
    <.auth_page
      connecting_client={@connecting_client}
      title={gettext("Go to Firmowid")}
      lead={
        @connecting_client &&
          gettext("Log in or create an account to use Firmowid in %{client}.",
            client: @connecting_client.name
          )
      }
    >
      <.simple_form
        for={@form}
        id="login_form"
        action={~p"/auth/user/password/sign_in"}
        phx-update="ignore"
        method="post"
      >
        <.input field={@form[:email]} type="email" label={gettext("Email")} required />
        <.input
          field={@form[:password]}
          type="password"
          label={gettext("Password")}
          required
        />

        <:actions>
          <.input
            id="remember-me"
            name="user[remember_me]"
            checked={false}
            type="checkbox"
            label={gettext("Remember me")}
          />
          <.link kind="unstyled" redirect={~p"/resetuj-haslo"} class="text-sm font-semibold">
            {gettext("Forgot your password?")}
          </.link>
        </:actions>
        <:actions>
          <.button variant="special" phx-disable-with={gettext("Signing in...")} class="w-full">
            {gettext("Log in")}
          </.button>
        </:actions>
      </.simple_form>

      <p class="mt-4 text-center">
        {gettext("Don't have an account?")}
        <.link
          kind="unstyled"
          navigate={~p"/zarejestruj"}
          class="font-semibold text-rust-700 hover:underline"
        >
          {gettext("Sign up")}
        </.link>
      </p>

      <%!-- Above the Google button, which may create the account, so that whenever the
      button can be seen (also above the cookie banner) the sentence can too. --%>
      <.terms_acceptance class="mt-8">
        {gettext("If you do not have an account yet, logging in with Google creates one.")}
      </.terms_acceptance>

      <%!-- The box belongs to the password form, so the browser shows the Google
      button that carries it while it is ticked. --%>
      <div class="[body:has(#remember-me:checked)_&]:hidden">
        <.google_button label={gettext("Log in with Google")} page={:login} class="mt-3" />
      </div>
      <div class="hidden [body:has(#remember-me:checked)_&]:block">
        <.google_button
          label={gettext("Log in with Google")}
          page={:login}
          remember_me
          class="mt-3"
        />
      </div>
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
