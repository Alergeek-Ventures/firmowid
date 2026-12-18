defmodule FirmowidWeb.Onboarding.Views.TeamLogin do
  @moduledoc """
  The login of a person joining a team (Figma "Zespół – logowanie po kodzie"). The invitation names no
  address, so the person gives the one the code goes to. The code is the sign-in code the app already
  sends (see `FirmowidWeb.Onboarding.Utilities.SignInLink`): it is typed on the screen after the one that
  asks for it, or comes filled in by the button of the email, which works in any browser. Google and
  the password leave through `FirmowidWeb.Onboarding.Controllers.LoginController`. In each case the code
  of the invitation is used up after the login (see `FirmowidWeb.Auth.Controllers.AuthController`),
  never before.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidWeb.Onboarding.Components.CodeEntry
  import FirmowidWeb.Onboarding.Components.Field
  import FirmowidWeb.Onboarding.Components.LoginParts
  import FirmowidWeb.Onboarding.Components.StepPage

  alias AshAuthentication.Info
  alias AshAuthentication.Strategy
  alias Firmowid.Analytics
  alias Firmowid.Core.User
  alias FirmowidWeb.Infrastructure.Utilities.PosthogVisitor
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Utilities.SignInLink
  alias FirmowidWeb.Onboarding.Utilities.TeamInvite

  @email_format ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/

  @impl true
  # The button of the email: the invitation and the address are in its token, the code in the field.
  def mount(%{"token" => token}, _session, socket) do
    case SignInLink.verify(token) do
      {:ok, %{"join_code" => join_code, "email" => email, "code" => otp}} ->
        mount_invite(socket, join_code, email, otp)

      # A code past its time: the visitor asks for another on the screen of the login.
      {:expired, %{"join_code" => join_code}} ->
        {:ok, push_navigate(socket, to: Navigation.team_login_path(join_code))}

      _not_a_team_link ->
        {:ok, push_navigate(socket, to: Navigation.team_path())}
    end
  end

  def mount(params, _session, socket) do
    code = String.trim(params["kod"] || "")
    mount_invite(socket, code, bound_email(params["t"], code), "")
  end

  # The signed binding in the address of the code screen: the address the code went to, so a
  # reload of that screen still knows it (as the draft cookie does for the company flow).
  defp bound_email(token, code) when is_binary(token) do
    case SignInLink.binding(token) do
      {:ok, %{"join_code" => ^code, "email" => email}} -> email
      _none -> ""
    end
  end

  defp bound_email(_token, _code), do: ""

  defp mount_invite(socket, code, email, otp) do
    case TeamInvite.find(code) do
      # A code used up or withdrawn meanwhile: the team screen, given it, says so.
      nil when code != "" ->
        {:ok, push_navigate(socket, to: Navigation.team_path(code))}

      nil ->
        {:ok, push_navigate(socket, to: Navigation.team_path())}

      invite ->
        visitor = PosthogVisitor.from_connect_params(get_connect_params(socket))

        if connected?(socket) and get_connect_params(socket)["_mounts"] == 0 and
             socket.assigns.live_action == :choose,
           do: Analytics.capture_registration_step_viewed(%{step: :team_login}, visitor)

        {:ok,
         assign(socket,
           visitor: visitor,
           focused: true,
           no_padding: true,
           page_title: pgettext("registration", "Log in to Firmowid"),
           code: code,
           invite: invite,
           card: TeamInvite.card(invite),
           email: email,
           otp: otp,
           email_error: nil,
           code_error: nil,
           leave: nil,
           cooldown?: false
         )}
    end
  end

  @impl true
  # The screen of the code needs the address it went to, which only the page that sent it, or the
  # button of the email, knows.
  def handle_params(params, _uri, socket) do
    screen =
      if socket.assigns.live_action == :code_link, do: :sent, else: socket.assigns.live_action

    error = Navigation.code_error(params["blad"])
    socket = if error, do: keep_attempt(socket), else: socket

    if screen == :sent and socket.assigns.email == "" do
      {:noreply, push_navigate(socket, to: Navigation.team_login_path(socket.assigns.code))}
    else
      {:noreply, assign(socket, screen: screen, code_error: error)}
    end
  end

  # A code that was not taken comes back into the cells, with the address it was sent to (the one the
  # binding was signed for), so the screen can be drawn again without the visitor's state.
  defp keep_attempt(socket) do
    flash = socket.assigns.flash
    attempt = flash |> Phoenix.Flash.get(:code_attempt) |> to_string() |> String.upcase()
    email = flash |> Phoenix.Flash.get(:code_email) |> to_string()

    assign(socket,
      otp: attempt |> String.replace(~r/[^A-Z]/, "") |> String.slice(0, 6),
      email: if(socket.assigns.email == "", do: email, else: socket.assigns.email)
    )
  end

  @impl true
  def handle_event("wyslij", %{"email" => email}, socket) do
    email = String.trim(email)

    if Regex.match?(@email_format, email) do
      strategy = Info.strategy!(User, :otp)

      case Strategy.action(strategy, :request, %{"email" => email}, context: %{onboarding_join_code: socket.assigns.code}) do
        :ok ->
          resent? = socket.assigns.screen == :sent
          Analytics.capture_registration_code_sent(%{flow: :team}, socket.assigns.visitor)

          {:noreply,
           socket
           |> assign(email: email, otp: "", email_error: nil)
           |> start_cooldown()
           |> then(
             &if(resent?,
               do: put_flash(&1, :info, pgettext("registration", "We've sent the code again.")),
               else:
                 push_patch(&1,
                   to:
                     Navigation.team_sent_path(
                       socket.assigns.code,
                       nil,
                       SignInLink.team_token(email, socket.assigns.code)
                     )
                 )
             )
           )}

        {:error, _reason} ->
          message =
            pgettext(
              "registration",
              "Too many codes were requested for this address. Try again in a few minutes."
            )

          {:noreply, socket |> assign(email: email, email_error: message) |> put_flash(:error, message)}
      end
    else
      {:noreply,
       assign(socket,
         email: email,
         email_error: pgettext("registration", "This e-mail address looks wrong. Check it for typos.")
       )}
    end
  end

  def handle_event("e-mail", _params, socket),
    do: {:noreply, push_patch(socket, to: Navigation.team_email_path(socket.assigns.code))}

  def handle_event("zamknij-kod", _params, socket), do: {:noreply, assign(socket, :code_error, nil)}

  # Posted from the screen, with the CSRF token: a link cannot mark someone else's session.
  def handle_event("google", _params, socket), do: {:noreply, assign(socket, :leave, ~p"/rejestracja/zespol/google")}

  def handle_event("haslo", _params, socket), do: {:noreply, assign(socket, :leave, ~p"/rejestracja/zespol/haslem")}

  @impl true
  def handle_info(:cooldown_over, socket), do: {:noreply, assign(socket, :cooldown?, false)}

  defp start_cooldown(socket) do
    Process.send_after(self(), :cooldown_over, to_timeout(second: 30))
    assign(socket, :cooldown?, true)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.step_page
      step_id={"step-team-login-#{@screen}"}
      account={:none}
      bars={nil}
      back={
        if(@screen == :choose,
          do: Navigation.team_path(@code),
          else: Navigation.team_login_path(@code)
        )
      }
      back_label={if(@screen != :choose, do: pgettext("registration", "Back to the choice of login"))}
      back_id="team-login-back"
      roomy_back
      still_title
      card={@card}
      drawer={not is_nil(@card.name)}
      stamps?={false}
    >
      <div class="flex flex-col gap-4">
        <h1 class="text-[32px]/9 font-semibold tracking-[-0.6px] text-grey-900 lg:max-w-[404px] lg:text-[42px]/12 lg:tracking-[-1.05px]">
          <%= if @screen == :sent do %>
            {pgettext("registration", "Enter the code from the email.")}
          <% else %>
            {pgettext("registration", "Log in to Firmowid and join %{company}",
              company: @invite.organization_name
            )}
          <% end %>
        </h1>
        <p class="text-base/[22px] text-grey-700">
          <%= if @screen == :sent do %>
            {pgettext(
              "registration",
              "We've sent a code to %{email}. You can also click the \"Log in\" button in the email.",
              email: @email
            )}
          <% else %>
            {pgettext("registration", "After logging in you'll be in the team at once.")}<br />
            {pgettext("registration", "We'll send the code to the address you give.")}
          <% end %>
        </p>
      </div>
      <.terms :if={@screen != :sent} />

      <.form
        :if={@screen == :email}
        for={%{}}
        id="team-email-form"
        phx-submit="wyslij"
        class="flex flex-col gap-3"
      >
        <.onboarding_field
          id="email"
          name="email"
          type="email"
          label={gettext("E-mail")}
          value={@email}
          autocomplete="email"
          error={@email_error}
        />
        <.button
          id="send-link"
          variant="special"
          type="submit"
          class="h-9 w-full gap-1.5 text-base/none max-md:h-12"
        >
          <Lucideicons.mail class="size-5" aria-hidden="true" />
          {pgettext("registration", "Send the code")}
        </.button>
      </.form>

      <div :if={@screen == :sent} class="flex flex-col gap-3">
        <.code_entry
          email={@email}
          binding={SignInLink.team_token(@email, @code)}
          code={@otp}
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
            phx-value-email={@email}
            disabled={@cooldown?}
            class="cursor-pointer rounded-sm font-medium text-grey-900 hover:underline disabled:cursor-default disabled:text-grey-500 disabled:no-underline max-md:min-h-12"
          >
            {pgettext("registration", "Send a new code")}
          </.button>
        </p>
      </div>

      <.form
        for={%{}}
        id="leave-form"
        action={@leave || "#"}
        method="post"
        phx-trigger-action={@leave != nil}
        class="contents"
      >
        <input type="hidden" name="kod" value={@code} />
      </.form>

      <div :if={@screen == :choose} class="flex flex-col gap-3">
        <.choice id="send-link" phx-click="e-mail">
          <Lucideicons.mail class="size-5" aria-hidden="true" />
          {pgettext("registration", "Log in with e-mail")}
        </.choice>
        <.choice id="google" phx-click="google">
          <.google_icon />
          {pgettext("registration", "Log in with Google")}
        </.choice>
        <.choice id="password" phx-click="haslo" muted>
          <Lucideicons.lock class="size-5" aria-hidden="true" />
          {pgettext("registration", "Log in with a password")}
        </.choice>
      </div>
    </.step_page>
    """
  end
end
