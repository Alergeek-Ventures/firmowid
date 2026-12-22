defmodule FirmowidWeb.Infrastructure.Plugs.OnboardingDraftSession do
  @moduledoc """
  Gives a visitor of the sign-up flow the token of their onboarding draft (see
  `Firmowid.Core.OnboardingDraft`), before they have an account.

  The token lives in its own signed cookie, not in the Phoenix session: the session cookie
  ends with the browser, while a draft must survive it for 30 days. The cookie is HttpOnly,
  SameSite=Lax and, like the session cookie, Secure only in production (development and tests
  reach Phoenix over plain http); each visit renews it. A LiveView cannot read cookies, so the
  plug also copies the token into the session, where `FirmowidWeb.Infrastructure.Hooks.OnboardingDraft`
  finds it.

  ## Wiring

  Add it to the pipeline of the new onboarding routes, after `:fetch_session` (the `:browser`
  pipeline has it); the routes must also be `:browser`-piped, since the plug writes a cookie:

      pipeline :onboarding do
        plug FirmowidWeb.Infrastructure.Plugs.OnboardingDraftSession
      end

      scope "/", FirmowidWeb do
        pipe_through [:browser, :onboarding]
        ...
      end

  and add `FirmowidWeb.Infrastructure.Hooks.OnboardingDraft` to the `on_mount` of the live
  session of those routes.

  A cookie whose draft nobody owns (begun before the visitor had an account) becomes the signed-in
  account's, so that it outlasts the cookie, unless the account has a draft of its own.

  A cookie whose draft belongs to another account than the signed-in one is dropped for a new
  token, so a browser shared by two accounts never opens the first one's draft (signing out
  deletes the cookie, see `forget/1`). A signed-in account whose cookie opens no draft of its own
  gets its unfinished draft back (`Core.get_own_onboarding_draft/1`) under a new token: after
  signing out and in again, or in another browser, it goes on where it stopped.

  The plug only mints a token, which opens nothing until a draft is created with it. Only a
  visitor's first save creates the row, because a LiveView cannot set the cookie then.
  """

  @behaviour Plug

  import Plug.Conn

  alias Firmowid.Core
  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Core.OnboardingDraft.Token

  @cookie "_firmowid_onboarding"
  @session_key "onboarding_draft_token"
  @max_age div(to_timeout(day: 30), 1000)
  @secure_cookies Application.compile_env(:firmowid, :environment) == :prod

  @doc "The session key under which the token reaches the LiveView."
  @spec session_key() :: String.t()
  def session_key, do: @session_key

  @doc "Deletes the visitor's cookie, so the next visit starts without a draft."
  @spec forget(Plug.Conn.t()) :: Plug.Conn.t()
  def forget(conn), do: delete_resp_cookie(conn, @cookie)

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  @spec call(Plug.Conn.t(), term()) :: Plug.Conn.t()
  def call(conn, _opts) do
    conn = fetch_cookies(conn, signed: [@cookie])
    token = token(conn.cookies[@cookie], conn.assigns[:current_user])

    conn
    |> put_resp_cookie(@cookie, token,
      sign: true,
      http_only: true,
      same_site: "Lax",
      secure: @secure_cookies,
      max_age: @max_age
    )
    |> put_session(@session_key, token)
  end

  defp token(cookie, nil), do: cookie || Token.generate()

  defp token(cookie, user) do
    case cookie && Core.get_onboarding_draft(cookie) do
      {:ok, %OnboardingDraft{user_id: nil} = draft} ->
        claim(draft, user)
        cookie

      {:ok, %OnboardingDraft{user_id: owner}} when owner == user.id ->
        cookie

      {:ok, %OnboardingDraft{}} ->
        own_draft_token(user) || Token.generate()

      _no_draft ->
        own_draft_token(user) || cookie || Token.generate()
    end
  end

  defp claim(draft, user) do
    if match?({:ok, nil}, Core.get_own_onboarding_draft(actor: user)),
      do: Core.claim_onboarding_draft!(draft, actor: user)
  end

  # The draft's old token, in another browser or a deleted cookie, opens it no more.
  defp own_draft_token(user) do
    case Core.get_own_onboarding_draft(actor: user) do
      {:ok, %OnboardingDraft{} = draft} ->
        token = Token.generate()
        Core.rekey_onboarding_draft!(draft, token, actor: user)
        token

      {:ok, nil} ->
        nil
    end
  end
end
