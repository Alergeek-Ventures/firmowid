defmodule Firmowid.LocalDateTest do
  # The pinned clock is global.
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures

  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.Timetracker

  test "right after Polish midnight the new day is today, also for the first day of a leave" do
    user = user_fixture(%{plan: :przedsiebiorca})
    scope = %Scope{actor: user, tenant: user.member.organization_id}

    # 00:30 on 1 January in Poland.
    Application.put_env(:firmowid, :now, ~U[2024-12-31 23:30:00Z])
    on_exit(fn -> Application.delete_env(:firmowid, :now) end)

    assert LocalDate.today() == ~D[2025-01-01]

    request = fn day ->
      Timetracker.create_leave_request(%{starts_on: day, ends_on: day, reason: :rest},
        scope: scope
      )
    end

    assert {:error, %Ash.Error.Invalid{errors: [%{field: :starts_on}]}} = request.(~D[2024-12-31])
    assert {:ok, %{starts_on: ~D[2025-01-01]}} = request.(~D[2025-01-01])
  end
end
