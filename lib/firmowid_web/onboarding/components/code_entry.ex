defmodule FirmowidWeb.Onboarding.Components.CodeEntry do
  @moduledoc """
  The field for the sign-in code of the sign-up flow (Figma "02 – Wpisz kod"). It is the old code
  screen's field (`FirmowidWeb.Auth.Views.SignInCode`): six cells over one real input, which still
  takes typing, pasting and the browser's one-time-code autofill. The form posts to the sign-in the
  app already has; a code that does not work comes back to the screen that asked for it.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidWeb.DesignSystem.Components.Notice

  alias AshAuthentication.Info
  alias Firmowid.Core.User
  alias FirmowidWeb.Onboarding.Utilities.CodeRequest
  alias Phoenix.LiveView.JS
  alias Phoenix.LiveView.Rendered

  @doc "The code form: the cells, the notice about a wrong code and the button that logs in."
  @spec code_entry(map()) :: Rendered.t()
  attr :id, :string, default: "code-form"
  attr :email, :string, required: true
  attr :code, :string, default: "", doc: "the code of an attempt that failed, to be corrected"
  attr :error, :atom, default: nil, values: [nil, :wrong, :limit, :requests]

  attr :info, :string,
    default: nil,
    doc: "a message that is not an error, such as that a new code was sent"

  attr :dismiss, :string, default: nil, doc: "the event that closes the notice"

  def code_entry(assigns) do
    assigns = assign(assigns, :length, Info.strategy!(User, :otp).otp_length)

    ~H"""
    <.form
      for={%{}}
      id={@id}
      action={~p"/auth/user/otp/sign_in"}
      method="post"
      data-submit-once
      class="flex flex-col gap-6"
    >
      <input type="hidden" name="user[email]" value={@email} />
      <%!-- Tells the controller that a code that does not work comes back to the sign-up screen. --%>
      <input type="hidden" name="strona" value="rejestracja" />
      <%!-- The cells are the hook's: a patch of the page leaves them as the visitor typed them. The button
      is its too: once on the page, whether it is disabled is the hook's to say. --%>
      <div
        id={"#{@id}-cells"}
        phx-hook=".OnboardingCodeInput"
        phx-update="ignore"
        data-error={@error != nil}
        class="group relative"
      >
        <label for={"#{@id}-input"} class="sr-only">{pgettext("registration", "Code")}</label>
        <div aria-hidden="true" class="grid grid-cols-6 gap-2">
          <span
            :for={index <- 0..(@length - 1)}
            data-cell
            class="flex h-14 items-center justify-center rounded border border-grey-200 bg-white text-[24px] font-medium text-grey-900 group-data-error:border-brick-600 data-active:border-grey-700"
          >
            {String.at(@code, index)}
          </span>
        </div>
        <%!-- No maxlength: the browser would cut a pasted code with a space in it before the hook drops it. --%>
        <input
          id={"#{@id}-input"}
          name="user[otp]"
          value={@code}
          type="text"
          autocomplete="one-time-code"
          autocapitalize="characters"
          spellcheck="false"
          pattern={"[A-Za-z]{#{@length}}"}
          required
          class="absolute inset-0 w-full rounded border-0 bg-transparent px-3 text-[24px] font-medium tracking-[1.2em] text-grey-900 focus:ring-0 focus:outline-none data-enhanced:text-transparent data-enhanced:caret-transparent data-enhanced:selection:bg-transparent"
        />
      </div>
      <div role="status" class="not-has-[*]:hidden">
        <.notice
          :if={@error}
          id="code-notice"
          kind={:error}
          body={error_text(@error)}
          dismiss={@dismiss}
        />
        <.notice
          :if={@info && is_nil(@error)}
          id="code-notice"
          kind={:info}
          on_white
          body={@info}
          dismiss={@dismiss}
        />
      </div>
      <.button
        id="code-submit"
        variant="special"
        type="submit"
        disabled={String.length(@code) < @length}
        phx-mounted={JS.ignore_attributes(["disabled"])}
        phx-disable-with={pgettext("registration", "Logging in...")}
        class="h-9 w-full text-base/none max-md:h-12"
      >
        {pgettext("registration", "Log in")}
      </.button>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".OnboardingCodeInput">
        export default {
          mounted() {
            this.input = this.el.querySelector("input");
            this.cells = [...this.el.querySelectorAll("[data-cell]")];
            this.length = this.cells.length;
            this.button = this.el.closest("form").querySelector("[type=submit]");
            // On the input, which a patch leaves alone: of the ignored element itself it still syncs the
            // data attributes, and would drop this one.
            this.input.dataset.enhanced = "";

            this.input.addEventListener("input", () => {
              // Codes are letters only and compared without case.
              const value = this.input.value.toUpperCase().replace(/[^A-Z]/g, "").slice(0, this.length);
              if (value !== this.input.value) this.input.value = value;
              // A wrong code is told once; a new one is not wrong yet.
              delete this.el.dataset.error;
              this.render();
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
            if (this.button) this.button.disabled = value.length < this.length;
          },
        };
      </script>
    </.form>
    """
  end

  defp error_text(:requests), do: CodeRequest.too_many_codes()

  defp error_text(:limit), do: pgettext("registration", "Too many attempts. Try again in a few minutes.")

  defp error_text(:wrong), do: pgettext("registration", "This code is wrong or has expired. Check it or send a new one.")
end
