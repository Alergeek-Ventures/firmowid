defmodule FirmowidWeb.Auth.Views.Login do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.AuthPage
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Auth.Utilities.PendingAuthorization

  # The sign-in page offers a code by email and Google, which also create the account; the
  # password has its own page behind the faded last button, so the first one asks for little.
  def render(%{live_action: :password} = assigns) do
    ~H"""
    <.auth_page connecting_client={@connecting_client} title={gettext("Log in with a password")}>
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

      <hr class="border-grey-200" />

      <p class="text-sm/normal">
        <.link
          kind="unstyled"
          navigate={~p"/zaloguj"}
          class="font-medium text-black underline"
        >{gettext("Log in with a code instead")}</.link>
      </p>
    </.auth_page>
    """
  end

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
      <%!-- Above the buttons, as the email and Google ways in create the account when
      there is none, so that whenever they can be seen (also above the cookie banner) the
      sentence can too. --%>
      <.terms_acceptance />

      <div class="flex flex-col gap-3">
        <%!-- The address is asked for only once this way in is chosen; it stays open when
        the page comes back with one, after a failed request. Styled like the Google
        button, the other way in. --%>
        <.button
          :if={!@email}
          id="email_option"
          type="button"
          variant="outline"
          phx-hook=".EmailOption"
          class="w-full gap-1.5 bg-white text-base/none font-medium"
        >
          <Lucideicons.mail class="size-5" aria-hidden="true" />
          {gettext("Log in with email")}
        </.button>
        <script :type={Phoenix.LiveView.ColocatedHook} name=".EmailOption">
          export default {
            mounted() {
              this.el.addEventListener("click", () => {
                const form = document.getElementById("sign_in_code_request_form");
                // Recorded through LiveView first, so its updates keep the form open.
                this.js().hide(this.el);
                this.js().show(form, {display: "flex"});
                // JS.show only shows it in the next frame, too late for the focus to
                // move within the click, and phones open the keyboard only then.
                this.el.style.display = "none";
                form.style.display = "flex";
                form.querySelector("input[type=email]").focus();
              });
            }
          }
        </script>

        <.form
          for={@form}
          id="sign_in_code_request_form"
          action={~p"/auth/user/otp/request"}
          phx-update="ignore"
          method="post"
          class={["flex-col gap-3", if(@email, do: "flex", else: "hidden")]}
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
          <.button variant="special" phx-disable-with={gettext("Sending...")} class="w-full">
            {gettext("Send a code")}
          </.button>
        </.form>

        <.google_button label={gettext("Log in with Google")} page={:login} />

        <%!-- The same shape as the ways in above, faded: the password is the fallback. --%>
        <.link
          kind="button"
          variant="outline"
          navigate={~p"/zaloguj-haslem"}
          class="w-full text-base/none font-medium"
        >
          <%!-- The variant sets the text colour on the link itself. --%>
          <span class="flex items-center gap-1.5 text-grey-500">
            <Lucideicons.lock class="size-5" aria-hidden="true" />
            {gettext("Log in with a password")}
          </span>
        </.link>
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
      |> assign(:email, email)
      |> assign(:connecting_client, PendingAuthorization.client(session))
      |> assign(no_padding: true)
      |> assign(:page_title, gettext("Log in"))

    {:ok, socket, temporary_assigns: [form: form]}
  end
end
