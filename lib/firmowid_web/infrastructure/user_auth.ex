defmodule FirmowidWeb.Infrastructure.UserAuth do
  @moduledoc """
  Authentication plugs for browser and API pipelines.

  These plugs work with `conn.assigns.current_user` already populated by
  `load_from_session` / `load_from_bearer` plugs from AshAuthentication.
  """
  use FirmowidWeb, :verified_routes
  use Gettext, backend: Firmowid.Gettext

  import Phoenix.Controller
  import Plug.Conn

  alias AshAuthentication.Phoenix.Controller, as: AuthController
  alias AshAuthentication.Plug.Helpers
  alias Firmowid.Core
  alias Firmowid.Core.Member
  alias Firmowid.Core.Organization
  alias Firmowid.Core.SupportAccess
  alias Firmowid.Core.User
  alias Firmowid.Scope
  alias FirmowidWeb.Organization.Utilities.Navigation, as: OrganizationNavigation
  alias FirmowidWeb.Terms.Utilities.Navigation, as: TermsNavigation
  alias Phoenix.LiveView.Socket

  @doc """
  Session key of the organization the user selected (see `Firmowid.Core.load_member/2`).

  It is only a preference: the user works in it only while they have a usable member
  there, otherwise in their default one (the most recently updated membership).
  """
  @spec organization_session_key() :: String.t()
  def organization_session_key, do: "organization_id"

  @support_access_session_key "support_access_id"

  @doc """
  Session key of the support access row of an impersonated session (see
  `Firmowid.Core.SupportAccess`).
  """
  @spec support_access_session_key() :: String.t()
  def support_access_session_key, do: @support_access_session_key

  @support_access_organization_session_key "support_access_organization_id"

  @doc """
  Session key of the organization the support access row belongs to.

  It is fixed when the entry starts. The selected organization in the session is
  only a preference and can change during the entry (the organization switcher,
  a membership change), so the end never reads it from there.
  """
  @spec support_access_organization_session_key() :: String.t()
  def support_access_organization_session_key, do: @support_access_organization_session_key

  @doc """
  Records the end of the impersonated session's support access when the session
  names one. A session without an entry is left alone.
  """
  @spec end_support_access(Plug.Conn.t()) :: Plug.Conn.t()
  def end_support_access(conn) do
    with access_id when is_binary(access_id) <- get_session(conn, @support_access_session_key),
         organization_id when is_binary(organization_id) <-
           get_session(conn, @support_access_organization_session_key) do
      SupportAccess.end_entry(access_id, organization_id)
    end

    conn
  end

  @doc """
  Selects the user's usable member (see `Core.list_usable_members/1`) of the
  organization chosen in `session`, returning the user with it as `member` and
  the organizations of all the user's active members, for the switcher to list
  (those without a billing plan as unavailable).

  Returns `nil` when an impersonated user's superuser no longer has a valid session
  or the superuser role, or the entry itself has expired.
  """
  @spec load_member(User.t(), map()) :: {User.t(), [Organization.t()]} | nil
  def load_member(%User{} = user, session) do
    user = put_token_claims(user, session)

    if impersonation_valid?(user) do
      members = Core.list_active_members(user)
      usable = Enum.filter(members, &Core.usable_organization?(user, &1.organization))

      {Core.select_member(user, usable, session[organization_session_key()]), Enum.map(members, & &1.organization)}
    end
  end

  @doc """
  Whether the parked superuser session still authorizes an impersonated user and
  the entry's own token has not expired (see
  `FirmowidWeb.Admin.Controllers.Impersonation`).

  A connected LiveView keeps its socket past the entry's hour, so the hooks run
  this full check on every event and navigation of the page, and on server
  messages only the entry's expiry (`entry_expired?/1`), since they can arrive
  often. Users who are not impersonated are valid without another database query.
  """
  @spec impersonation_valid?(User.t()) :: boolean()
  def impersonation_valid?(%User{} = user) do
    case Core.impersonator_id(user) do
      nil ->
        true

      impersonator_id ->
        entry_unexpired?(user) and impersonator_signed_in?(impersonator_id, user)
    end
  end

  @doc "Whether the user's support access entry has expired; false outside an entry."
  @spec entry_expired?(User.t()) :: boolean()
  def entry_expired?(%User{} = user), do: not is_nil(Core.impersonator_id(user)) and not entry_unexpired?(user)

  # The entry token's `exp` claim, which `put_token_claims/2` reads from the
  # session token; every impersonated session carries it.
  defp entry_unexpired?(%User{__metadata__: %{token_claims: %{"exp" => expires_at}}}) when is_integer(expires_at),
    do: System.system_time(:second) < expires_at

  defp impersonator_signed_in?(impersonator_id, user) do
    case Helpers.authenticate_resource_from_session(
           User,
           %{"user_token" => user.__metadata__[:impersonator_token]},
           :firmowid,
           []
         ) do
      {:ok, %User{id: ^impersonator_id, system_role: :superuser}} -> true
      _ -> false
    end
  end

  @doc "Attaches a LiveView lifecycle hook only for an impersonated session."
  @spec maybe_attach_impersonation_hook(Socket.t(), atom(), atom(), function()) ::
          Socket.t()
  def maybe_attach_impersonation_hook(socket, name, stage, fun) do
    if Core.impersonator_id(socket.assigns.current_user) do
      Phoenix.LiveView.attach_hook(socket, name, stage, fun)
    else
      socket
    end
  end

  @doc """
  Plug: signs a browser without a live session in from its remember-me cookie.

  Install after `load_from_session`, which drops a session token that expired after its
  two weeks or was revoked. The library's `sign_in_with_remember_me` skips any browser
  that still sends such a token, so a valid cookie would not keep it signed in. An
  impersonated session is left to `validate_impersonated_session/2`, which ends it.
  """
  @spec restore_remembered_session(Plug.Conn.t(), keyword()) :: Plug.Conn.t()
  def restore_remembered_session(%Plug.Conn{assigns: %{current_user: %User{}}} = conn, _opts), do: conn

  def restore_remembered_session(conn, _opts) do
    if get_session(conn, @support_access_session_key) do
      conn
    else
      conn
      |> Helpers.sign_in_using_remember_me(:firmowid)
      |> Helpers.retrieve_from_session(:firmowid)
    end
  end

  @doc """
  Plug: ends a browser session whose impersonator no longer has authority.
  """
  @spec validate_impersonated_session(Plug.Conn.t(), term()) :: Plug.Conn.t()
  def validate_impersonated_session(conn, _opts) do
    case conn.assigns[:current_user] do
      # The owner's token was revoked (e.g. by a password change) or expired, so
      # the session cannot end through `revoke_impersonated_session/1` below.
      nil ->
        end_support_access(conn)

      user ->
        user = put_token_claims(user, get_session(conn))

        if impersonation_valid?(user),
          do: assign(conn, :current_user, user),
          else: revoke_impersonated_session(conn)
    end
  end

  # A connected LiveView gets the user without the claims of their session token,
  # which the plug adds (`AshAuthentication.Phoenix.LiveSession` only loads the
  # subject), so they are read from the token in the session it has verified. They
  # tell a superuser's session as the user (see `Core.impersonator_id/1`). The
  # parked token stays in server-side metadata for validation after the mount.
  defp put_token_claims(user, %{"user_token" => token} = session) when is_binary(token) do
    {:ok, claims} = AshAuthentication.Jwt.peek(token)

    user
    |> Ash.Resource.put_metadata(:token_claims, claims)
    |> put_impersonator_token(session)
  end

  defp put_token_claims(user, session), do: put_impersonator_token(user, session)

  defp put_impersonator_token(user, session) do
    Ash.Resource.put_metadata(user, :impersonator_token, session["impersonator_token"])
  end

  defp revoke_impersonated_session(conn) do
    conn
    |> end_support_access()
    |> Helpers.revoke_session_tokens(:firmowid)
    |> clear_session()
    |> assign(:current_user, nil)
    |> Helpers.set_actor(:user)
  end

  @doc """
  Stores the organization of the user's loaded member in the session, so the
  default organization is chosen once per session rather than on every request
  (it is the most recently updated membership, which other organizations' admins
  can change).
  """
  @spec put_organization(Plug.Conn.t(), User.t()) :: Plug.Conn.t()
  def put_organization(conn, %User{member: %Member{organization_id: organization_id}}) do
    if get_session(conn, organization_session_key()) == organization_id,
      do: conn,
      else: put_session(conn, organization_session_key(), organization_id)
  end

  def put_organization(conn, %User{}), do: conn

  @doc """
  Builds a Scope in the organization of the user's loaded active member and loads
  avatars for member and organization, which `load_member/2` has read already.

  Shared by both the Plug pipeline (`require_authenticated_user_with_organization`)
  and the LiveView hook (`RequireOrganization.on_mount`).
  """
  @spec load_scope_and_avatars(User.t()) :: {User.t(), Organization.t(), Scope.t()}
  def load_scope_and_avatars(%User{member: %Member{organization_id: tenant} = member} = user) do
    scope = Scope.new!(user, tenant)
    # Both rows are fresh, so only the avatars are read.
    opts = [scope: scope, reuse_values?: true]
    user = %{user | member: Ash.load!(member, [avatar_blob: [:url]], opts)}
    org = Ash.load!(member.organization, [avatar_blob: [:url]], opts)
    {user, org, scope}
  end

  @doc """
  Plug: restores or refreshes the LiveView socket ID from the validated session token.

  The existing connection is returned when the topic is already current, avoiding
  an unnecessary session-cookie write on every browser request.
  """
  @spec restore_live_socket_id(Plug.Conn.t(), term()) :: Plug.Conn.t()
  def restore_live_socket_id(conn, _opts) do
    case {conn.assigns[:current_user], get_session(conn, :user_token)} do
      {user, token} when not is_nil(user) and is_binary(token) ->
        updated_conn = AuthController.set_live_socket_id(conn, token)

        if get_session(updated_conn, :live_socket_id) == get_session(conn, :live_socket_id) do
          conn
        else
          updated_conn
        end

      _ ->
        conn
    end
  end

  @doc """
  Plug: Requires authenticated user with organization (browser).
  """
  def require_authenticated_user_with_organization(conn, _opts) do
    {user, organizations} =
      case conn.assigns[:current_user] do
        nil -> {nil, []}
        user -> load_member(user, get_session(conn)) || {nil, []}
      end

    cond do
      is_nil(user) ->
        conn
        |> maybe_store_return_to()
        |> LiveToast.put_toast(:info, gettext("You must log in."))
        |> redirect(to: ~p"/zaloguj")
        |> halt()

      is_nil(user.member) ->
        # The onboarding page itself explains that the account needs a company first.
        conn
        |> maybe_store_return_to()
        |> redirect(to: OrganizationNavigation.onboarding_path())
        |> halt()

      true ->
        {user, org, ash_scope} = load_scope_and_avatars(user)

        conn
        |> put_organization(user)
        |> assign(:current_user, user)
        |> assign(:current_org, org)
        |> assign(:organizations, organizations)
        |> assign(:ash_scope, ash_scope)
    end
  end

  @doc """
  Plug, after `require_authenticated_user_with_organization/2`: holds every member of an
  organization suspended until its owner accepts the new legal texts (see
  `Firmowid.Core.terms_suspended?/2`) on the amendment's page. LiveView navigation is
  held by `RequireOrganization`'s `:terms` hook.
  """
  def require_accepted_terms(conn, _opts) do
    user = conn.assigns.current_user

    if conn.request_path not in open_while_suspended() and
         Core.terms_suspended?(user, user.member.organization) do
      conn
      |> redirect(to: TermsNavigation.amendment_path())
      |> halt()
    else
      conn
    end
  end

  # The amendment's page, the owner's decision and the way to another organization.
  defp open_while_suspended,
    do: [TermsNavigation.amendment_path(), TermsNavigation.decision_path(), ~p"/organizacja/przelacz"]

  @doc """
  Whether the admin of a company still has its setup ahead, a new company or one
  that existed before the setup; every page leads them back to it until they
  finish (see `RequireOrganization`). Other members are not sent there, since the
  setup is the admin's.
  """
  @spec first_steps_pending?(User.t(), Organization.t()) :: boolean()
  def first_steps_pending?(%User{member: %Member{role: :admin}}, %Organization{onboarding_completed_at: nil}), do: true

  def first_steps_pending?(_user, _organization), do: false

  @doc """
  Plug: Requires an authenticated user, who creates or joins an organization
  (onboarding), also next to the ones they already belong to.
  """
  def require_authenticated_user_for_onboarding(conn, _opts) do
    case conn.assigns[:current_user] do
      nil ->
        conn
        |> maybe_store_return_to()
        |> LiveToast.put_toast(:info, gettext("You must log in to access this page."))
        |> redirect(to: ~p"/zaloguj")
        |> halt()

      _user ->
        conn
    end
  end

  @doc """
  Plug: Requires superuser role.
  """
  def require_superuser(conn, _opts) do
    if conn.assigns.current_user.system_role == :superuser do
      conn
    else
      conn
      |> redirect(to: ~p"/")
      |> halt()
    end
  end

  @doc """
  Plug: Redirects authenticated users away from guest pages.
  """
  def redirect_if_user_is_authenticated(conn, _opts) do
    case conn.assigns[:current_user] do
      nil ->
        conn

      user ->
        user = Core.load_member(user, get_session(conn, organization_session_key()))

        conn
        |> redirect(
          to:
            if(is_nil(user.member),
              do: OrganizationNavigation.onboarding_path(),
              else: signed_in_path_for_member(user.member)
            )
        )
        |> halt()
    end
  end

  @doc """
  Stores the return URL for post-login redirect.
  """
  # A picture a page loads after its session expired is not a page to return to.
  def maybe_store_return_to(%{method: "GET", path_info: ["obrazy" | _]} = conn), do: conn

  def maybe_store_return_to(%{method: "GET"} = conn) do
    put_session(conn, :return_to, current_path(conn))
  end

  def maybe_store_return_to(conn), do: conn

  @doc """
  Returns the default signed-in path.
  """
  @spec signed_in_path(Plug.Conn.t()) :: String.t()
  def signed_in_path(conn),
    do: signed_in_path_for_user(conn.assigns[:current_user], get_session(conn, organization_session_key()))

  @doc """
  Returns the default signed-in path for a user in the organization selected in
  their session (see `Firmowid.Core.load_member/2`).

  Members with invoicing permissions (`:sales_invoicing`, `:invoicing`,
  `:accountant`, `:admin`) are redirected to invoicing hub, while other users
  land on time tracking. The member is read again, since an open page may hold an
  old role; a caller that has just loaded it uses `signed_in_path_for_member/1`.
  """
  @spec signed_in_path_for_user(User.t() | nil, binary() | nil) :: String.t()
  def signed_in_path_for_user(user, organization_id \\ nil)

  def signed_in_path_for_user(%User{} = user, organization_id),
    do: signed_in_path_for_member(Core.load_member(user, organization_id).member)

  def signed_in_path_for_user(_user, _organization_id), do: ~p"/czasosledz"

  @doc "Returns the default signed-in path of a member the caller has just loaded (see `signed_in_path_for_user/2`)."
  @spec signed_in_path_for_member(Member.t() | nil) :: String.t()
  def signed_in_path_for_member(%Member{role: role}) when role in [:sales_invoicing, :invoicing, :accountant, :admin],
    do: ~p"/fakturowanie"

  def signed_in_path_for_member(_member), do: ~p"/czasosledz"

  @spec superuser?(map()) :: boolean()
  def superuser?(%{system_role: :superuser}), do: true
  def superuser?(_), do: false
end
