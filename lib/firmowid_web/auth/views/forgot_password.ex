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
      <%!-- The reset screen sends an expired link here; the message belongs above the form that
      replaces it. --%>
      <div
        :if={@reset_error}
        role="alert"
        class="flex items-start gap-3 rounded border border-grey-700/10 bg-brick-200 p-4 text-sm text-brick-700"
      >
        <Lucideicons.circle_alert class="mt-0.5 size-4 shrink-0" aria-hidden="true" />
        <p class="leading-[1.35]">{@reset_error}</p>
      </div>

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

  def mount(params, _session, socket) do
    # The reset screen sends an expired link here rather than to the landing page, which has
    # nowhere to show it. The flag lives in the address so the message survives a reconnect.
    reset_error =
      if params["link"] == "nieprawidlowy",
        do: gettext("The password reset link is invalid or has expired.")

    {:ok,
     assign(socket,
       form: to_form(%{}, as: "user"),
       reset_error: reset_error,
       no_padding: true,
       page_title: gettext("Forgot your password?")
     )}
  end
end
