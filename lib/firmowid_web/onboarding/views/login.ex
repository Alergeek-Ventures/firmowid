defmodule FirmowidWeb.Onboarding.Views.Login do
  @moduledoc """
  The last steps of the sign-up flow, where the visitor asks to be let in: the choice of how to
  log in (Figma "10 – Wejdź do Firmowida"), the screen where they type the code that is on its way
  ("11 – Wpisz kod z e-maila"), the field for another address, the screen of a code that stopped
  working ("11 – Kod wygasł"), the password of a new account ("10 – Hasło"), the same choice for a
  visitor who logs in in the middle of the steps ("Zaloguj się z nagłówka") and the page that says
  an account exists.

  The code is the sign-in code the app already sends. It is typed on the screen, in the browser that
  holds the draft, and posted to the app's own sign-in together with a signed binding of the draft
  (`FirmowidWeb.Onboarding.Utilities.SignInLink`): the login founds the company of the draft in the
  account (see `FirmowidWeb.Auth.Controllers.AuthController`). The button in the email opens the same
  screen with the code filled in, from any browser: the draft is found by the id the link carries,
  not by the cookie. A button whose code stopped working brings the visitor to the expired screen.

  Google and the password leave the flow through `FirmowidWeb.Onboarding.Controllers.LoginController`,
  which marks the session before the app's own authentication takes over.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidWeb.Onboarding.Components.AccountExists
  import FirmowidWeb.Onboarding.Components.CodeEntry
  import FirmowidWeb.Onboarding.Components.Field
  import FirmowidWeb.Onboarding.Components.LoginParts
  import FirmowidWeb.Onboarding.Components.StepPage
  import Phoenix.Component, except: [link: 1]

  alias AshAuthentication.Info
  alias AshAuthentication.Strategy
  alias Firmowid.Analytics
  alias Firmowid.Core
  alias Firmowid.Core.User
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias FirmowidWeb.Infrastructure.Utilities.PosthogVisitor
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Plugs.ClientAddress
  alias FirmowidWeb.Onboarding.Utilities.AccountCheck
  alias FirmowidWeb.Onboarding.Utilities.CardData
  alias FirmowidWeb.Onboarding.Utilities.SignInLink
  alias Phoenix.LiveView.JS

  @email_format ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/

  # A new code can be asked for this often; the code's own limit (three in ten minutes) stands
  # behind it.
  @cooldown_ms to_timeout(second: 30)

  @impl true
  def mount(%{"token" => token}, session, socket) do
    with {state, %{"draft_id" => draft_id} = payload} when state in [:ok, :expired] <-
           SignInLink.verify(token),
         {:ok, %{} = draft} <- Core.get_onboarding_draft_by_id(draft_id, scope: link_scope()),
         true <- SignInLink.same_address?(payload["email"], draft.email) do
      socket =
        socket
        |> assign(client_ip: session[ClientAddress.session_key()])
        |> assign_page(draft)
        |> assign(from: Navigation.from_step(payload["from"]), code: payload["code"] || "")

      # The button of an email whose code is past its time opens the page that offers a new one.
      if socket.assigns.live_action == :code_link and state == :expired,
        do: {:ok, push_navigate(socket, to: ~p"/rejestracja/link-wygasl/#{token}")},
        else: {:ok, socket}
    else
      # A link that is not ours, or whose draft is gone (used, or kept too long), or that was sent to
      # an address the draft no longer has: the ordinary login.
      _no_draft -> {:ok, push_navigate(socket, to: ~p"/zaloguj")}
    end
  end

  def mount(params, session, socket) do
    draft = socket.assigns.onboarding_draft
    socket = assign(socket, client_ip: session[ClientAddress.session_key()])
    in_steps? = Navigation.from_step(params["z"]) != nil

    cond do
      socket.assigns[:current_user] ->
        {:ok, push_navigate(socket, to: Navigation.path(:plan))}

      # A login in the middle of the steps needs only the draft, wherever it has got; so do the
      # screens it leads to, which carry its step in `z` (a wrong code comes back to the code).
      socket.assigns.live_action == :in_steps and draft ->
        {:ok, assign_page(socket, draft)}

      socket.assigns.live_action in [:sent, :change_email] and in_steps? and draft ->
        {:ok, assign_page(socket, draft)}

      socket.assigns.live_action == :in_steps ->
        {:ok, push_navigate(socket, to: ~p"/zaloguj")}

      true ->
        mount_for_draft(socket, draft, Navigation.guard(draft, :login))
    end
  end

  defp mount_for_draft(socket, draft, :ok), do: {:ok, assign_page(socket, draft)}

  defp mount_for_draft(socket, _draft, {:redirect, path}), do: {:ok, push_navigate(socket, to: path)}

  # Every way to a shown page goes through here, in the mount; the page counts once, on the first
  # connected mount, as the flow's own steps do (see `FirmowidWeb.Onboarding.Views.Flow`).
  defp assign_page(socket, draft) do
    visitor = PosthogVisitor.from_connect_params(get_connect_params(socket))

    if connected?(socket) and get_connect_params(socket)["_mounts"] == 0 do
      case socket.assigns.live_action do
        :choose -> Analytics.capture_registration_step_viewed(%{step: :login}, visitor)
        :in_steps -> Analytics.capture_registration_step_viewed(%{step: :login_in_steps}, visitor)
        :expired -> Analytics.capture_registration_link_expired(%{flow: :company}, visitor)
        _other_screen -> :ok
      end
    end

    assign(socket,
      visitor: visitor,
      # A page of its own, without the app's padding.
      focused: true,
      no_padding: true,
      page_title: pgettext("registration", "Log in to Firmowid"),
      draft: draft,
      card: CardData.from_draft(draft),
      stamped: CardData.stamped(draft),
      email: to_string(draft.email),
      email_error: nil,
      email_registered?: false,
      checked_email: nil,
      password_log_in?: false,
      password_checked_email: nil,
      code: "",
      code_error: nil,
      password_error: nil,
      trigger_submit: false,
      leave: nil,
      from: nil,
      cooldown?: false
    )
  end

  defp link_scope, do: %Scope{actor: %SystemActor{org_id: nil, role: :onboarding_link}, tenant: nil}

  @impl true
  def handle_params(params, _uri, socket) do
    # The button of the email opens the screen of the code, with the code in it.
    screen =
      if socket.assigns.live_action == :code_link, do: :sent, else: socket.assigns.live_action

    # `z` names the step a login in the middle of the steps began on; a link carries it in its token.
    from =
      if socket.assigns.live_action in [:expired, :code_link],
        do: socket.assigns.from,
        else: Navigation.from_step(params["z"])

    cond do
      screen == :in_steps and is_nil(from) ->
        {:noreply, push_navigate(socket, to: Navigation.resume_path(socket.assigns.draft))}

      # An account of an address that is not on the draft has nothing to be set a password for.
      screen == :password and socket.assigns.draft.email in [nil, ""] ->
        {:noreply, push_navigate(socket, to: Navigation.path(:login))}

      true ->
        {password_log_in?, password_checked_email} = password_kind(socket, screen)

        {:noreply,
         socket
         |> assign(
           screen: screen,
           from: from,
           code_error: Navigation.code_error(params["blad"]),
           password_log_in?: password_log_in?,
           password_checked_email: password_checked_email
         )
         |> keep_attempt()
         |> assign_form(screen)}
    end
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

  # Whether the password way is a sign-in or setting a new password: an account that has the
  # draft's address signs in (the existing-account screen is only reached for such an address,
  # and a login in the middle of the steps is always a sign-in); a new address sets a password.
  # The check is asked once per address and mount, as the change-screen check is on its submit.
  defp password_kind(socket, screen) do
    email = to_string(socket.assigns.draft.email)

    cond do
      screen in [:existing_account, :in_steps] ->
        {true, email}

      screen != :choose ->
        {socket.assigns.password_log_in?, socket.assigns.password_checked_email}

      socket.assigns.password_checked_email == email ->
        {socket.assigns.password_log_in?, email}

      true ->
        {AccountCheck.registered?(email, socket.assigns.client_ip), email}
    end
  end

  # The form of the password screen is the app's own registration, as its own page builds it.
  defp assign_form(socket, :password) do
    form =
      User
      |> AshPhoenix.Form.for_create(:register_with_password,
        domain: Core,
        as: "user",
        params: %{"email" => to_string(socket.assigns.draft.email)}
      )
      |> to_form()

    assign(socket, form: form, password_error: nil, trigger_submit: false)
  end

  defp assign_form(socket, _screen), do: socket

  @impl true
  # A draft without an address (the steps ask for it, but a draft may come without) asks for it first.
  def handle_event("wyslij", _params, %{assigns: %{draft: %{email: email}}} = socket) when email in [nil, ""],
    do: {:noreply, push_patch(socket, to: Navigation.change_email_path(socket.assigns.from))}

  def handle_event("wyslij", _params, socket) do
    case deliver(socket) do
      :ok ->
        resent? = socket.assigns.screen == :sent
        Analytics.capture_registration_code_sent(%{flow: :company}, socket.assigns.visitor)

        {:noreply,
         socket
         |> start_cooldown()
         |> then(
           &if(resent?,
             do: put_flash(&1, :info, pgettext("registration", "We've sent the code again.")),
             else: push_patch(&1, to: Navigation.sent_path(socket.assigns.from))
           )
         )}

      {:error, _reason} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           pgettext(
             "registration",
             "Too many codes were requested for this address. Try again in a few minutes."
           )
         )}
    end
  end

  # Another address is taken only on its own screen: the page of an old link must not redirect the link.
  def handle_event("zmien-email", _params, %{assigns: %{screen: screen}} = socket) when screen != :change_email,
    do: {:noreply, socket}

  def handle_event("zmien-email", %{"email" => email}, socket) do
    email = String.trim(email)
    socket = forget_other_check(socket, email)

    cond do
      email == "" ->
        {:noreply,
         assign(socket,
           email: email,
           email_error: pgettext("registration", "Enter your e-mail address.")
         )}

      not Regex.match?(@email_format, email) ->
        {:noreply,
         assign(socket,
           email: email,
           email_error: pgettext("registration", "This e-mail address looks wrong. Check it for typos.")
         )}

      # An address that has an account gets no code from this screen: the visitor logs in instead.
      # The check of the screen may have been left out (over its limit), so it is asked again here.
      true ->
        case AccountCheck.before_save(email, socket.assigns.client_ip) do
          :registered ->
            {:noreply,
             socket
             |> assign(
               draft: Core.update_onboarding_draft!(socket.assigns.draft, %{email: email}),
               email: email,
               checked_email: email,
               email_registered?: true,
               password_log_in?: true,
               password_checked_email: email
             )
             |> push_navigate(to: registered_path(socket.assigns.from))}

          :limited ->
            {:noreply,
             assign(socket,
               email: email,
               email_error: pgettext("registration", "Try again in a moment.")
             )}

          :free ->
            draft = Core.update_onboarding_draft!(socket.assigns.draft, %{email: email})

            handle_event(
              "wyslij",
              %{},
              assign(socket, draft: draft, email: email, email_error: nil)
            )
        end
    end
  end

  # The alert's link: the address it speaks of was checked while typing, so it is saved on the
  # draft and the visitor goes on inside the flow, as the NIP step does on its submit.
  def handle_event("konto-istnieje", _params, %{assigns: %{email_registered?: true, checked_email: email}} = socket) do
    draft = Core.update_onboarding_draft!(socket.assigns.draft, %{email: email})

    {:noreply,
     socket
     |> assign(draft: draft, password_log_in?: true, password_checked_email: email)
     |> push_navigate(to: registered_path(socket.assigns.from))}
  end

  def handle_event("konto-istnieje", _params, socket), do: {:noreply, socket}

  # The address is checked as it is typed, a moment after the last key.
  def handle_event("sprawdz-email", %{"email" => email}, %{assigns: %{screen: :change_email}} = socket) do
    email = String.trim(email)

    if email == socket.assigns.checked_email do
      {:noreply, socket}
    else
      {:noreply,
       assign(socket,
         email: email,
         email_error: nil,
         checked_email: email,
         email_registered?: AccountCheck.registered?(email, socket.assigns.client_ip)
       )}
    end
  end

  def handle_event("sprawdz-email", _params, socket), do: {:noreply, socket}

  # Posted from the screen, with the CSRF token: a link cannot mark someone else's session.
  def handle_event("google", _params, socket) do
    {:noreply, assign(socket, :leave, Navigation.google_path(socket.assigns.from))}
  end

  # The account of the visitor who has one: the app's own password sign-in (at the last step it is
  # posted without `z`, so the callback founds the company). A new address sets its password instead.
  def handle_event("haslo", _params, %{assigns: %{password_log_in?: true}} = socket),
    do: {:noreply, assign(socket, :leave, Navigation.password_sign_in_path(socket.assigns.from))}

  def handle_event("haslo", _params, socket), do: {:noreply, push_navigate(socket, to: Navigation.password_path())}

  def handle_event("zamknij-kod", _params, socket), do: {:noreply, assign(socket, :code_error, nil)}

  # The message about the password goes once they write another.
  def handle_event("zmien-haslo", _params, socket), do: {:noreply, assign(socket, :password_error, nil)}

  def handle_event("zaloz-konto", %{"user" => %{"password" => password}}, socket) do
    form =
      AshPhoenix.Form.validate(socket.assigns.form, %{
        "email" => to_string(socket.assigns.draft.email),
        "password" => password
      })

    {:noreply,
     assign(socket,
       form: form,
       password_error:
         if(form.source.valid?,
           do: nil,
           else: gettext("The password needs at least 8 characters.")
         ),
       trigger_submit: form.source.valid?
     )}
  end

  @impl true
  def handle_info(:cooldown_over, socket), do: {:noreply, assign(socket, :cooldown?, false)}

  defp start_cooldown(socket) do
    Process.send_after(self(), :cooldown_over, @cooldown_ms)
    assign(socket, :cooldown?, true)
  end

  # A submit may outrun the check as typed: the account notice of an earlier address must not
  # stay, nor its link save that address.
  defp forget_other_check(%{assigns: %{checked_email: email}} = socket, email), do: socket

  defp forget_other_check(socket, _email), do: assign(socket, checked_email: nil, email_registered?: false)

  defp registered_path(nil), do: Navigation.existing_account_path()
  defp registered_path(from), do: Navigation.in_steps_path(from)

  # The code is asked for as the sign-in strategy does it, naming the draft for the link.
  defp deliver(socket) do
    draft = socket.assigns.draft
    strategy = Info.strategy!(User, :otp)

    Strategy.action(strategy, :request, %{"email" => to_string(draft.email)},
      context: %{
        onboarding_draft_id: draft.id,
        onboarding_from: Navigation.from_param(socket.assigns.from)
      }
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.step_page
      roomy_back
      still_title
      step_id={"step-login-#{@screen}"}
      bars={if(@from, do: Navigation.bars(@from), else: 5)}
      back={back_path(@screen, @from)}
      back_label={back_label(@screen)}
      back_id="login-back"
      account={:none}
      card={@card}
      stamped={@stamped}
      industry={@draft.industry || :services}
      register
    >
      <.screen screen={@screen} email={to_string(@draft.email)} card={@card} />
      <%!-- Written out for the screen reader, which does not see the toast's arrival. --%>
      <p :if={@cooldown?} class="sr-only" role="status">
        {pgettext("registration", "You can ask for another code in 30 seconds.")}
      </p>

      <.form
        for={%{}}
        id="leave-form"
        action={@leave || "#"}
        method="post"
        phx-trigger-action={@leave != nil}
        class="contents"
      >
      </.form>

      <.form
        :if={@screen == :change_email}
        for={%{}}
        id="email-form"
        phx-change="sprawdz-email"
        phx-submit="zmien-email"
        class="flex flex-col gap-3"
      >
        <div class="flex flex-col">
          <.onboarding_field
            id="email"
            name="email"
            type="email"
            label={gettext("E-mail")}
            value={@email}
            autocomplete="email"
            error={@email_error}
            invalid={@email_registered?}
            phx-debounce="400"
          />
          <.account_exists id="email-account" show={@email_registered?} click="konto-istnieje" />
        </div>
        <.button
          id="send-link"
          variant="special"
          type="submit"
          disabled={@cooldown?}
          class="h-9 w-full gap-1.5 text-base/none max-md:h-12"
        >
          <Lucideicons.mail class="size-5" aria-hidden="true" />
          {pgettext("registration", "Send the code")}
        </.button>
      </.form>

      <.form
        :if={@screen == :password}
        for={@form}
        id="password-form"
        phx-change="zmien-haslo"
        phx-submit="zaloz-konto"
        phx-trigger-action={@trigger_submit}
        action={~p"/rejestracja/zaloz-konto"}
        method="post"
        class="flex flex-col gap-3"
      >
        <input type="hidden" name={@form[:email].name} value={@form[:email].value} />
        <div class="relative">
          <.onboarding_field
            id="password"
            name={@form[:password].name}
            type="password"
            label={gettext("Password")}
            value={@form[:password].value}
            placeholder={gettext("Minimum 8 characters")}
            autocomplete="new-password"
            error={@password_error}
          />
          <.button
            variant="unstyled"
            type="button"
            id="show-password"
            phx-click={JS.toggle_attribute({"type", "password", "text"}, to: "#password")}
            aria-label={pgettext("registration", "Show or hide the password")}
            class="absolute top-[25px] right-1 flex size-9 cursor-pointer items-center justify-center rounded-sm text-grey-700 hover:text-grey-900 max-md:top-[25px]"
          >
            <Lucideicons.eye class="size-4" aria-hidden="true" />
          </.button>
        </div>
        <.button
          id="save-card"
          variant="special"
          type="submit"
          phx-disable-with={pgettext("registration", "Saving the card...")}
          class="h-9 w-full text-base/none max-md:h-12"
        >
          {pgettext("registration", "Save the card and enter")}
        </.button>
        <p class="text-xs/4 text-grey-600">
          {pgettext("registration", "At the end we'll send a code to confirm your e-mail address.")}
        </p>
      </.form>

      <div :if={@screen not in [:change_email, :password, :sent]} class="flex flex-col gap-3">
        <.choice id="send-link" phx-click="wyslij" disabled={@cooldown?}>
          <Lucideicons.mail class="size-5" aria-hidden="true" />
          {send_label(@screen, to_string(@draft.email))}
        </.choice>
        <.choice :if={@screen != :expired} id="google" phx-click="google">
          <.google_icon />
          {pgettext("registration", "Log in with Google")}
        </.choice>
        <.choice
          :if={@screen != :expired}
          id="password"
          phx-click="haslo"
          muted
        >
          <Lucideicons.lock class="size-5" aria-hidden="true" />
          {if(@password_log_in?,
            do: pgettext("registration", "Log in with a password"),
            else: pgettext("registration", "Set a password")
          )}
        </.choice>
      </div>

      <div :if={@screen == :sent} class="flex flex-col gap-3">
        <.code_entry
          email={to_string(@draft.email)}
          binding={SignInLink.token(to_string(@draft.email), @draft.id, Navigation.from_param(@from))}
          code={@code}
          error={@code_error}
          dismiss="zamknij-kod"
        />
        <p class="text-sm/5 text-grey-600">
          {pgettext(
            "registration",
            "The code is valid for 15 minutes. Can't see the email? Check your spam folder."
          )}
        </p>
        <p class="flex items-center gap-1 text-sm/5 text-grey-600">
          {pgettext("registration", "Didn't get the code?")}
          <.button
            id="send-link"
            variant="unstyled"
            type="button"
            phx-click="wyslij"
            disabled={@cooldown?}
            class="cursor-pointer rounded-sm font-medium text-grey-900 hover:underline disabled:cursor-default disabled:text-grey-500 disabled:no-underline max-md:min-h-12"
          >
            {pgettext("registration", "Send a new code")}
          </.button>
        </p>
      </div>
      <.change_email
        :if={@screen not in [:change_email, :password, :in_steps]}
        navigate={Navigation.change_email_path(@from)}
      />
      <%!-- A proposal (not in Figma): the way for someone who only wants their own account. --%>
      <.form
        :if={@screen == :in_steps}
        for={%{}}
        id="plain-login-form"
        action={~p"/rejestracja/logowanie/bez-firmy"}
        method="post"
        class="text-sm/5 text-grey-600"
      >
        {pgettext("registration", "Only want to log in to your account?")}
        <.button
          id="plain-login"
          variant="unstyled"
          type="submit"
          class="inline! cursor-pointer rounded-sm p-0! align-baseline font-medium text-grey-700 underline-offset-4 transition-colors hover:text-grey-900 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black max-md:relative max-md:after:absolute max-md:after:inset-x-0 max-md:after:inset-y-[-14px] max-md:after:content-['']"
        >
          {pgettext("registration", "Log in without adding a company")}
        </.button>
      </.form>
    </.step_page>
    """
  end

  attr :screen, :atom, required: true
  attr :email, :any, required: true
  attr :card, :map, required: true

  defp screen(%{screen: :sent} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4">
      <.title narrow>{pgettext("registration", "Enter the code from the email.")}</.title>
      <p class="text-base/[22px] text-grey-700">
        {pgettext(
          "registration",
          "We've sent a code to %{email}. You can also click the \"Log in\" button in the email.",
          email: @email
        )}
      </p>
    </div>
    """
  end

  defp screen(%{screen: :expired} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4">
      <h1 class="text-[32px]/9 font-semibold tracking-[-0.6px] text-grey-900 lg:text-[42px]/12 lg:tracking-[-1.05px]">
        {pgettext("registration", "This code has already expired.")}
      </h1>
      <p class="text-base/[22px] text-grey-700">
        {pgettext(
          "registration",
          "The code and the button in the email work for 15 minutes. Send a new one - your card is waiting."
        )}
      </p>
    </div>
    <.terms />
    """
  end

  defp screen(%{screen: :change_email} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4">
      <.title narrow>{pgettext("registration", "Log in to Firmowid")}</.title>
      <p class="text-base/[22px] text-grey-700">
        {pgettext("registration", "Enter the address we should send the login code to.")}
      </p>
    </div>
    <.terms />
    """
  end

  defp screen(%{screen: :in_steps} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4">
      <.title narrow>{pgettext("registration", "Log in to Firmowid")}</.title>
      <p class="text-base/[22px] text-grey-700">
        {pgettext(
          "registration",
          "We'll add the data you entered to your account as a new company. Then you'll finish the remaining steps."
        )}
      </p>
    </div>
    <.terms kind={:log_in} />
    """
  end

  defp screen(%{screen: :password} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4">
      <.title>{pgettext("registration", "Set a password")}</.title>
      <p class="text-base/[22px] text-grey-700">
        {pgettext("registration", "The %{company} card will be saved in the account",
          company: @card.name
        )}
        <strong class="font-medium text-grey-900">{@email}</strong>.
      </p>
    </div>
    <.terms />
    """
  end

  defp screen(%{screen: :existing_account} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4">
      <.title>{pgettext("registration", "This account already exists.")}</.title>
      <p class="text-base/[22px] text-grey-700">
        {pgettext("registration", "There is an account for")}
        <strong class="font-medium text-grey-900">{@email}</strong>.<br />
        {pgettext(
          "registration",
          "Log in with a code, with a password or with Google - your card will be saved in it."
        )}
      </p>
    </div>
    """
  end

  defp screen(assigns) do
    ~H"""
    <div class="flex flex-col gap-4">
      <.title narrow>{pgettext("registration", "Log in to Firmowid")}</.title>
      <p class="text-base/[22px] text-grey-700">
        {pgettext("registration", "All set. Now choose how you want to log in.")}
      </p>
    </div>
    <.terms />
    """
  end

  # The heading of a screen. The title of the login choices stands on two lines on a desktop, as designed.
  attr :narrow, :boolean, default: false
  slot :inner_block, required: true

  defp title(assigns) do
    ~H"""
    <h1 class={[
      "text-[32px]/9 font-semibold tracking-[-0.6px] text-grey-900 lg:text-[42px]/12 lg:tracking-[-1.05px]",
      @narrow && "lg:max-w-72"
    ]}>
      {render_slot(@inner_block)}
    </h1>
    """
  end

  defp back_path(:expired, _from), do: Navigation.path(:login)
  defp back_path(:choose, _from), do: Navigation.previous_path(:login)
  defp back_path(:in_steps, from), do: Navigation.path(from)

  defp back_path(screen, from) when screen in [:sent, :change_email] and not is_nil(from),
    do: Navigation.in_steps_path(from)

  defp back_path(_screen, _from), do: Navigation.path(:login)

  defp back_label(screen) when screen in [:sent, :change_email, :password, :existing_account, :expired],
    do: pgettext("registration", "Back to the choice of login")

  defp back_label(_screen), do: nil

  defp send_label(:in_steps, _email), do: pgettext("registration", "Log in with e-mail")

  defp send_label(:expired, email), do: pgettext("registration", "Send a new code to %{email}", email: email)

  defp send_label(_screen, email), do: pgettext("registration", "Send a code to %{email}", email: email)
end
