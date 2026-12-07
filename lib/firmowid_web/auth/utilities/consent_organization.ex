defmodule FirmowidWeb.Auth.Utilities.ConsentOrganization do
  @moduledoc """
  Binds the MCP consent step to an organization of the signed-in account.

  The OAuth server stores the consent and issues the authorization code for the
  conn's Ash tenant, so this plug sets it before the consent router. The GET
  screen uses the organization selected in the session (an earlier consent for it
  issues the code without the screen) and offers the account's usable
  organizations; an approving POST must name one of them in `organization_id`.
  Install after the browser pipeline; only `/oauth/authorize` is inspected.

  An account that is not ready for the consent yet is led through the setup
  first and comes back to it (see `PendingAuthorization`): an account without a
  company creates or joins one, and an admin finishes the company's setup. Signed
  out, the OAuth server sends the person to sign in or sign up; the client is
  remembered so the pages can name it.

  Only organizations with an active billing plan are offered and accepted; the Free
  plan works too. When the account has none, this plug answers the GET itself with a
  statement instead of the consent, so no code is issued, not even for an earlier
  consent. Tokens already issued are not touched; their requests need a usable member
  (see `FirmowidMcp.Utilities.Authenticate`). During support access the plug answers
  `/oauth/authorize` with a refusal itself.
  """

  @behaviour Plug

  import Ash.PlugHelpers, only: [get_actor: 1, set_tenant: 2]
  import Phoenix.Controller, only: [current_path: 1, redirect: 2]

  import Plug.Conn,
    only: [
      fetch_query_params: 1,
      get_session: 2,
      halt: 1,
      put_resp_content_type: 2,
      put_resp_header: 3,
      register_before_send: 2,
      send_resp: 3
    ]

  alias AshAuthentication.Oauth2Server.Authorize
  alias AshAuthentication.Phoenix.Oauth2Server.Errors
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core
  alias Firmowid.Core.User
  alias FirmowidWeb.Auth.Components.ClientLogo
  alias FirmowidWeb.Auth.Components.McpConsent
  alias FirmowidWeb.Auth.Utilities.PendingAuthorization
  alias FirmowidWeb.Infrastructure.UserAuth
  alias FirmowidWeb.Organization.Utilities.Navigation, as: OrganizationNavigation

  @max_client_name_bytes 60
  @max_return_path_bytes 1536

  @doc "Accepts the pipeline's keyword options without changing them."
  @impl true
  @spec init(keyword()) :: keyword()
  def init(opts), do: opts

  @doc "Sets the consent's organization as the tenant of a signed-in account's authorization request."
  @impl true
  @spec call(Plug.Conn.t(), keyword()) :: Plug.Conn.t()
  def call(conn, _opts) do
    case Enum.map(conn.path_info, &URI.decode/1) do
      ["oauth", "authorize"] -> authorize(conn, get_actor(conn))
      _other -> conn
    end
  end

  defp authorize(%{method: "GET"} = conn, nil) do
    case client(conn) do
      {:ok, client} -> PendingAuthorization.put(conn, client, nil)
      :invalid -> conn
    end
  end

  defp authorize(conn, nil), do: conn

  # An authorization code would mint tokens that outlive the entry, and a client such as
  # ChatGPT is one client for all its users, so an earlier approval does not prove the
  # app is the customer's.
  defp authorize(conn, %User{} = user) do
    if Core.impersonator_id(user),
      do: support_access(conn),
      else: authorize_member(conn, user)
  end

  defp authorize_member(%{method: "GET"} = conn, user) do
    members = Core.list_usable_members(user)

    selected =
      Core.select_member(user, members, get_session(conn, UserAuth.organization_session_key()))

    case setup_path(selected) do
      nil -> consent_or_unavailable(conn, selected, members)
      path -> continue_after_setup(conn, path)
    end
  end

  defp authorize_member(conn, user), do: approve(conn, Core.list_usable_members(user))

  defp setup_path(%User{member: nil}), do: OrganizationNavigation.onboarding_path()

  defp setup_path(%User{member: member} = selected) do
    if UserAuth.first_steps_pending?(selected, member.organization),
      do: OrganizationNavigation.setup_path()
  end

  defp continue_after_setup(conn, setup_path) do
    case client(conn) do
      {:ok, client} ->
        conn
        |> remember_return(client, current_path(conn))
        |> redirect(to: setup_path)
        |> halt()

      :invalid ->
        conn
    end
  end

  # The session is a cookie of at most 4 KB, which also holds the sign-in token. A
  # longer request (an unusually large `state`) is not kept, so the pages promise no
  # return: the setup ends in the app and the person connects again from the client.
  defp remember_return(conn, client, path) when byte_size(path) <= @max_return_path_bytes,
    do: PendingAuthorization.put(conn, client, path)

  defp remember_return(conn, _client, _path), do: PendingAuthorization.delete(conn)

  # Only a valid request is remembered; the OAuth server answers an invalid one itself.
  # Any client may register under any name, so the pages show only a short one: a
  # longer name could pass a whole sentence onto the sign-in page. Counted in bytes,
  # since combining marks keep a long name one character long.
  defp client(conn) do
    case Authorize.validate_request(Firmowid.Oauth2Server, fetch_query_params(conn).query_params) do
      {:ok, %{client: %{client_name: name} = client}}
      when is_binary(name) and byte_size(name) <= @max_client_name_bytes ->
        {:ok, %{name: name, app: ClientLogo.app(client.cimd_url)}}

      {:ok, _unnamed} ->
        {:ok, nil}

      _invalid ->
        :invalid
    end
  end

  # Only organizations with an active billing plan can be connected; with none, the
  # statement replaces the consent, so the OAuth server issues no code, not even for an
  # earlier consent.
  defp consent_or_unavailable(conn, selected, members) do
    case Enum.filter(members, &connectable?/1) do
      [] -> unavailable(conn, selected)
      connectable -> consent(conn, connectable, preselected(connectable, selected.member))
    end
  end

  defp connectable?(member), do: PlanCatalog.includes?(member.organization.billing_plan, :mcp)

  defp preselected(connectable, member) do
    Enum.find(
      connectable,
      List.first(connectable),
      &(&1.organization_id == member.organization_id)
    )
  end

  defp unavailable(conn, %User{id: user_id, member: member}) do
    case client(conn) do
      {:ok, _client} ->
        body =
          McpConsent.render(:unavailable, %{
            app: consent_app(conn),
            organization: member.organization,
            owner?: member.organization.owner_id == user_id
          })

        conn
        |> PendingAuthorization.delete()
        |> put_resp_content_type("text/html")
        |> put_resp_header("x-frame-options", "DENY")
        |> put_resp_header("content-security-policy", "frame-ancestors 'none'")
        |> send_statement(body)

      :invalid ->
        conn
    end
  end

  # The refusal page answering every authorization request during support access.
  defp support_access(conn) do
    body = McpConsent.render(:support_access, %{app: consent_app(conn)})

    conn
    |> PendingAuthorization.delete()
    |> put_resp_content_type("text/html")
    |> put_resp_header("x-frame-options", "DENY")
    |> put_resp_header("content-security-policy", "frame-ancestors 'none'")
    |> send_statement(body)
  end

  # sobelow_skip ["XSS.SendResp"]
  # The page is rendered by HEEx, which escapes the company name; no request value is in it.
  defp send_statement(conn, body), do: conn |> send_resp(200, body) |> halt()

  defp consent(conn, members, selected) do
    McpConsent.put_context(Enum.map(members, & &1.organization), selected, consent_app(conn))

    # An earlier consent issues the code without rendering the screen; the
    # connection process may serve further requests.
    conn =
      register_before_send(conn, fn conn ->
        McpConsent.delete_context()
        conn
      end)

    conn = PendingAuthorization.delete(conn)

    case selected do
      nil -> conn
      member -> set_tenant(conn, member.organization_id)
    end
  end

  # The screen renders only for a valid request. The OAuth server loads a client with a
  # URL `client_id` from the metadata document at that URL, and a registered client has
  # its id there, so the parameter names the app without validating the request again.
  defp consent_app(conn) do
    case fetch_query_params(conn).query_params do
      %{"client_id" => client_id} when is_binary(client_id) -> ClientLogo.app(client_id)
      _missing -> :mcp
    end
  end

  defp approve(%{method: "POST", params: %{"action" => "approve"} = params} = conn, members) do
    case Enum.find(members, &(&1.organization_id == params["organization_id"])) do
      nil ->
        Errors.send_oauth_error(
          conn,
          400,
          "invalid_request",
          "organization_id is not an organization of the user"
        )

      member ->
        if connectable?(member) do
          set_tenant(conn, member.organization_id)
        else
          Errors.send_oauth_error(
            conn,
            400,
            "invalid_request",
            "the plan of the organization is not active"
          )
        end
    end
  end

  defp approve(conn, _members), do: conn
end
