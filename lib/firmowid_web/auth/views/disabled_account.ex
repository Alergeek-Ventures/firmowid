defmodule FirmowidWeb.Auth.Views.DisabledAccount do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.AuthPage
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Infrastructure.UserAuth

  # Shown after a sign-in attempt by an archived account or a member of an organization
  # without a billing plan; such accounts never hold a session.
  @impl true
  def mount(_params, _session, socket) do
    case socket.assigns[:current_user] do
      nil ->
        {:ok, assign(socket, page_title: gettext("Account disabled"), no_padding: true)}

      user ->
        {:ok, redirect(socket, to: UserAuth.signed_in_path_for_user(user))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <%!-- The benefits of a new account do not fit a blocked account, so the black panel
    keeps the drawing alone. --%>
    <.auth_page title={gettext("Account disabled")} panel={:plain}>
      <div class="flex items-start gap-3 rounded border border-grey-700/10 bg-white px-4 py-3 text-sm/[19px] text-grey-900 shadow-[0_1px_6px_0_rgba(0,0,0,0.02)]">
        <Lucideicons.circle_alert class="mt-0.5 size-4 shrink-0" aria-hidden="true" />
        {gettext(
          "This account is currently unavailable. Contact your organization administrator to confirm whether the account has been disabled or access has been blocked."
        )}
      </div>

      <div class="flex flex-col gap-6">
        <hr class="border-grey-200" />

        <p class="text-sm/normal text-grey-600">
          <.link
            kind="unstyled"
            navigate={~p"/zaloguj"}
            class="font-medium text-black underline"
          >{gettext("Log in")}</.link>
        </p>
      </div>
    </.auth_page>
    """
  end
end
