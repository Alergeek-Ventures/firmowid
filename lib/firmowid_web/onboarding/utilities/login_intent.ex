defmodule FirmowidWeb.Onboarding.Utilities.LoginIntent do
  @moduledoc """
  Marks a Google or password login as begun in the sign-up flow, so that its callback knows
  to found the company of the visitor's draft, or to tie the draft to the account.

  The mark lives in the signed session, set by the flow's own controller before the visitor
  leaves for Google or the password form. A query parameter would do for anyone to paste in a
  link; the session cannot be written from outside. The mark names the draft the visitor's own
  cookie opened, lasts 15 minutes and is gone with the session that a sign-in renews.

  `from` is the step a visitor was on when they chose to log in in the middle of the steps; the
  draft is then only tied to the account and the visitor returns to that step. Without it the
  login is the last step of the flow, and the company is founded.
  """
  import Plug.Conn

  @key :onboarding_login
  @max_age 15 * 60

  @type t :: %{draft_id: String.t() | nil, from: String.t() | nil, join: String.t() | nil}

  @doc "Marks the visitor's next login as the flow's, for draft `draft_id`."
  @spec put(Plug.Conn.t(), String.t(), String.t() | nil) :: Plug.Conn.t()
  def put(conn, draft_id, from \\ nil) do
    put_session(conn, @key, %{
      "draft_id" => draft_id,
      "from" => from,
      "at" => System.system_time(:second)
    })
  end

  @doc "Marks the visitor's next login as joining a team with the invitation `code`."
  @spec put_join(Plug.Conn.t(), String.t()) :: Plug.Conn.t()
  def put_join(conn, code) do
    put_session(conn, @key, %{
      "draft_id" => nil,
      "from" => nil,
      "join" => code,
      "at" => System.system_time(:second)
    })
  end

  @doc "The mark of the session, while it is fresh."
  @spec fetch(Plug.Conn.t()) :: t() | nil
  def fetch(conn) do
    case get_session(conn, @key) do
      %{"draft_id" => draft_id, "from" => from, "at" => at} = mark when is_integer(at) ->
        if System.system_time(:second) - at <= @max_age,
          do: %{draft_id: draft_id, from: from, join: mark["join"]}

      _none ->
        nil
    end
  end

  @doc "Removes the mark, for a login that is not the flow's."
  @spec delete(Plug.Conn.t()) :: Plug.Conn.t()
  def delete(conn), do: delete_session(conn, @key)
end
