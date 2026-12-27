defmodule FirmowidWeb.Auth.Views.Login do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.AuthPage
  import FirmowidWeb.Auth.Components.ProviderButtons, only: [provider_buttons: 1]
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Auth.Utilities.PendingAuthorization

  # The sign-in page offers a code by email and the providers' accounts, which also create the account; the
  # password has its own page behind the faded last button, so the first one asks for little.
  def render(%{live_action: :password} = assigns) do
    ~H"""
    <.auth_page
      connecting_client={@connecting_client}
      title={gettext("Log in with a password")}
      back={~p"/zaloguj"}
      steady
    >
      <.form
        for={@form}
        id="login_form"
        action={~p"/auth/user/password/sign_in"}
        phx-update="ignore"
        method="post"
        data-submit-once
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

        <div class="mt-4 flex justify-end">
          <.link
            kind="unstyled"
            redirect={~p"/resetuj-haslo"}
            data-auth-step
            class="text-sm font-medium text-black underline"
          >{gettext("Forgot your password?")}</.link>
        </div>

        <div class="mt-6">
          <.button variant="special" phx-disable-with={gettext("Signing in...")} class="w-full">
            {gettext("Log in")}
          </.button>
        </div>
      </.form>
    </.auth_page>
    """
  end

  def render(assigns) do
    ~H"""
    <.auth_page
      connecting_client={@connecting_client}
      back={~p"/zaloguj"}
      steady
      back_hidden={!@email_open}
      title={gettext("Go to Firmowid")}
      lead={
        @connecting_client &&
          gettext("Log in or create an account to use Firmowid in %{client}.",
            client: @connecting_client.name
          )
      }
    >
      <div class="flex flex-col gap-3">
        <%!-- The address is asked for only once this way in is chosen; it stays open when
        the page comes back with one, after a failed request. Styled like the Google
        button, the other way in. --%>
        <.button
          :if={!@email_open}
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
                const content = document.querySelector("[data-auth-content]");
                const heightBefore = content.offsetHeight;
                document.getElementById("login-back")?.classList.remove("invisible");
                document.getElementById("other-ways")?.classList.replace("flex", "hidden");
                document.getElementById("signup-hint")?.classList.replace("block", "hidden");
                this.js().hide(this.el);
                this.js().show(form, {display: "flex"});
                // JS.show only shows it in the next frame, too late for the focus to
                // move within the click, and phones open the keyboard only then.
                this.el.style.display = "none";
                form.style.display = "flex";
                form.querySelector("input[type=email]").focus();
                // The form comes in as the screens do: a short fade and a few pixels up, the height running to the new one (not with reduced motion).
                if (!window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
                  form.animate(
                    [{ opacity: 0, translate: "0 8px" }, { opacity: 1, translate: "0 0" }],
                    { duration: 200, easing: "ease-out" }
                  );
                  content.style.overflow = "clip";
                  content
                    .animate([{ height: heightBefore + "px" }, { height: content.offsetHeight + "px" }], {
                      duration: 200,
                      easing: "ease-out"
                    })
                    .finished.then(() => (content.style.overflow = ""), () => {});
                }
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
          class={["flex-col gap-3", if(@email_open, do: "flex", else: "hidden")]}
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

        <%!-- The other ways in are only for choosing from: once the e-mail is chosen, the page shows
        that way alone (and the way back to the choice). --%>
        <div id="other-ways" class={["flex-col gap-3", if(@email_open, do: "hidden", else: "flex")]}>
          <.provider_buttons label={gettext("Log in with Google")} page={:login} />

          <%!-- The same shape as the ways in above, faded: the password is the fallback. --%>
          <.link
            kind="button"
            variant="outline"
            navigate={~p"/zaloguj-haslem"}
            data-auth-step
            class="w-full text-base/none font-medium"
          >
            <%!-- The variant sets the text colour on the link itself. --%>
            <span class="flex items-center gap-1.5 text-grey-600">
              <Lucideicons.lock class="size-5" aria-hidden="true" />
              {gettext("Log in with a password")}
            </span>
          </.link>
        </div>
      </div>

      <%!-- Under the three ways in, which is where this page's design has it. --%>
      <.terms_acceptance kind={:log_in} />

      <%!-- Only on the choice of the way in; a way chosen shows that way and the way back, nothing else. --%>
      <p
        id="signup-hint"
        class={[
          "text-sm text-grey-600",
          if(@email_open, do: "hidden", else: "block")
        ]}
      >
        {pgettext("registration", "Don't have an account yet?")}
        <%!-- On a phone the touch area grows to 48px without changing how it looks. --%>
        <.link
          kind="unstyled"
          navigate={~p"/zarejestruj"}
          data-auth-step
          class="font-semibold text-black max-md:relative max-md:after:absolute max-md:after:-inset-x-2 max-md:after:inset-y-[-15px] max-md:after:content-['']"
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
      |> assign(:email, email)
      # The e-mail form is open when the page comes back with an address, after a failed request.
      |> assign(:email_open, not is_nil(email))
      |> assign(:connecting_client, PendingAuthorization.client(session))
      |> assign(no_padding: true)
      |> assign(:page_title, gettext("Log in"))

    {:ok, socket, temporary_assigns: [form: form]}
  end
end
