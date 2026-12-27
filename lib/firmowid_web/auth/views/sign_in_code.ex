defmodule FirmowidWeb.Auth.Views.SignInCode do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidWeb.Auth.Components.AuthPage
  import FirmowidWeb.DesignSystem.Components.CoreComponents

  alias Firmowid.Core.IdentityProvider
  alias Firmowid.Core.User
  alias FirmowidWeb.Auth.Plugs.PendingIdentity
  alias FirmowidWeb.Auth.Utilities.PendingAuthorization

  # The address the code was sent to; the sign-in callback puts it in the session after sending.
  @session_key "sign_in_code_email"

  @doc "The session key holding the address a sign-in code was sent to."
  @spec session_key() :: String.t()
  def session_key, do: @session_key

  @doc "What a visitor whose provider does not vouch for their address reads above the code."
  @spec prove_address(IdentityProvider.t(), String.t()) :: String.t()
  def prove_address(provider, email) do
    gettext(
      "We sent a code to %{email} to check that this address is yours. Next time %{provider} alone will be enough.",
      email: email,
      provider: IdentityProvider.name(provider)
    )
  end

  def render(assigns) do
    ~H"""
    <.auth_page
      connecting_client={@connecting_client}
      back={~p"/zaloguj"}
      steady
      title={gettext("Enter the code from the email")}
      lead={
        if(@pending_provider,
          do: prove_address(@pending_provider, @email),
          else:
            gettext("We sent a sign-in code to %{email}. It is valid for 15 minutes.", email: @email)
        )
      }
    >
      <.simple_form
        for={@form}
        id="sign_in_code_form"
        action={~p"/auth/user/otp/sign_in"}
        phx-update="ignore"
        method="post"
        data-submit-once
      >
        <input type="hidden" name={@form[:email].name} value={@email} />
        <.code_input field={@form[:otp]} />
        <:actions>
          <.button variant="special" phx-disable-with={gettext("Signing in...")} class="w-full">
            {gettext("Log in")}
          </.button>
        </:actions>
      </.simple_form>

      <%!-- The code goes out whether or not the address has an account, so the page cannot say which: it says what the code does without one. --%>
      <p id="sign-in-code-new-account" class="mt-6 text-center text-sm text-grey-600">
        {gettext(
          "No account for this address yet? The code creates one, and then you set up your company."
        )}
      </p>

      <form
        id="new_sign_in_code_form"
        action={~p"/auth/user/otp/request"}
        method="post"
        class="mt-6 text-center text-sm"
      >
        <input type="hidden" name="_csrf_token" value={Phoenix.Controller.get_csrf_token()} />
        <input type="hidden" name={@form[:email].name} value={@email} />
        <input type="hidden" name="ponownie" value="1" />
        <.button variant="link">{gettext("Send a new code")}</.button>
      </form>
    </.auth_page>
    """
  end

  attr :field, Phoenix.HTML.FormField, required: true

  # Six cells over one real input, which still takes typing, pasting and the browser's
  # one-time-code autofill. The cells show its value: the hook fills them after each keystroke.
  # Without the hook the input shows its own text over them.
  defp code_input(assigns) do
    assigns =
      assign(assigns, :code_length, AshAuthentication.Info.strategy!(User, :otp).otp_length)

    ~H"""
    <div>
      <.label for={@field.id} class="sr-only">{gettext("Code")}</.label>
      <div id="sign_in_code_cells" phx-hook=".SignInCodeInput" class="group relative">
        <div aria-hidden="true" class="grid grid-cols-6 gap-2">
          <span
            :for={index <- 0..(@code_length - 1)}
            data-cell
            class="flex aspect-square items-center justify-center rounded-lg border border-grey-200 bg-white text-2xl font-semibold text-grey-900 data-active:border-grey-900 data-active:ring-1 data-active:ring-grey-900"
          ></span>
        </div>
        <%!-- No maxlength: the browser would cut a pasted code with a space in it before the hook drops it. --%>
        <input
          id={@field.id}
          name={@field.name}
          type="text"
          autocomplete="one-time-code"
          autocapitalize="characters"
          spellcheck="false"
          pattern={"[A-Za-z]{#{@code_length}}"}
          required
          class="absolute inset-0 w-full rounded-lg border-0 bg-transparent px-3 text-2xl tracking-[1.2em] text-grey-900 group-data-enhanced:text-transparent group-data-enhanced:caret-transparent group-data-enhanced:selection:bg-transparent focus:ring-0"
        />
      </div>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".SignInCodeInput">
        export default {
          mounted() {
            this.input = this.el.querySelector("input");
            this.cells = [...this.el.querySelectorAll("[data-cell]")];
            this.length = this.cells.length;
            this.el.dataset.enhanced = "";

            this.input.addEventListener("input", () => {
              // Codes are letters only and compared without case.
              const value = this.input.value.toUpperCase().replace(/[^A-Z]/g, "").slice(0, this.length);
              if (value !== this.input.value) this.input.value = value;
              this.render();
              // Sent once when the code is complete; a key typed past its end changes nothing.
              if (value.length === this.length && value !== this.code) this.input.form.requestSubmit();
              this.code = value;
            });
            // Typing always continues at the end, like in the cells.
            const toEnd = () => this.input.setSelectionRange(this.input.value.length, this.input.value.length);
            this.input.addEventListener("focus", () => { toEnd(); this.render(); });
            this.input.addEventListener("click", toEnd);
            this.input.addEventListener("blur", () => this.render());
            this.render();
          },
          render() {
            const value = this.input.value;
            const focused = document.activeElement === this.input;
            const active = Math.min(value.length, this.length - 1);

            this.cells.forEach((cell, index) => {
              cell.textContent = value[index] ?? "";
              cell.toggleAttribute("data-active", focused && index === active);
            });
          },
        };
      </script>
    </div>
    """
  end

  def mount(_params, session, socket) do
    case session[@session_key] do
      email when is_binary(email) -> {:ok, assign_page(socket, session, email)}
      _no_address -> {:ok, redirect(socket, to: ~p"/zaloguj")}
    end
  end

  defp assign_page(socket, session, email) do
    socket
    |> assign(:email, email)
    |> assign(:pending_provider, PendingIdentity.provider(session, email))
    |> assign(:form, to_form(%{"email" => email}, as: "user"))
    |> assign(:connecting_client, PendingAuthorization.client(session))
    |> assign(no_padding: true)
    |> assign(:page_title, gettext("Log in with a code"))
  end
end
