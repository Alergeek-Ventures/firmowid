defmodule Firmowid.Timetracker.OverlapResolver do
  @moduledoc """
  Executes the overlap resolution plan computed by `TrimPlan`.

  Applies all trim/delete/split actions and creates the new session
  inside a single database transaction. Returns `{:ok, new_session}`
  on success or `{:error, reason}` on failure (transaction rolled back).
  """

  alias Firmowid.Scope
  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.Changes.SynchronizeSubmittedMonth
  alias Firmowid.Timetracker.Session

  @type trim_action ::
          {:trim_end, map(), DateTime.t()}
          | {:trim_start, map(), DateTime.t()}
          | {:delete, map()}
          | {:split, map(), DateTime.t(), map()}

  @doc """
  Atomically executes the trim plan and creates the new session.

  ## Parameters

    * `trim_actions` — list of actions from `TrimPlan.compute/3`
    * `new_session_attrs` — attributes for the new session to create
    * `scope` — `%Firmowid.Scope{}` struct (actor + tenant)
    * `opts` — options for creating the new session, such as its `:context` with the `:analytics_source`

  ## Returns

    * `{:ok, new_session}` — all operations succeeded
    * `{:error, reason}` — transaction rolled back, reason is the first failure
  """
  @spec execute([trim_action()], map(), Scope.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def execute(trim_actions, new_session_attrs, scope, opts \\ []) do
    member_id = new_session_attrs[:member_id] || scope.actor.member.id

    run(trim_actions, member_id, fn -> create_session!(new_session_attrs, scope, opts) end, scope)
  end

  @doc """
  Atomically executes the trim plan and updates an existing session (the running one, whose
  times were edited) with `attrs`.
  """
  @spec execute_update([trim_action()], Session.t(), map(), Scope.t()) ::
          {:ok, map()} | {:error, term()}
  def execute_update(trim_actions, session, attrs, scope) do
    run(
      trim_actions,
      session.member_id,
      fn ->
        case Session.update(session, attrs, scope: scope) do
          {:ok, updated} -> updated
          {:error, error} -> Ash.DataLayer.rollback(Session, error)
        end
      end,
      scope
    )
  end

  defp run(trim_actions, member_id, finish, scope) do
    # Ash doesn't provide a built-in primitive for atomically executing
    # heterogeneous actions (mixed updates + deletes + creates). Each individual
    # Ash call below runs inside this shared transaction via savepoints, and
    # Ash.transact sends their notifications only once the whole transaction commits.
    Ash.transact(
      Session,
      fn ->
        SynchronizeSubmittedMonth.lock_member!(member_id, scope: scope)

        Enum.each(trim_actions, fn action ->
          planned = elem(action, 1)
          query = Session |> Ash.Query.new() |> Ash.Query.lock(:for_update)
          current = Timetracker.get_session_by_id!(planned.id, scope: scope, query: query)

          if current.start_datetime != planned.start_datetime or
               current.end_datetime != planned.end_datetime do
            Ash.DataLayer.rollback(
              Session,
              Ash.Error.Changes.StaleRecord.exception(
                resource: Session,
                filter: %{id: planned.id}
              )
            )
          end

          execute_action!(put_elem(action, 1, current), scope)
        end)

        finish.()
      end,
      tenant: scope.tenant
    )
  end

  defp execute_action!({:trim_end, session, new_end}, scope) do
    ok_or_rollback!(Session.update(session, %{end_datetime: new_end}, scope: scope))
  end

  defp execute_action!({:trim_start, session, new_start}, scope) do
    ok_or_rollback!(Session.update(session, %{start_datetime: new_start}, scope: scope))
  end

  defp execute_action!({:delete, session}, scope) do
    ok_or_rollback!(Session.destroy(session, scope: scope))
  end

  defp execute_action!({:split, session, new_end, remainder_attrs}, scope) do
    ok_or_rollback!(Session.update(session, %{end_datetime: new_end}, scope: scope))
    ok_or_rollback!(Session.create(remainder_attrs, scope: scope))
  end

  @doc """
  Creates a session using the appropriate action based on the attributes.

  Uses `:create` when explicit times are provided (historical entry),
  or `:start` when no times are given (start a running session). `opts` go to that action;
  the caller names the analytics source of the session there.
  """
  @spec create_session(map(), Scope.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def create_session(attrs, scope, opts \\ []) do
    action_opts = Keyword.put(opts, :scope, scope)

    if attrs[:end_datetime] || attrs[:start_datetime] do
      Session.create(attrs, action_opts)
    else
      Session.start(Map.take(attrs, [:title, :project_id, :is_remote]), action_opts)
    end
  end

  defp create_session!(attrs, scope, opts) do
    case create_session(attrs, scope, opts) do
      {:ok, session} -> session
      {:error, error} -> Ash.DataLayer.rollback(Session, error)
    end
  end

  defp ok_or_rollback!(:ok), do: :ok
  defp ok_or_rollback!({:ok, _}), do: :ok
  defp ok_or_rollback!({:error, error}), do: Ash.DataLayer.rollback(Session, error)
end
