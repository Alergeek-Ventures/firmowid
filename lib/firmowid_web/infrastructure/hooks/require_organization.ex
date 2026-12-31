defmodule FirmowidWeb.Infrastructure.Hooks.RequireOrganization do
  @moduledoc """
  LiveView on_mount hook. Requires authenticated user with an organization.

  After ash_authentication_live_session populates `current_user`, this hook:
  1. Redirects to /zaloguj if no user
  2. Loads the member of the organization selected in the session (see
     `UserAuth.load_member/2`); redirects to /organizacja if there is none
  3. Loads avatar on user and organization via shared `UserAuth.load_scope_and_avatars/1`
  4. Assigns current_user, current_org, organizations (to switch between), ash_scope

  The first render of a page belongs to its HTTP request, whose plug
  (`UserAuth.require_authenticated_user_with_organization/2`) has done all of this, so
  the page and the LiveViews inside it take the request's assigns instead of reading
  them again. A connected LiveView always reads its own.

  `:child` is for a LiveView rendered with `live_render/3` inside a page (the
  assistant): the same requirements without the navigation check. Never use it in
  a router `live_session`.

  `:terms`, mounted right after `:default`, holds every member of an organization
  suspended until its owner accepts the new legal texts on the amendment's page (see
  `Firmowid.Core.terms_suspended?/2`); `UserAuth.require_accepted_terms/2` does the
  same for requests. A page opened before the texts took effect is held at its next
  event or patch. The steps below leave that page alone.

  `:first_steps` sends the admin of a company still before its first steps back
  to its setup (see `UserAuth.first_steps_pending?/2`).

  `:plan_limit`, mounted after `:first_steps`, holds an admin on the plan limit
  page once the company must decide about its usage above the plan (see
  `Firmowid.Billing.PlanLimits.decision_due?/1`). Before that day the inbox
  tells them (see `FirmowidWeb.Inbox.Utilities.Queue`). Other members work normally.
  """

  use FirmowidWeb, :verified_routes
  use Gettext, backend: Firmowid.Gettext

  import Phoenix.Component
  import Phoenix.LiveView

  alias Firmowid.Billing.PlanLimits
  alias Firmowid.Core
  alias Firmowid.Core.Terms
  alias Firmowid.Scope
  alias FirmowidWeb.Billing.Utilities.Navigation, as: BillingNavigation
  alias FirmowidWeb.Billing.Views.PlanLimit
  alias FirmowidWeb.Infrastructure.UserAuth
  alias FirmowidWeb.Organization.Utilities.Navigation, as: OrganizationNavigation
  alias FirmowidWeb.Organization.Views.FirstSteps
  alias FirmowidWeb.Terms.Utilities.Navigation, as: TermsNavigation
  alias FirmowidWeb.Terms.Views.Amendment
  alias Phoenix.LiveView.Socket

  def on_mount(:default, _params, session, socket) do
    mount_member(session, socket, true)
  end

  # A child LiveView rendered inside a page (`Phoenix.LiveView.live_render/3`, see
  # `FirmowidWeb.Assistant.Views.Floating`) cannot attach `:handle_params` hooks,
  # so it gets the same requirements without them; its events and server messages
  # are still checked.
  def on_mount(:child, _params, session, socket) do
    mount_member(session, socket, false)
  end

  def on_mount(:terms, _params, _session, socket) do
    %{current_user: user} = socket.assigns

    if terms_hold?(socket, user) do
      {:halt, redirect(socket, to: TermsNavigation.amendment_path())}
    else
      {:cont, attach_terms_hook(socket)}
    end
  end

  # The plan limit page stays reachable, since `:plan_limit` holds a due admin there,
  # first steps included.
  def on_mount(:first_steps, _params, _session, socket) do
    %{current_user: user, current_org: org} = socket.assigns

    if UserAuth.first_steps_pending?(user, org) and
         socket.view not in [FirstSteps, PlanLimit, Amendment] do
      {:halt, redirect(socket, to: OrganizationNavigation.setup_path())}
    else
      {:cont, socket}
    end
  end

  def on_mount(:plan_limit, _params, _session, socket) do
    %{current_user: user, current_org: org} = socket.assigns

    if match?(%{member: %{role: :admin}}, user) and socket.view not in [PlanLimit, Amendment] and
         PlanLimits.decision_due?(org) do
      {:halt, redirect(socket, to: BillingNavigation.plan_limit_path())}
    else
      {:cont, socket}
    end
  end

  defp mount_member(session, socket, navigation_check?) do
    with {:cont, socket} <- assign_member(take_request_assigns(socket), session) do
      {:cont,
       socket
       |> attach_access_hook(:ash_scope)
       |> attach_impersonation_hooks(navigation_check?)}
    end
  end

  # `assign_new/3` copies an assign from the request, or for a child from the page around
  # it. When a connected child starts, its page may be hours old and name a role taken
  # away since, so that one reads its own.
  defp take_request_assigns(socket) do
    if connected?(socket) do
      socket
    else
      socket
      |> assign_new(:current_org, fn -> nil end)
      |> assign_new(:organizations, fn -> nil end)
      |> assign_new(:ash_scope, fn -> nil end)
    end
  end

  defp assign_member(socket, session) do
    organization_id = session[UserAuth.organization_session_key()]

    case socket.assigns do
      %{ash_scope: %Scope{tenant: ^organization_id}} -> {:cont, socket}
      _not_loaded -> load_member(socket, session)
    end
  end

  defp load_member(socket, session) do
    case socket.assigns[:current_user] &&
           UserAuth.load_member(socket.assigns.current_user, session) do
      nil ->
        {:halt,
         socket
         |> LiveToast.put_toast(:info, gettext("You must log in."))
         |> redirect(to: ~p"/zaloguj")}

      {%{member: nil}, _organizations} ->
        {:halt, redirect(socket, to: OrganizationNavigation.onboarding_path())}

      {user, organizations} ->
        {user, org, scope} = UserAuth.load_scope_and_avatars(user)

        {:cont,
         socket
         |> assign(:current_user, user)
         |> assign(:current_org, org)
         |> assign(:organizations, organizations)
         |> assign(:ash_scope, scope)}
    end
  end

  # A patch within the page is not an event, so it is checked here. New texts take effect
  # at midnight, so only a page left open past it is checked again.
  defp attach_terms_hook(socket) do
    opened_on = Terms.today()

    attach_hook(socket, :terms, :handle_params, fn _params, _uri, socket ->
      if Terms.today() == opened_on,
        do: {:cont, socket},
        else: ensure_organization_access(socket, socket.assigns.ash_scope)
    end)
  end

  defp terms_hold?(socket, user), do: socket.view != Amendment and Core.terms_suspended?(user, user.member.organization)

  @doc """
  Checks the current organization, the role and the acceptance of the legal texts
  before LiveView or LiveComponent events.
  """
  @spec attach_access_hook(Socket.t(), atom()) :: Socket.t()
  def attach_access_hook(socket, scope_assign) do
    attach_hook(socket, :organization_access, :handle_event, fn _event, _params, socket ->
      ensure_organization_access(socket, Map.fetch!(socket.assigns, scope_assign))
    end)
  end

  # LiveComponents cannot attach `:handle_params` hooks, and a child LiveView
  # refuses them, so only a page mounted at the router gets the navigation check.
  defp attach_impersonation_hooks(socket, true) do
    socket
    |> attach_impersonation_info_hook()
    |> UserAuth.maybe_attach_impersonation_hook(
      :impersonation_access,
      :handle_params,
      fn _params, _uri, socket ->
        ensure_organization_access(socket, Map.fetch!(socket.assigns, :ash_scope))
      end
    )
  end

  defp attach_impersonation_hooks(socket, false), do: attach_impersonation_info_hook(socket)

  # A page left open keeps receiving server messages past the entry's hour, so
  # those check the expiry only: they can be frequent (the assistant streams an
  # answer) and the full check would reload the superuser and the member each time.
  defp attach_impersonation_info_hook(socket) do
    UserAuth.maybe_attach_impersonation_hook(
      socket,
      :impersonation_access,
      :handle_info,
      fn _message, socket ->
        if UserAuth.entry_expired?(socket.assigns.current_user),
          do: {:halt, redirect(socket, to: ~p"/zaloguj")},
          else: {:cont, socket}
      end
    )
  end

  @doc "Checks organization access before upload progress callbacks, which bypass event hooks."
  @spec guard_upload_progress(function(), atom()) :: function()
  def guard_upload_progress(callback, scope_assign) do
    fn name, entry, socket ->
      case ensure_organization_access(socket, Map.fetch!(socket.assigns, scope_assign)) do
        {:cont, socket} -> callback.(name, entry, socket)
        {:halt, socket} -> {:noreply, socket}
      end
    end
  end

  defp ensure_organization_access(socket, %{actor: user, tenant: tenant}) do
    if UserAuth.impersonation_valid?(user) do
      %{id: member_id, role: role, organization: %{billing_plan: plan}} = user.member

      case Core.load_member(user, tenant) do
        %{
          member: %{
            id: ^member_id,
            role: ^role,
            organization_id: ^tenant,
            organization: organization
          }
        } = user ->
          cond do
            terms_hold?(socket, user) ->
              {:halt, redirect(socket, to: TermsNavigation.amendment_path())}

            # The plan changed under an open page, whose actor still carries the old one:
            # start again from the inbox with what the plan includes now. The plan limit
            # page notices the change itself and tells the admin.
            organization.billing_plan != plan and socket.view != PlanLimit ->
              {:halt, redirect(socket, to: ~p"/skrzynka")}

            true ->
              {:cont, socket}
          end

        _ ->
          {:halt, redirect(socket, to: OrganizationNavigation.onboarding_path())}
      end
    else
      {:halt, redirect(socket, to: ~p"/zaloguj")}
    end
  end
end
