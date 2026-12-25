defmodule Firmowid.Timetracker.Changes.ClampSessionBoundaries do
  @moduledoc """
  Clamps a clock-derived session end to the maximum running time, after which
  the `:auto_stop` trigger ends a forgotten session.

  Used by `:stop` and `:auto_stop`, which derive `end_datetime` from the clock
  and must never be rejected — a user must always be able to stop a timer. The
  end may fall in the next month; the session still counts whole towards the
  month it started in.

  The end is stored at minute precision, or at the start when that lies later,
  and the start stays as stored. So the change only ever shortens the session
  and cannot introduce an overlap: a running session already extends to
  `infinity` in the database overlap trigger, so no other session can exist in
  the window being trimmed away. Moving the start to its minute would break
  that for a session stored with seconds whose predecessor ended in the same
  minute.
  """

  use Ash.Resource.Change

  alias Firmowid.Timetracker.Changes.NormalizeSessionBoundaries

  @max_running_seconds 12 * 3600

  @doc "The longest a session can run before it is stopped, in seconds."
  @spec max_running_seconds() :: pos_integer()
  def max_running_seconds, do: @max_running_seconds

  # Both actions run on a stored session and set its end from the clock first.
  @impl true
  def change(changeset, _opts, _context) do
    start_datetime = Ash.Changeset.get_attribute(changeset, :start_datetime)
    end_datetime = Ash.Changeset.get_attribute(changeset, :end_datetime)

    ceiling = DateTime.shift(start_datetime, second: @max_running_seconds)

    end_datetime =
      [end_datetime, ceiling] |> Enum.min(DateTime) |> NormalizeSessionBoundaries.datetime()

    # A start stored with seconds, or set ahead of the clock, can lie after the
    # minute its end falls in; the session then ends where it began.
    end_datetime = Enum.max([end_datetime, start_datetime], DateTime)

    Ash.Changeset.force_change_attribute(changeset, :end_datetime, end_datetime)
  end
end
