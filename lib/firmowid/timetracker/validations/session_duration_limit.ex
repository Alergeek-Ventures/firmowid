defmodule Firmowid.Timetracker.Validations.SessionDurationLimit do
  @moduledoc """
  Keeps an authored session under a maximum duration.

  ## Actions that derive the end from the clock

  `:stop` and `:auto_stop` set `end_datetime` from the current time and must
  never be rejected — a user must always be able to stop a timer. They are
  matched **by action name** and skipped here, because `on:` matches action
  *types*, which would otherwise sweep them in alongside the authored ones. They
  clamp instead, via
  `Firmowid.Timetracker.Changes.ClampSessionBoundaries`.
  """

  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidAttribute

  @max_session_seconds 24 * 3600

  @impl true
  def validate(changeset, _opts, _context) do
    start_datetime = Ash.Changeset.get_attribute(changeset, :start_datetime)
    end_datetime = Ash.Changeset.get_attribute(changeset, :end_datetime)

    cond do
      clock_derived_action?(changeset) ->
        :ok

      not boundary_written?(changeset) ->
        :ok

      is_nil(start_datetime) or is_nil(end_datetime) ->
        :ok

      DateTime.diff(end_datetime, start_datetime) > @max_session_seconds ->
        {:error,
         InvalidAttribute.exception(
           field: :end_datetime,
           message: gettext_noop("A session cannot last longer than 24 hours")
         )}

      true ->
        :ok
    end
  end

  # Actions that derive end_datetime from the clock instead of accepting it from
  # the caller.
  defp clock_derived_action?(changeset), do: changeset.action.name in [:stop, :auto_stop]

  # Whether the changeset actually writes a session boundary, as opposed to
  # leaving both untouched. Keeps unrelated edits (title, project) working on
  # rows that predate this rule, which the timetracker UI resubmits in full.
  defp boundary_written?(%Ash.Changeset{action_type: :create}), do: true

  defp boundary_written?(%Ash.Changeset{data: data} = changeset) do
    Ash.Changeset.get_attribute(changeset, :start_datetime) != data.start_datetime or
      Ash.Changeset.get_attribute(changeset, :end_datetime) != data.end_datetime
  end
end
