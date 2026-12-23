defmodule Firmowid.Timetracker.Changes.RefuteOverlap do
  @moduledoc """
  Rejects a session that overlaps the member's other sessions, naming them.

  Without it the database trigger's exception reaches the caller as an unknown
  error, which tells an MCP client nothing and is reported to Sentry. The trigger
  stays authoritative.

  Runs before the action, after the hooks added earlier: those take the member
  lock, stop a running session and settle the boundaries that will be stored.
  """
  use Ash.Resource.Change

  alias Ash.Error.Changes.InvalidAttribute
  alias Firmowid.Timetracker.Session

  @impl true
  def change(changeset, _opts, context), do: before_action(changeset, Ash.Context.to_opts(context))

  @doc "Adds the check to a changeset built outside a resource action."
  @spec before_action(Ash.Changeset.t(), keyword()) :: Ash.Changeset.t()
  def before_action(changeset, opts), do: Ash.Changeset.before_action(changeset, &refute_overlap(&1, opts))

  defp refute_overlap(changeset, opts) do
    case Session.list_overlapping(
           Ash.Changeset.get_attribute(changeset, :member_id),
           Ash.Changeset.get_attribute(changeset, :start_datetime),
           %{end_datetime: Ash.Changeset.get_attribute(changeset, :end_datetime)},
           opts
         ) do
      {:ok, sessions} ->
        # An edited session overlaps its own stored times.
        case Enum.reject(sessions, &(&1.id == changeset.data.id)) do
          [] -> changeset
          overlapping -> Ash.Changeset.add_error(changeset, overlap_error(overlapping))
        end

      {:error, error} ->
        Ash.Changeset.add_error(changeset, error)
    end
  end

  defp overlap_error(overlapping) do
    InvalidAttribute.exception(
      field: :start_datetime,
      message: "overlaps existing sessions: %{sessions}",
      vars: [sessions: Enum.map_join(overlapping, "; ", &describe/1)]
    )
  end

  defp describe(session) do
    ending =
      if session.end_datetime, do: DateTime.to_iso8601(session.end_datetime), else: "running"

    ~s("#{session.title}" #{session.id} #{DateTime.to_iso8601(session.start_datetime)} – #{ending})
  end
end
