defmodule FirmowidWeb.Auth.Components.AuthPage do
  @moduledoc """
  The shared frame of the sign-in and sign-up pages: the logo and the form on the
  left, the benefits on a black panel on the right, so both pages look like one
  product.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.ClientLogo, only: [connection_logos: 1]
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Auth.Utilities.Navigation
  alias Phoenix.HTML.Form
  alias Phoenix.LiveView.Rendered

  @doc "Renders the split page with its title above the form."
  @spec auth_page(map()) :: Rendered.t()
  attr :title, :string, required: true

  attr :lead, :string,
    default: nil,
    doc: "a sentence under the title, such as what the account is for"

  attr :connecting_client, :map,
    default: nil,
    doc: "the AI client the account is for, whose logo stands above the title"

  attr :panel, :atom,
    default: :benefits,
    values: [:benefits, :plain],
    doc: "what the black panel shows: the benefits of a new account, or the figurine alone"

  attr :back, :string,
    default: nil,
    doc: "where the way back to the choice of how to log in leads; it stands above the title"

  attr :size, :atom,
    default: :headline,
    values: [:headline, :large],
    doc:
      "the title: the Headline (27px, the log-in and sign-up pages) or, on the screens of the sign-up flow's account step, the Page title (`page-title`) with the sentence under it set larger"

  attr :back_patch, :boolean,
    default: false,
    doc: "the way back patches the LiveView that holds the screens instead of opening another one"

  attr :steady, :boolean,
    default: false,
    doc:
      "the login screens: the title stands at the same height on every one of them (the place of the way back is kept even when it is not shown, and the content starts at a fixed height instead of in the middle), and what is under it fades out and in with each screen"

  attr :back_hidden, :boolean,
    default: false,
    doc:
      "whether the way back is invisible (its place kept) until a script reveals it (the choice page's own e-mail form)"

  slot :inner_block, required: true

  def auth_page(assigns) do
    ~H"""
    <%!-- The wordmark is set in Lexend, which the app layout does not preload; hint it
    here so the browser fetches it together with the page instead of late. --%>
    <link
      rel="preload"
      as="font"
      type="font/woff2"
      href={~p"/fonts/lexend-latin.woff2"}
      crossorigin
    />
    <%!-- Wide enough for the two 720px halves of the design; below that the panel moves under the form. --%>
    <%!-- The cookie banner lies over the empty background under the form. The room kept for it hangs
    below the form as overflow (its `after`), so it never moves the form, and the page grows only when
    the banner would cover it. The black panel's shadow paints that extra strip. --%>
    <div class="flex min-h-screen w-full flex-col overflow-x-clip bg-white lg:flex-row">
      <section class={
        [
          "flex w-full flex-col p-6 sm:px-12 sm:py-10 lg:w-1/2",
          # Without the panel below lg the form column has to reach the bottom itself.
          @panel == :plain && "max-lg:flex-1"
        ]
      }>
        <div class="flex h-[30px] items-center font-logo text-[24px] leading-none font-extrabold text-black">
          Firmowid
        </div>
        <div class={
          [
            "flex flex-1 flex-col items-center",
            if(@steady,
              # The block of the choice screen (the way back's place, the title, the three buttons, the
              # consent and the sign-up link: 335px) stands in the middle of the window like the black
              # panel's text, but never closer to the logo than the sign-up flow keeps its title (75px);
              # every login screen uses this same distance, so the title does not move between them.
              do: "py-10 lg:pt-[max(75px,calc((100svh-335px)/2-70px))] lg:pb-0",
              else: "justify-center py-10 lg:py-0"
            )
          ]
        }>
          <%!-- The hook is named in full: ".AuthSteps" is only expanded in a plain attribute. --%>
          <div
            id={@steady && "auth-steps"}
            phx-hook={@steady && "FirmowidWeb.Auth.Components.AuthPage.AuthSteps"}
            class="relative w-full max-w-[400px] after:pointer-events-none after:absolute after:top-full after:left-0 after:h-(--cookie-banner-h) after:w-px"
          >
            <script :if={@steady} :type={Phoenix.LiveView.ColocatedHook} name=".AuthSteps">
              // The title stays where it is: only what is under it leaves with a short fade and comes in
              // with the next screen (CSS), while its height runs from the old one to the new one.
              export default {
                mounted() {
                  const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
                  const content = this.el.querySelector("[data-auth-content]");
                  const from = window.__authStepHeight;
                  window.__authStepHeight = null;

                  if (!reduced && from && content && content.offsetHeight !== from) {
                    content.style.overflow = "clip";
                    content
                      .animate([{ height: from + "px" }, { height: content.offsetHeight + "px" }], {
                        duration: 200,
                        easing: "ease-out"
                      })
                      .finished.then(() => (content.style.overflow = ""), () => {});
                  }

                  // Leaving: the content fades out first, then the click goes through again. LiveView
                  // links announce themselves with a cancelable event, other links are held at the click.
                  let clicked = null;
                  let leaving = false;
                  const leave = (link) => {
                    leaving = true;
                    window.__authStepHeight = content.offsetHeight;
                    content.animate([{ opacity: 1 }, { opacity: 0 }], {
                      duration: 100,
                      easing: "ease-out",
                      fill: "forwards"
                    });
                    setTimeout(() => link.click(), 100);
                  };

                  this.onClick = (event) => {
                    const link = event.target.closest("[data-auth-step]");
                    if (!link || leaving || reduced || !content) return;
                    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;

                    if (link.hasAttribute("data-phx-link")) {
                      clicked = { link, at: event.timeStamp };
                    } else {
                      event.preventDefault();
                      leave(link);
                    }
                  };
                  this.onBeforeNavigate = (event) => {
                    if (leaving || !clicked || event.timeStamp - clicked.at > 100) return;
                    event.preventDefault();
                    leave(clicked.link);
                  };
                  this.el.addEventListener("click", this.onClick, true);
                  window.addEventListener("phx:before-navigate", this.onBeforeNavigate);
                },
                destroyed() {
                  window.removeEventListener("phx:before-navigate", this.onBeforeNavigate);
                }
              }
            </script>
            <%!-- Chevron and text, 16px above the title, as on the sign-up flow's login screens. --%>
            <.link
              :if={@back && @back_patch}
              id="login-back"
              kind="unstyled"
              patch={@back}
              class={[
                "group flex w-fit items-center gap-1 rounded text-sm/[1.125rem] font-medium text-grey-700 transition-colors hover:text-grey-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black max-lg:relative max-lg:after:absolute max-lg:after:-inset-x-2 max-lg:after:-inset-y-4 max-lg:after:content-['']",
                @size == :large && "mt-2 mb-6",
                @size != :large && "mb-4"
              ]}
            >
              <Lucideicons.chevron_left class="size-4" aria-hidden="true" />
              <span>{pgettext("registration", "Back to the choice of login")}</span>
            </.link>
            <.link
              :if={@back && !@back_patch}
              id="login-back"
              kind="unstyled"
              navigate={@back}
              data-auth-step
              class={[
                "group mb-4 flex w-fit items-center gap-1 rounded text-sm/[1.125rem] font-medium text-grey-700 transition-colors hover:text-grey-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black max-lg:relative max-lg:after:absolute max-lg:after:-inset-x-2 max-lg:after:-inset-y-4 max-lg:after:content-['']",
                @back_hidden && "invisible"
              ]}
            >
              <Lucideicons.chevron_left class="size-4" aria-hidden="true" />
              <span>{pgettext("registration", "Back to the choice of login")}</span>
            </.link>
            <div :if={@steady and !@back} class="mb-4 h-[18px]" aria-hidden="true"></div>
            <.connection_logos :if={@connecting_client} app={@connecting_client.app} class="mb-6" />
            <div class={[
              "flex flex-col",
              @size == :large && "gap-4",
              @size != :large && "gap-2"
            ]}>
              <h1 class={[
                @size == :large &&
                  "page-title",
                @size != :large && "text-2xl/tight font-semibold text-black"
              ]}>
                {@title}
              </h1>
              <p
                :if={@lead}
                class={[
                  @size == :large && "text-base/[22px] text-grey-700",
                  @size != :large && "max-w-[283px] text-sm/normal text-grey-600"
                ]}
              >
                {@lead}
              </p>
            </div>
            <div
              data-auth-content
              class={[
                "mt-6 flex flex-col gap-6",
                @steady && "motion-safe:animate-auth-step-in motion-reduce:animate-fade-in"
              ]}
            >
              {render_slot(@inner_block)}
            </div>
          </div>
        </div>
      </section>

      <%!-- The plain panel carries only the drawing, which phones and tablets do not show, so
      it would leave an empty black band under the form there. --%>
      <aside class={
        [
          # Below lg it is the last block of the column, so it fills what is left of the window.
          "relative flex w-full flex-col justify-center gap-10 overflow-clip bg-black px-6 py-10 text-white max-lg:flex-1 sm:px-12 lg:w-1/2 lg:px-12 lg:py-16 lg:shadow-[0_var(--cookie-banner-h,0px)_0_0_var(--color-black)] xl:px-20",
          @panel == :plain && "max-lg:hidden"
        ]
      }>
        <%!-- The design breaks the heading after "really"; the width holds that break
        while narrower screens wrap on their own. --%>
        <p :if={@panel == :benefits} class="text-2xl/tight font-semibold lg:max-w-[440px]">
          {gettext("See which projects really pay for themselves")}
        </p>
        <ul :if={@panel == :benefits} class="flex flex-col gap-3">
          <li class="flex items-start gap-3">
            <Lucideicons.circle_check_big class="size-5 shrink-0" aria-hidden="true" />
            <span class="text-base/[1.4] text-grey-200 sm:text-lg/[1.4]">
              {gettext("KSeF invoices download themselves")}
            </span>
          </li>
          <li class="flex items-start gap-3">
            <Lucideicons.circle_check_big class="size-5 shrink-0" aria-hidden="true" />
            <span class="text-base/[1.4] text-grey-200 sm:text-lg/[1.4]">
              {gettext("A bank transfer attaches itself to the invoice")}
            </span>
          </li>
          <li class="flex items-start gap-3">
            <Lucideicons.circle_check_big class="size-5 shrink-0" aria-hidden="true" />
            <span class="text-base/[1.4] text-grey-200 sm:text-lg/[1.4]">
              {gettext("It learns from your decisions - you confirm a counterparty's category once")}
            </span>
          </li>
          <li class="flex items-start gap-3">
            <Lucideicons.circle_check_big class="size-5 shrink-0" aria-hidden="true" />
            <span class="text-base/[1.4] text-grey-200 sm:text-lg/[1.4]">
              {gettext("Works in ChatGPT and Claude")}
            </span>
          </li>
        </ul>
        <%!-- Figma crops the drawing to its frame: a touch taller than the frame, shifted up.
        Beside the benefits, in a window lower than the design's 900px, it first moves down and then
        shrinks, so it stays under the text, whose lower half takes about 135px from the middle. --%>
        <div class={[
          "pointer-events-none absolute right-[58px] hidden aspect-[183/248.24] overflow-hidden lg:block",
          if(@panel == :benefits,
            do: "bottom-[clamp(24px,calc(50vh-383px),67px)] h-[min(248.24px,calc(50vh-159px))]",
            else: "bottom-[67px] h-[248.24px]"
          )
        ]}>
          <img
            src={~p"/images/figurine.png"}
            alt=""
            class="absolute top-[-4.44%] left-0 h-[104.27%] w-full"
          />
        </div>
      </aside>
    </div>
    """
  end

  @doc "Renders the button that signs in or up with Google."
  @spec google_button(map()) :: Rendered.t()
  attr :label, :string, required: true

  attr :page, :atom,
    values: [:registration, :login],
    required: true,
    doc: "the page the button is on, sent with the attempt so both are counted apart"

  attr :action, :string,
    default: nil,
    doc: "where the form posts instead, for a page that counts the attempt and keeps its own mark"

  attr :class, :any,
    default: nil,
    doc: "the space above it, which depends on what stands there"

  def google_button(assigns) do
    ~H"""
    <.form
      for={%{}}
      action={@action || Navigation.google_auth_path(@page)}
      method="post"
      class={@class}
    >
      <.button variant="outline" class="w-full gap-1.5 bg-white text-base/none font-medium">
        <svg class="size-5" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg" aria-hidden="true">
          <path
            d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z"
            fill="#4285F4"
          />
          <path
            d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z"
            fill="#34A853"
          />
          <path
            d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z"
            fill="#FBBC05"
          />
          <path
            d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z"
            fill="#EA4335"
          />
        </svg>
        {@label}
      </.button>
    </.form>
    """
  end

  @doc "Renders the rule with the words that separate Google from the e-mail form."
  @spec auth_divider(map()) :: Rendered.t()
  def auth_divider(assigns) do
    ~H"""
    <div class="flex items-center gap-3">
      <span class="h-px flex-1 bg-grey-200"></span>
      <span class="text-sm/normal text-grey-600">{gettext("or by email")}</span>
      <span class="h-px flex-1 bg-grey-200"></span>
    </div>
    """
  end

  @doc "Renders a labelled field with the design's input styling and its validation errors."
  @spec auth_field(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :name, :any, required: true
  attr :value, :any, default: nil
  attr :type, :string, default: "text", values: ~w(email password text)
  attr :label, :string, required: true
  attr :placeholder, :string, default: nil
  attr :errors, :list, default: []
  attr :required, :boolean, default: false
  attr :autocomplete, :string, default: nil

  def auth_field(assigns) do
    ~H"""
    <div>
      <label for={@id} class="mb-1.5 block text-sm/[1.35] font-normal text-grey-700">{@label}</label>
      <div
        id={"password-field-#{@id}"}
        class="relative"
        phx-hook={@type == "password" && "PasswordVisibility"}
        data-label-show={gettext("Show password")}
        data-label-hide={gettext("Hide password")}
      >
        <input
          type={@type}
          name={@name}
          id={@id}
          value={Form.normalize_value(@type, @value)}
          placeholder={@placeholder}
          required={@required}
          autocomplete={@autocomplete}
          aria-invalid={to_string(@errors != [])}
          class={
            [
              "h-[34px] w-full rounded-sm border border-grey-200 bg-white py-1.5 pl-3 text-base/[1.35] text-grey-900 placeholder:text-grey-500 focus:border-grey-700 focus:ring-0 aria-invalid:border-brick-700",
              # The eye button sits 12px from the edge; keep the text before it.
              @type == "password" && "pr-10",
              @type != "password" && "pr-3"
            ]
          }
        />
        <.button
          :if={@type == "password"}
          variant="unstyled"
          type="button"
          data-password-toggle
          aria-label={gettext("Show password")}
          class="absolute inset-y-0 right-3 flex cursor-pointer items-center text-grey-700 transition-colors hover:text-black focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-(--focus-ring)"
        >
          <%!-- The design's 16px eye (16px frame, 1.33px stroke) and the same eye crossed out. --%>
          <svg
            class="size-4"
            viewBox="0 0 16 16"
            fill="none"
            stroke="currentColor"
            stroke-width="1.33333"
            stroke-linecap="round"
            stroke-linejoin="round"
            aria-hidden="true"
            data-eye-open
          >
            <path d="M1.375 8.23159C1.31944 8.08191 1.31944 7.91727 1.375 7.76759C1.91614 6.45549 2.83468 5.33362 4.01418 4.54419C5.19369 3.75476 6.58103 3.33333 8.00034 3.33333C9.41964 3.33333 10.807 3.75476 11.9865 4.54419C13.166 5.33362 14.0845 6.45549 14.6257 7.76759C14.6812 7.91727 14.6812 8.08191 14.6257 8.23159C14.0845 9.54369 13.166 10.6656 11.9865 11.455C10.807 12.2444 9.41964 12.6658 8.00034 12.6658C6.58103 12.6658 5.19369 12.2444 4.01418 11.455C2.83468 10.6656 1.91614 9.54369 1.375 8.23159Z" />
            <path d="M10.0003 7.99935C10.0003 9.10392 9.1049 9.99935 8.00033 9.99935C6.89576 9.99935 6.00033 9.10392 6.00033 7.99935C6.00033 6.89478 6.89576 5.99935 8.00033 5.99935C9.1049 5.99935 10.0003 6.89478 10.0003 7.99935Z" />
          </svg>
          <svg
            class="hidden size-4"
            viewBox="0 0 16 16"
            fill="none"
            stroke="currentColor"
            stroke-width="1.33333"
            stroke-linecap="round"
            stroke-linejoin="round"
            aria-hidden="true"
            data-eye-off
          >
            <path d="M1.375 8.23159C1.31944 8.08191 1.31944 7.91727 1.375 7.76759C1.91614 6.45549 2.83468 5.33362 4.01418 4.54419C5.19369 3.75476 6.58103 3.33333 8.00034 3.33333C9.41964 3.33333 10.807 3.75476 11.9865 4.54419C13.166 5.33362 14.0845 6.45549 14.6257 7.76759C14.6812 7.91727 14.6812 8.08191 14.6257 8.23159C14.0845 9.54369 13.166 10.6656 11.9865 11.455C10.807 12.2444 9.41964 12.6658 8.00034 12.6658C6.58103 12.6658 5.19369 12.2444 4.01418 11.455C2.83468 10.6656 1.91614 9.54369 1.375 8.23159Z" />
            <path d="M2.66667 13.3333 13.33333 2.66667" />
          </svg>
        </.button>
      </div>
      <p :for={message <- @errors} class="mt-1.5 text-sm/normal text-brick-600">{message}</p>
    </div>
    """
  end

  @doc """
  Renders the sentence that creating an account (or, with `kind: :log_in`, logging in) accepts the
  Terms of Service and the Privacy Policy. Its links open in a new tab, so what the person typed stays.
  """
  @spec terms_acceptance(map()) :: Rendered.t()
  attr :class, :any,
    default: nil,
    doc: "the margins around it, which depend on what it stands between"

  attr :kind, :atom,
    default: :account,
    values: [:account, :log_in],
    doc: "whether the person creates an account or only logs in"

  slot :inner_block, doc: "a sentence before the acceptance, in the same paragraph"

  def terms_acceptance(assigns) do
    # The link labels are separate messages, inflected to fit the sentence.
    parts =
      assigns.kind
      |> terms_sentence()
      |> String.split(~r/__TERMS__|__PRIVACY_POLICY__/, include_captures: true)

    assigns = assign(assigns, :parts, parts)

    ~H"""
    <p class={["text-sm/normal text-grey-600", @class]}>
      {render_slot(@inner_block)}
      <.terms_part :for={part <- @parts} part={part} />
    </p>
    """
  end

  defp terms_sentence(:account) do
    gettext(
      "By creating an account, you accept the %{terms} and confirm that you have read the %{privacy_policy}.",
      terms: "__TERMS__",
      privacy_policy: "__PRIVACY_POLICY__"
    )
  end

  # The sentence of the sign-up flow's login screens.
  defp terms_sentence(:log_in) do
    pgettext(
      "registration",
      "By logging in, you accept the %{terms} and confirm that you have read the %{privacy}.",
      terms: "__TERMS__",
      privacy: "__PRIVACY_POLICY__"
    )
  end

  attr :part, :string, required: true

  defp terms_part(%{part: "__TERMS__"} = assigns) do
    ~H"""
    <.link
      kind="unstyled"
      redirect={~p"/regulamin"}
      target="_blank"
      class="text-black underline"
    >{pgettext("terms-acceptance-link", "Terms of Service")}</.link>
    """
  end

  defp terms_part(%{part: "__PRIVACY_POLICY__"} = assigns) do
    ~H"""
    <.link
      kind="unstyled"
      redirect={~p"/polityka-prywatnosci"}
      target="_blank"
      class="text-black underline"
    >{pgettext("terms-acceptance-link", "Privacy Policy")}</.link>
    """
  end

  defp terms_part(assigns), do: ~H"{@part}"
end
