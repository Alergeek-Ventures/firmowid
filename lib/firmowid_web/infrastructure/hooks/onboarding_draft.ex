defmodule FirmowidWeb.Infrastructure.Hooks.OnboardingDraft do
  @moduledoc """
  LiveView on-mount hook of the sign-up flow. Loads the visitor's onboarding draft.

  Assigns `:onboarding_draft_token` (the secret the visitor's cookie holds, see
  `FirmowidWeb.Infrastructure.Plugs.OnboardingDraftSession`) and `:onboarding_draft`, which
  is `nil` until the visitor's first save creates it and after it expires. It runs without a
  signed-in user, and needs the plug above in the route's pipeline.

  ## Wiring

      live_session :onboarding_anonymous,
        on_mount: [Locale, {FirmowidWeb.Infrastructure.Hooks.OnboardingDraft, :default}] do
        live "/...", ...
      end

  Create the draft at the first save with
  `Core.start_onboarding_draft!(%{token: socket.assigns.onboarding_draft_token, ...})`, so it
  opens with the token already in the visitor's cookie.
  """

  import Phoenix.Component

  alias Firmowid.Core
  alias FirmowidWeb.Infrastructure.Plugs.OnboardingDraftSession
  alias Phoenix.LiveView.Socket

  @doc "Assigns the token and the draft it opens, if any."
  @spec on_mount(:default, map(), map(), Socket.t()) :: {:cont, Socket.t()}
  def on_mount(:default, _params, session, socket) do
    token = session[OnboardingDraftSession.session_key()]
    draft = token && Core.get_onboarding_draft!(token)

    {:cont, assign(socket, onboarding_draft_token: token, onboarding_draft: draft)}
  end
end
