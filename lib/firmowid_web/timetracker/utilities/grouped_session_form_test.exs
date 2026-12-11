defmodule FirmowidWeb.Timetracker.Utilities.GroupedSessionFormTest do
  use ExUnit.Case, async: true

  alias FirmowidWeb.Timetracker.Utilities.GroupedSessionForm

  test "lists a task's sessions in calendar order across a month boundary" do
    project_id = Ecto.UUID.generate()

    # A project's month is filtered in UTC and shown in local time, so a session started just
    # after local midnight on the 1st joins the previous month's task. Groups arrive newest first.
    sessions =
      for start_datetime <- [
            DateTime.new!(~D[2026-12-01], ~T[00:30:00], "Europe/Warsaw"),
            DateTime.new!(~D[2026-11-05], ~T[10:00:00], "Europe/Warsaw")
          ] do
        %{
          id: Ecto.UUID.generate(),
          title: "Przegląd umów",
          project_id: project_id,
          start_datetime: start_datetime,
          end_datetime: DateTime.shift(start_datetime, hour: 2),
          is_remote: false
        }
      end

    dates =
      sessions
      |> GroupedSessionForm.from_sessions()
      |> Ecto.Changeset.get_field(:start_end_times)
      |> Enum.map(& &1.date)

    assert dates == [~D[2026-11-05], ~D[2026-12-01]]
  end
end
