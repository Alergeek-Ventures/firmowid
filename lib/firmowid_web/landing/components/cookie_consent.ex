defmodule FirmowidWeb.Landing.Components.CookieConsent do
  @moduledoc """
  Cookie consent banner component.

  Displays a bottom-fixed banner on first visit allowing users to accept or reject
  analytics cookies. The preference is stored in a `cookie_consent` cookie used
  by frontend telemetry initialization.

  - **Accepted** — PostHog switches to persistent analytics, identified users
    can be associated with their account and Sentry Replay may be enabled.
  - **Rejected** — browser analytics and Replay remain disabled for future page loads.

  The banner auto-hides when a preference has already been set. The "Cookie settings" link
  in the landing footer opens it again with the stored answer marked (`aria-pressed`).
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  @doc """
  Renders the cookie consent banner.

  Hidden by default via JS — the `CookieConsent` hook checks cookies
  and reveals the banner only when no preference has been recorded.
  """
  def cookie_consent_banner(assigns) do
    ~H"""
    <div
      id="cookie-consent-banner"
      phx-hook="CookieConsent"
      class="pointer-events-none fixed inset-x-0 bottom-0 z-100 hidden print:hidden"
    >
      <%!-- Only the card takes clicks: the transparent room around it lets them through to the page. --%>
      <div class="mx-auto max-w-240 p-2.5 sm:p-4">
        <div class="pointer-events-auto rounded-xl border border-white/10 bg-black/95 px-4 py-3.5 shadow-2xl backdrop-blur-sm [--focus-ring:var(--color-white)] sm:px-6 sm:py-5">
          <div class="flex flex-col items-start gap-4 sm:flex-row sm:items-center sm:justify-between">
            <div class="flex-1 text-sm text-white/80">
              <p>
                {gettext(
                  "We always monitor application errors to keep the service reliable. After accepting, we may additionally store analytics cookies, enable diagnostic session recordings, and associate the data with the logged-in user."
                )}
                {gettext("Details are available in our")} <.link
                  kind="unstyled"
                  redirect={~p"/polityka-prywatnosci"}
                  class="font-semibold whitespace-nowrap text-white underline hover:text-rust-300"
                >{pgettext("cookie-policy-link", "Privacy Policy")}</.link>.
              </p>
            </div>
            <div class="flex shrink-0 gap-3">
              <FirmowidUI.Components.Button.button
                id="cookie-consent-reject"
                type="button"
                variant="outline"
                size="small"
                class="border-white/20 text-white/70 hover:border-white/40 hover:bg-transparent hover:text-white active:bg-white/10 disabled:border-white/10 disabled:text-white/40 aria-pressed:border-white aria-pressed:text-white"
              >
                {gettext("Reject")}
              </FirmowidUI.Components.Button.button>
              <%!-- TODO(design-review): provisional (DSL migration): text-black removed, text stays
                grey-900 as before (with it, pure black). Alternative: restore text-black. --%>
              <FirmowidUI.Components.Button.button
                id="cookie-consent-accept"
                type="button"
                variant="tertiary"
                size="small"
                class="bg-white ring-white/60 ring-offset-2 ring-offset-black hover:bg-white/90 active:bg-white/80 aria-pressed:ring-2"
              >
                {gettext("Accept")}
              </FirmowidUI.Components.Button.button>
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end
end
