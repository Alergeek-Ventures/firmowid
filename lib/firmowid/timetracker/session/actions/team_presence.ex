defmodule Firmowid.Timetracker.Session.Actions.TeamPresence do
  @moduledoc """
  Where the organization's active members are on a day: in the office or
  remotely, on accepted leave, or neither.

  A running session tells where its member works now; without one, the
  member's `Firmowid.Timetracker.DayWorkplace` mark for the day does, so
  members who do not track time show up too. The running session wins, as it
  is the more recent and exact fact, and either wins over leave.

  Every member sees it, but members only read their own sessions, marks and
  leave requests, and only administrators list the team. So the team, its
  running sessions, marks and accepted leave are read by the
  `:presence_reader` system actor of the caller's organization, taken from the
  caller's membership rather than the requested tenant. Only names and states
  leave this module, never the sessions or leave reasons.
  """

  alias Ash.Error.Changes.InvalidArgument
  alias Firmowid.Core
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.DayWorkplace

  @type status :: :office | :remote | :leave | :away
  @type presence :: %{name: String.t() | nil, status: status()}

  @doc """
  Lists the active members with their state, the working ones first. The name
  is `nil` for a member who has not set one, so their email stays private.

  Only for the day around today: other days would open coworkers' leave, sick
  leave included, which only administrators see. A day either side leaves room
  for the caller's time zone.
  """
  @spec run(Ash.ActionInput.t(), Ash.Resource.Actions.Implementation.Context.t()) ::
          {:ok, [presence()]} | {:error, Exception.t()}
  def run(%{arguments: %{date: date}}, context) do
    if abs(Date.diff(date, LocalDate.today())) <= 1,
      do: {:ok, presence(date, context)},
      else: {:error, InvalidArgument.exception(field: :date, message: "must be today")}
  end

  defp presence(date, context) do
    org_id = context.actor.member.organization_id
    reader = %Scope{actor: %SystemActor{org_id: org_id, role: :presence_reader}, tenant: org_id}

    marked =
      date
      |> DayWorkplace.list!(scope: reader)
      |> Map.new(&{&1.member_id, &1.is_remote})

    remote_by_member =
      %{running_only: true}
      |> Timetracker.list_sessions!(scope: reader)
      |> Map.new(&{&1.member_id, &1.is_remote == true})
      |> then(&Map.merge(marked, &1))

    on_leave =
      %{status: :accepted, start_date: date, end_date: date}
      |> Timetracker.list_leave_requests!(scope: reader)
      |> MapSet.new(& &1.member_id)

    %{status: :active}
    |> Core.list_users!(scope: reader, load: [:member])
    |> Enum.map(fn %{member: member} ->
      %{
        name: member.name,
        status: status(Map.fetch(remote_by_member, member.id), MapSet.member?(on_leave, member.id))
      }
    end)
    |> Enum.sort_by(&{rank(&1.status), String.downcase(&1.name || "")})
  end

  defp status({:ok, true}, _on_leave?), do: :remote
  defp status({:ok, false}, _on_leave?), do: :office
  defp status(:error, true), do: :leave
  defp status(:error, false), do: :away

  defp rank(:office), do: 0
  defp rank(:remote), do: 1
  defp rank(:leave), do: 2
  defp rank(:away), do: 3
end
