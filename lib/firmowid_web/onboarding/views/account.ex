defmodule FirmowidWeb.Onboarding.Views.Account do
  @moduledoc """
  The first screens of the sign-up flow, where the visitor makes an account or logs in (Figma
  "01 – Konto", "01a – E-mail", "01b – Hasło", "02 – Wpisz kod"): Google, a code sent to the e-mail
  address, or a password. Every way ends in the account, and the account leads to the welcome screen
  of the company card (`FirmowidWeb.Onboarding.Views.Start`); one that has a company goes to the app.

  The screens are one LiveView, so the address the visitor typed stays while they move between them:

    * `:account`: the three ways in.
    * `:email`: the address the code goes to. An address with an account is logged in by the code, a
      new one gets an account by it; the screen does not say which.
    * `:code`: the code that is on its way, typed in the cells. One that is wrong or past its time is
      told so under them, and a new one can be asked for.
    * `:password`: one form. An address with an account is logged in when the password fits; one with
      another password is told so, and sent to the code. A new address gets no account yet: the
      password waits in the browser while a code goes to the address, and the code makes the account
      with it (`FirmowidWeb.Auth.Plugs.PendingPassword`).

  The providers' logins and the logins by password are posted from here to the app's own authentication
  (`FirmowidWeb.Auth.Controllers.AuthController`), which brings a failed one back to these screens.
  The password of a new account goes to `FirmowidWeb.Onboarding.Controllers.LoginController`, as does
  the request for a new code while it waits, and the address a code was sent to: only a request can
  write the session, which keeps the screen of the code through a reload or a lost connection (a
  phone drops it while the visitor reads the mail).
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.AuthPage
  import FirmowidWeb.Auth.Components.ProviderButtons, only: [provider_buttons: 1]
  import FirmowidWeb.DesignSystem.Components.Notice
  import FirmowidWeb.Onboarding.Components.CodeEntry
  import FirmowidWeb.Onboarding.Components.Field
  import FirmowidWeb.Onboarding.Components.LoginParts, only: [change_email: 1, terms: 1]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Analytics
  alias FirmowidWeb.Auth.Plugs.PendingIdentity
  alias FirmowidWeb.Auth.Plugs.PendingPassword
  alias FirmowidWeb.Auth.Views.SignInCode
  alias FirmowidWeb.Infrastructure.Utilities.PosthogVisitor
  alias FirmowidWeb.Infrastructure.Utilities.TelemetryPath
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Plugs.ClientAddress
  alias FirmowidWeb.Onboarding.Utilities.AccountCheck
  alias FirmowidWeb.Onboarding.Utilities.CodeRequest
  alias Phoenix.LiveView.JS

  # A new code can be asked for this often; the code's own limit (three in ten minutes) stands
  # behind it.
  @cooldown_ms to_timeout(second: 30)

  @password_path "/auth/user/password"

  @impl true
  def mount(_params, session, socket) do
    socket = assign_page(socket, session)
    capture_page_view(socket)

    email =
      if socket.assigns.live_action == :code,
        do: session[SignInCode.session_key()],
        else: Phoenix.Flash.get(socket.assigns.flash, :email)

    email = to_string(email)

    {:ok,
     socket
     |> assign(email: email, pending_provider: PendingIdentity.provider(session, email))
     |> assign_sent_code()}
  end

  # The entrance to the sign-up, where every link to it leads. It counts once, on the first connected
  # mount: a reconnect mounts the view again and must not count the visitor twice.
  defp capture_page_view(socket) do
    params = get_connect_params(socket)

    if connected?(socket) and socket.assigns.live_action == :account and params["_mounts"] == 0 do
      Analytics.capture_registration_page_viewed(
        %{
          returned_after_error: socket.assigns.notice != nil,
          referrer_path: TelemetryPath.referrer_path(params)
        },
        socket.assigns.visitor
      )
    end
  end

  # What the controller says of the code it was asked for, on the way of a new password.
  defp assign_sent_code(socket) do
    case Phoenix.Flash.get(socket.assigns.flash, :code_sent) do
      "first" -> start_cooldown(socket)
      "again" -> socket |> start_cooldown() |> assign(:info, code_sent_again())
      nil -> socket
    end
  end

  defp assign_page(socket, session) do
    flash = socket.assigns.flash
    params = get_connect_params(socket)

    assign(socket,
      # A page of its own, without the app's padding.
      no_padding: true,
      client_ip: session[ClientAddress.session_key()],
      visitor: PosthogVisitor.from_connect_params(params),
      # A reconnect mounts the view again on a screen that was already counted.
      counted: if(params["_mounts"] != 0, do: socket.assigns.live_action),
      screen: nil,
      email: "",
      code: "",
      code_error: nil,
      email_error: nil,
      email_taken?: false,
      password_error: nil,
      # What the controller says of a login that failed there.
      notice: Phoenix.Flash.get(flash, :account_error),
      info: nil,
      cooldown?: false,
      trigger_submit: false,
      submit_to: nil,
      # The address a password of a new account waits for in this browser.
      pending_email: PendingPassword.email(session),
      resend?: false,
      sent?: false
    )
  end

  @impl true
  def handle_params(params, _uri, socket) do
    screen = socket.assigns.live_action

    socket = if socket.assigns.screen in [nil, screen], do: socket, else: forget_messages(socket)

    case screen do
      # The code screen needs the address it was sent to.
      :code when socket.assigns.email == "" ->
        {:noreply, push_patch(socket, to: Navigation.email_path())}

      :code ->
        {:noreply,
         socket
         |> assign(screen: :code, code_error: code_error(socket, params))
         |> keep_attempt()
         |> capture_view(:code)}

      :password ->
        {:noreply,
         socket
         |> assign(
           screen: :password,
           email_taken?: Phoenix.Flash.get(socket.assigns.flash, :email_taken) != nil
         )
         |> capture_view(:password)}

      screen ->
        {:noreply, socket |> assign(screen: screen) |> capture_view(screen)}
    end
  end

  # A code is called wrong only with the attempt that was: the screen loaded again has none to correct.
  defp code_error(socket, params) do
    (Phoenix.Flash.get(socket.assigns.flash, :code_attempt) &&
       Navigation.code_error(params["blad"])) ||
      (Phoenix.Flash.get(socket.assigns.flash, :code_limit) && :requests)
  end

  # A code that was not taken comes back into the cells, to be corrected.
  defp keep_attempt(%{assigns: %{code_error: nil}} = socket), do: socket

  defp keep_attempt(socket) do
    attempt = socket.assigns.flash |> Phoenix.Flash.get(:code_attempt) |> to_string()

    assign(
      socket,
      :code,
      attempt |> String.upcase() |> String.replace(~r/[^A-Z]/, "") |> String.slice(0, 6)
    )
  end

  defp forget_messages(socket),
    do:
      assign(socket, notice: nil, info: nil, email_error: nil, email_taken?: false, password_error: nil, code_error: nil)

  # Every screen the visitor enters counts, once each time they enter it, like the steps of the flow.
  defp capture_view(socket, screen) do
    if connected?(socket) and socket.assigns.counted != screen,
      do: Analytics.capture_registration_step_viewed(%{step: screen}, socket.assigns.visitor)

    assign(socket, :counted, screen)
  end

  @impl true
  def handle_event("wyslij-kod", %{"email" => email}, %{assigns: %{screen: :email}} = socket) do
    email = String.trim(email)
    socket = assign(socket, email: email)

    case validate_email(email) do
      :ok -> request_code(socket)
      {:error, message} -> {:noreply, assign(socket, :email_error, message)}
    end
  end

  def handle_event("wyslij-ponownie", _params, %{assigns: %{email: email}} = socket) when email != "" do
    # While a password waits, the controller sends the code, so that the password lasts as long.
    if password_waits?(socket.assigns),
      do: {:noreply, assign(socket, :resend?, true)},
      else: request_code(socket)
  end

  def handle_event(
        "haslo",
        %{"user" => %{"email" => email, "password" => password}},
        %{assigns: %{screen: :password}} = socket
      ) do
    email = String.trim(email)

    socket =
      assign(socket, email: email, email_error: nil, email_taken?: false, password_error: nil)

    case validate_email(email) do
      {:error, message} -> {:noreply, assign(socket, :email_error, message)}
      :ok -> {:noreply, send_password(socket, email, password)}
    end
  end

  def handle_event("zamknij-komunikat", _params, socket), do: {:noreply, assign(socket, :notice, nil)}

  def handle_event("zamknij-email", _params, socket),
    do: {:noreply, assign(socket, email_error: nil, email_taken?: false)}

  def handle_event("zamknij-haslo", _params, socket), do: {:noreply, assign(socket, :password_error, nil)}

  def handle_event("zamknij-kod", _params, socket), do: {:noreply, assign(socket, code_error: nil, info: nil)}

  @impl true
  def handle_info(:cooldown_over, socket), do: {:noreply, assign(socket, :cooldown?, false)}

  defp validate_email(""), do: {:error, pgettext("registration", "Enter your e-mail address.")}

  defp validate_email(email) do
    if CodeRequest.address?(email),
      do: :ok,
      else: {:error, pgettext("registration", "This e-mail address looks wrong. Check it for typos.")}
  end

  # An address with an account is signed in with the password; a new one gets the code first, and needs
  # a password of 8 characters. An address that was not asked about (the question is limited) is taken
  # for a new one: the code then logs its account in and leaves its password as it is.
  defp send_password(socket, email, password) do
    cond do
      AccountCheck.registered?(email, socket.assigns.client_ip) ->
        assign(socket, submit_to: @password_path <> "/sign_in", trigger_submit: true)

      not PendingPassword.long_enough?(password) ->
        assign(socket, :password_error, gettext("The password needs at least 8 characters."))

      true ->
        assign(socket, submit_to: Navigation.password_path(), trigger_submit: true)
    end
  end

  defp password_waits?(%{pending_email: pending, email: email}), do: pending == String.downcase(email)

  defp request_code(socket) do
    case CodeRequest.send_code(socket.assigns.email, :sign_up) do
      :ok ->
        Analytics.capture_registration_code_sent(%{flow: :account}, socket.assigns.visitor)
        socket = start_cooldown(socket)

        # Asked for again on the screen of the code, which stays and says so. From another screen the
        # address goes to the controller, which keeps it and opens the screen of the code.
        if socket.assigns.screen == :code,
          do: {:noreply, assign(socket, info: code_sent_again(), code_error: nil)},
          else: {:noreply, assign(socket, :sent?, true)}

      {:error, :limit} ->
        {:noreply, request_failed(socket)}
    end
  end

  defp code_sent_again, do: pgettext("registration", "We've resent the code.")

  defp request_failed(%{assigns: %{screen: :email}} = socket),
    do: assign(socket, :email_error, CodeRequest.too_many_codes())

  defp request_failed(socket), do: assign(socket, code_error: :requests, info: nil)

  defp start_cooldown(socket) do
    Process.send_after(self(), :cooldown_over, @cooldown_ms)
    assign(socket, :cooldown?, true)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.auth_page
      title={title(@screen)}
      lead={lead(@screen, @email, @pending_provider)}
      size={if(@screen == :account, do: :headline, else: :large)}
      back={if(@screen in [:email, :password, :code], do: Navigation.account_path())}
      back_patch
    >
      <div id="account-screen" phx-hook="ConsentSync" class="flex flex-col gap-6">
        <.notice
          :if={@notice && @screen in [:account, :password]}
          id="account-notice"
          kind={:error}
          body={@notice}
          dismiss="zamknij-komunikat"
        />
        <.screen
          screen={@screen}
          email={@email}
          code={@code}
          code_error={@code_error}
          info={@info}
          cooldown?={@cooldown?}
          email_error={@email_error}
          email_taken?={@email_taken?}
          password_error={@password_error}
          submit_to={@submit_to}
          trigger_submit={@trigger_submit}
          password_waits?={password_waits?(assigns)}
        />
        <.form
          :if={@screen == :code and password_waits?(assigns)}
          for={%{}}
          id="password-code-form"
          action={~p"/rejestracja/haslo/kod"}
          method="post"
          phx-trigger-action={@resend?}
          class="hidden"
        >
          <input type="hidden" name="strona" value="rejestracja" />
        </.form>
        <.form
          :if={@screen == :email}
          for={%{}}
          id="code-address-form"
          action={~p"/rejestracja/kod"}
          method="post"
          phx-trigger-action={@sent?}
          class="hidden"
        >
          <input type="hidden" name="email" value={@email} />
        </.form>
      </div>
    </.auth_page>
    """
  end

  defp title(:account), do: gettext("Create account")
  defp title(:email), do: pgettext("registration", "Enter Firmowid")
  defp title(:password), do: pgettext("registration", "Set a password")
  defp title(:code), do: pgettext("registration", "Enter the code from the email.")
  defp title(nil), do: ""

  defp lead(:email, _email, _provider),
    do: pgettext("registration", "Enter the address we should send the login code to.")

  defp lead(:code, email, nil), do: pgettext("registration", "We've sent a code to %{email}.", email: email)

  defp lead(:code, email, provider), do: SignInCode.prove_address(provider, email)

  defp lead(_screen, _email, _provider), do: nil

  # 01: the providers' accounts, the e-mail, the password.
  defp screen(%{screen: :account} = assigns) do
    ~H"""
    <div class="flex flex-col gap-10">
      <div class="flex flex-col gap-6">
        <.provider_buttons label={gettext("Continue with Google")} page={:onboarding} />
        <.auth_divider />
        <div class="flex flex-col gap-3">
          <.link
            id="email-option"
            kind="button"
            variant="outline"
            patch={Navigation.email_path()}
            class="w-full text-base/none font-medium"
          >
            <span class="flex items-center gap-1.5 text-grey-900">
              <Lucideicons.mail class="size-5" aria-hidden="true" />
              {pgettext("registration", "Send a code by e-mail")}
            </span>
          </.link>
          <%!-- The same shape as the way above, faded: the password is the fallback. --%>
          <.link
            id="password-option"
            kind="button"
            variant="outline"
            patch={Navigation.password_path()}
            class="w-full text-base/none font-medium"
          >
            <span class="flex items-center gap-1.5 text-grey-600">
              <Lucideicons.lock class="size-5" aria-hidden="true" />
              {pgettext("registration", "Set a password")}
            </span>
          </.link>
        </div>
        <.log_in_hint />
      </div>
      <.terms_acceptance />
    </div>
    """
  end

  # 01a: the address.
  defp screen(%{screen: :email} = assigns) do
    ~H"""
    <div class="flex flex-col gap-16">
      <.form for={%{}} id="email-form" phx-submit="wyslij-kod" class="flex flex-col gap-3">
        <.onboarding_field
          id="email"
          name="email"
          type="email"
          label={gettext("E-mail")}
          value={@email}
          autocomplete="email"
          invalid={@email_error != nil}
        />
        <div role="alert" class="not-has-[*]:hidden">
          <.notice
            :if={@email_error}
            id="email-notice"
            kind={:error}
            body={@email_error}
            dismiss="zamknij-email"
          />
        </div>
        <.button
          id="send-code"
          variant="special"
          type="submit"
          class="h-9 w-full gap-1.5 text-base/none max-md:h-12"
        >
          <%!-- Both labels stand in the button: phx-disable-with would put the text back without the icon. --%>
          <span class="contents phx-submit-loading:hidden">
            <Lucideicons.mail class="size-5" aria-hidden="true" />
            {pgettext("registration", "Send the code")}
          </span>
          <span class="hidden phx-submit-loading:inline">{pgettext("registration", "Sending...")}</span>
        </.button>
      </.form>
      <.terms />
    </div>
    """
  end

  # 01b: the address and the password, one form for both.
  defp screen(%{screen: :password} = assigns) do
    ~H"""
    <.terms />
    <.form
      for={%{}}
      id="password-form"
      phx-submit="haslo"
      action={@submit_to || "#"}
      method="post"
      phx-trigger-action={@trigger_submit}
      data-submit-once
      class="flex flex-col gap-3"
    >
      <%!-- Tells the controller that a failed login comes back to this screen. --%>
      <input type="hidden" name="strona" value="rejestracja" />
      <div class="flex flex-col gap-4">
        <.onboarding_field
          id="email"
          name="user[email]"
          type="email"
          label={gettext("E-mail")}
          value={@email}
          placeholder="jan@twojafirma.pl"
          autocomplete="email"
          invalid={@email_error != nil or @email_taken?}
        />
        <div role="alert" class="not-has-[*]:hidden">
          <.notice
            :if={@email_error}
            id="email-notice"
            kind={:error}
            body={@email_error}
            dismiss="zamknij-email"
          />
          <.notice
            :if={@email_taken?}
            id="email-taken-notice"
            kind={:error}
            body={email_taken_body(assigns)}
            dismiss="zamknij-email"
          />
        </div>
        <div class="relative">
          <.onboarding_field
            id="password"
            name="user[password]"
            type="password"
            label={gettext("Password")}
            value=""
            placeholder={gettext("Minimum 8 characters")}
            autocomplete="new-password"
            invalid={@password_error != nil}
            input_class="pr-10"
          />
          <.button
            variant="unstyled"
            type="button"
            id="show-password"
            phx-click={JS.toggle_attribute({"type", "password", "text"}, to: "#password")}
            aria-label={pgettext("registration", "Show or hide the password")}
            class="absolute top-[25px] right-0.5 flex size-9 cursor-pointer items-center justify-center rounded-sm text-grey-700 hover:text-grey-900"
          >
            <Lucideicons.eye class="size-4" aria-hidden="true" />
          </.button>
        </div>
        <div role="alert" class="not-has-[*]:hidden">
          <.notice
            :if={@password_error}
            id="password-notice"
            kind={:error}
            body={@password_error}
            dismiss="zamknij-haslo"
          />
        </div>
      </div>
      <.button
        id="create-account"
        variant="special"
        type="submit"
        class="h-9 w-full text-base/none max-md:h-12"
      >
        {gettext("Create account")}
      </.button>
      <p class="text-xs role-secondary">
        {pgettext("registration", "We'll send you an e-mail with a code to confirm the address.")}
      </p>
    </.form>
    """
  end

  # 02: the code.
  defp screen(%{screen: :code} = assigns) do
    ~H"""
    <.code_entry
      email={@email}
      code={@code}
      error={@code_error}
      info={@info}
      dismiss="zamknij-kod"
    />
    <div class="flex flex-col gap-4">
      <p class="text-sm role-secondary">
        {pgettext(
          "registration",
          "The code is valid for 15 minutes. Can't see the email? Check your spam folder."
        )}
      </p>
      <div class="flex flex-col gap-1.5">
        <p class="flex items-center gap-1 text-sm role-secondary">
          {pgettext("registration", "Didn't get the code?")}
          <.button
            id="send-again"
            variant="unstyled"
            type="button"
            phx-click="wyslij-ponownie"
            disabled={@cooldown?}
            class="cursor-pointer rounded-sm text-sm font-medium text-grey-700 hover:underline disabled:cursor-default disabled:text-grey-500 disabled:no-underline max-md:min-h-12"
          >
            {pgettext("registration", "Send a new code")}
          </.button>
        </p>
        <%!-- The way of a new password goes back to its form, the other to the address alone. --%>
        <.change_email navigate={
          if @password_waits?, do: Navigation.password_path(), else: Navigation.email_path()
        } />
      </div>
    </div>
    <%!-- Written out for the screen reader, which does not see the toast's arrival. --%>
    <p :if={@cooldown?} class="sr-only" role="status">
      {pgettext("registration", "You can ask for another code in 30 seconds.")}
    </p>
    """
  end

  defp screen(assigns), do: ~H""

  # "Already have an account? Log in", which leads to the ordinary login page.
  defp log_in_hint(assigns) do
    ~H"""
    <p class="text-sm role-secondary">
      {gettext("Already have an account?")}
      <.link kind="unstyled" navigate={~p"/zaloguj"} class="font-medium text-black underline">
        {gettext("Log in")}
      </.link>
    </p>
    """
  end

  # Said after a password that does not fit; the link goes to the code.
  defp email_taken_body(assigns) do
    parts =
      "registration"
      |> pgettext("This address already has an account, but the password is wrong. %{log_in}",
        log_in: "__LOG_IN__"
      )
      |> String.split(~r/__LOG_IN__/, include_captures: true)

    assigns = assign(assigns, :parts, parts)

    ~H"""
    <span :for={part <- @parts} phx-no-format><.link :if={part == "__LOG_IN__"} kind="unstyled" patch={Navigation.email_path()} class="font-medium underline underline-offset-2 hover:no-underline">{gettext("Log in with a code")}</.link><%= if part != "__LOG_IN__" do %>{part}<% end %></span>
    """
  end
end
