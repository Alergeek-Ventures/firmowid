defmodule Firmowid.Timetracker.SessionTest do
  # "overlap prevention" commits an organization and users outside the sandbox
  # (`Sandbox.unboxed_run`) until its `on_exit`. Concurrent tests that list
  # organizations or users would see them, so the module runs after all async ones.
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.TimetrackerFixtures

  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias Ecto.Adapters.SQL.Sandbox
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.Session

  setup do
    user = user_fixture()
    project = project_fixture(%{organization_id: user.member.organization_id})
    user_project_fixture(user.id, project.id, user.member.organization_id)

    scope = %Scope{
      actor: user,
      tenant: user.member.organization_id
    }

    %{user: user, project: project, scope: scope}
  end

  describe "create/2" do
    test "creates a session with valid params", %{user: user, project: project, scope: scope} do
      {:ok, session} =
        Session.create(
          %{
            title: "Working on feature",
            project_id: project.id,
            member_id: user.member.id,
            start_datetime: ~U[2025-04-01 09:00:00Z]
          },
          scope: scope
        )

      assert session.title == "Working on feature"
      assert session.project_id == project.id
      assert session.member_id == user.member.id
      assert is_nil(session.end_datetime)
    end

    test "creates a session with end_datetime", %{user: user, project: project, scope: scope} do
      {:ok, session} =
        Session.create(
          %{
            title: "Completed task",
            project_id: project.id,
            member_id: user.member.id,
            start_datetime: ~U[2025-04-01 09:00:00Z],
            end_datetime: ~U[2025-04-01 10:00:00Z]
          },
          scope: scope
        )

      assert session.end_datetime == ~U[2025-04-01 10:00:00Z]
    end

    test "normalizes explicit boundaries to minutes", %{
      user: user,
      project: project,
      scope: scope
    } do
      {:ok, session} =
        Session.create(
          %{
            title: "Completed task",
            project_id: project.id,
            member_id: user.member.id,
            start_datetime: ~U[2025-04-01 09:00:42Z],
            end_datetime: ~U[2025-04-01 10:00:17Z]
          },
          scope: scope
        )

      assert session.start_datetime == ~U[2025-04-01 09:00:00Z]
      assert session.end_datetime == ~U[2025-04-01 10:00:00Z]
    end

    test "rejects session with end before start", %{user: user, project: project, scope: scope} do
      assert {:error, _} =
               Session.create(
                 %{
                   title: "Bad times",
                   project_id: project.id,
                   member_id: user.member.id,
                   start_datetime: ~U[2025-04-01 10:00:00Z],
                   end_datetime: ~U[2025-04-01 09:00:00Z]
                 },
                 scope: scope
               )
    end
  end

  describe "start/2" do
    test "starts a session for a member of any role assigned to the project", %{user: user} do
      organization_id = user.member.organization_id
      project = project_fixture(%{organization_id: organization_id})

      for role <- [:invoicing, :accountant] do
        member_user = user_in_org_fixture(organization_id, %{role: role})
        user_project_fixture(member_user.id, project.id, organization_id)
        scope = %Scope{actor: member_user, tenant: organization_id}

        assert {:ok, session} =
                 Session.start(%{title: "Running", project_id: project.id}, scope: scope)

        assert session.member_id == member_user.member.id
      end
    end
  end

  describe "overlaps named to the member" do
    setup %{user: user, project: project} do
      for {title, start_datetime, end_datetime} <- [
            {"Morning", ~U[2026-03-10 08:00:00Z], ~U[2026-03-10 10:00:00Z]},
            {"Midday", ~U[2026-03-10 10:00:00Z], ~U[2026-03-10 12:00:00Z]}
          ],
          into: %{} do
        {title,
         session_fixture(%{
           user_id: user.id,
           project_id: project.id,
           organization_id: user.member.organization_id,
           title: title,
           start_datetime: start_datetime,
           end_datetime: end_datetime
         })}
      end
    end

    test "start/2 rejects a start inside a finished session", %{project: project, scope: scope} do
      attrs = %{title: "Afternoon", project_id: project.id}

      assert {:error, %Invalid{} = error} =
               Session.start(Map.put(attrs, :start_datetime, ~U[2026-03-10 11:00:00Z]),
                 scope: scope
               )

      assert Exception.message(error) =~ ~r/overlaps existing sessions: .*Midday/

      assert {:ok, %{end_datetime: nil}} =
               Session.start(Map.put(attrs, :start_datetime, ~U[2026-03-10 12:00:00Z]),
                 scope: scope
               )
    end

    test "edit_current_user_session/2 rejects a boundary inside another session", %{
      "Morning" => morning,
      scope: scope
    } do
      assert {:error, %Invalid{} = error} =
               Session.edit_current_user_session(
                 %{id: morning.id, end_datetime: ~U[2026-03-10 10:30:00Z]},
                 scope: scope
               )

      message = Exception.message(error)
      assert message =~ ~r/overlaps existing sessions: .*Midday/
      refute message =~ morning.id

      assert {:ok, %{end_datetime: ~U[2026-03-10 09:30:00Z]}} =
               Session.edit_current_user_session(
                 %{id: morning.id, end_datetime: ~U[2026-03-10 09:30:00Z]},
                 scope: scope
               )
    end
  end

  describe "stop/2" do
    test "stops a running session by setting end_datetime", %{
      project: project,
      scope: scope
    } do
      {:ok, session} =
        Session.start(
          %{
            title: "Running",
            project_id: project.id
          },
          scope: scope
        )

      assert is_nil(session.end_datetime)

      {:ok, stopped} = Session.stop(session, scope: scope)

      assert stopped.start_datetime.second == 0
      assert stopped.end_datetime.second == 0
    end

    test "leaves a session that has already ended untouched", %{
      user: user,
      project: project,
      scope: scope
    } do
      start_datetime =
        DateTime.utc_now() |> DateTime.shift(hour: -2) |> DateTime.truncate(:second)

      {:ok, running} =
        Session.create(
          %{
            title: "Running",
            project_id: project.id,
            member_id: user.member.id,
            start_datetime: start_datetime
          },
          scope: scope
        )

      {:ok, stopped} = Session.stop(running, scope: scope)
      end_datetime = DateTime.shift(stopped.start_datetime, minute: 30)
      {:ok, _edited} = Session.update(stopped, %{end_datetime: end_datetime}, scope: scope)

      assert {:error, _stale} = Session.stop(running, scope: scope)
      assert Ash.reload!(running, scope: scope).end_datetime == end_datetime
    end

    test "stops a running session in a month whose hours record is submitted, which stays locked otherwise",
         %{user: user, project: project, scope: scope} do
      {:ok, session} =
        Session.create(
          %{
            title: "Running",
            project_id: project.id,
            member_id: user.member.id,
            start_datetime: DateTime.utc_now()
          },
          scope: scope
        )

      seed_submitted_hours_record!(user, LocalDate.of(session.start_datetime))

      assert {:error, %Forbidden{}} =
               Session.update(session, %{title: "Renamed"}, scope: scope)

      assert {:ok, stopped} = Session.stop(session, scope: scope)
      assert stopped.end_datetime
      assert {:error, %Forbidden{}} = Session.stop(stopped, scope: scope)
      assert {:error, %Forbidden{}} = Session.destroy(stopped, scope: scope)
    end
  end

  describe "stop_current/1" do
    test "stops the actor's running session without a client-supplied id", %{
      user: user,
      project: project,
      scope: scope
    } do
      {:ok, session} =
        Session.create(
          %{
            title: "Running",
            project_id: project.id,
            member_id: user.member.id,
            start_datetime: DateTime.utc_now()
          },
          scope: scope
        )

      {:ok, stopped} = Session.stop_current(scope: scope)

      assert stopped.id == session.id
      assert stopped.end_datetime
      assert is_nil(Session.get_current!(scope: scope))
    end

    test "returns nil when the actor has no running session", %{scope: scope} do
      assert {:ok, nil} = Session.stop_current(scope: scope)
    end
  end

  describe "MCP session reads" do
    test "load the linked project for previous and current sessions", %{
      user: user,
      project: project,
      scope: scope
    } do
      completed_session =
        session_fixture(%{
          user_id: user.id,
          project_id: project.id,
          organization_id: user.member.organization_id,
          start_datetime: ~U[2025-04-01 09:00:00Z],
          end_datetime: ~U[2025-04-01 10:00:00Z]
        })

      current_session =
        session_fixture(%{
          user_id: user.id,
          project_id: project.id,
          organization_id: user.member.organization_id
        })

      assert [listed_current, listed_completed] = Session.list_user_sessions!(scope: scope)
      assert listed_current.id == current_session.id
      assert listed_completed.id == completed_session.id
      assert listed_current.project.name == project.name
      assert listed_completed.project.name == project.name

      assert %{id: current_id, project: %{id: project_id, name: project_name}} =
               Session.get_current!(scope: scope)

      assert current_id == current_session.id
      assert project_id == project.id
      assert project_name == project.name
    end
  end

  describe "update/3" do
    test "updates session title", %{user: user, project: project, scope: scope} do
      session =
        session_fixture(%{
          user_id: user.id,
          project_id: project.id,
          title: "Old Title",
          organization_id: user.member.organization_id
        })

      {:ok, updated} = Session.update(session, %{title: "New Title"}, scope: scope)

      assert updated.title == "New Title"
    end

    test "normalizes legacy second-precision boundaries when editing", %{
      user: user,
      project: project,
      scope: scope
    } do
      session =
        session_fixture(%{
          user_id: user.id,
          project_id: project.id,
          organization_id: user.member.organization_id
        })

      Repo.query!(
        """
        UPDATE sessions
        SET start_datetime = '2025-04-01 09:00:42Z', end_datetime = '2025-04-01 10:00:17Z'
        WHERE id::text = $1
        """,
        [session.id]
      )

      session = Repo.get!(Session, session.id)

      {:ok, updated} = Session.update(session, %{title: "Edited legacy session"}, scope: scope)

      assert updated.start_datetime == ~U[2025-04-01 09:00:00Z]
      assert updated.end_datetime == ~U[2025-04-01 10:00:00Z]
    end

    test "keeps adjacent sessions editable with minute-only boundaries", %{
      user: user,
      project: project,
      scope: scope
    } do
      first_session =
        session_fixture(%{
          user_id: user.id,
          project_id: project.id,
          title: "First",
          start_datetime: ~U[2025-04-01 09:00:42Z],
          end_datetime: ~U[2025-04-01 10:00:17Z],
          organization_id: user.member.organization_id
        })

      second_session =
        session_fixture(%{
          user_id: user.id,
          project_id: project.id,
          title: "Second",
          start_datetime: ~U[2025-04-01 10:00:00Z],
          end_datetime: ~U[2025-04-01 11:00:00Z],
          organization_id: user.member.organization_id
        })

      {:ok, updated} =
        Session.update(
          second_session,
          %{
            title: "Edited second",
            start_datetime: ~U[2025-04-01 10:00:00Z],
            end_datetime: ~U[2025-04-01 11:00:00Z]
          },
          scope: scope
        )

      assert first_session.end_datetime == updated.start_datetime
      assert updated.title == "Edited second"
    end
  end

  describe "edit_current_user_session/2" do
    test "updates the acting user's running session", %{
      user: user,
      project: project,
      scope: scope
    } do
      session =
        session_fixture(%{
          user_id: user.id,
          project_id: project.id,
          organization_id: user.member.organization_id
        })

      assert {:ok, updated} =
               Session.edit_current_user_session(%{id: session.id, title: "Updated"},
                 scope: scope
               )

      assert updated.title == "Updated"
      assert {:ok, current_session} = Session.current_session(session.id, scope: scope)
      assert current_session.id == session.id
    end

    test "does not let an admin edit another user's session", %{user: user, project: project} do
      session =
        session_fixture(%{
          user_id: user.id,
          project_id: project.id,
          organization_id: user.member.organization_id
        })

      admin = admin_fixture(%{organization_id: user.member.organization_id})
      admin_scope = %Scope{actor: admin, tenant: user.member.organization_id}

      assert {:error, _} =
               Session.edit_current_user_session(%{id: session.id, title: "Unauthorized"},
                 scope: admin_scope
               )

      assert Timetracker.get_session_by_id!(session.id,
               scope: %Scope{actor: user, tenant: user.member.organization_id}
             ).title == "Test Session"
    end
  end

  test "exposes self-scoped session and leave tools" do
    tool_names = Timetracker |> AshAi.Info.tools() |> Enum.map(& &1.name)

    assert :start_session in tool_names
    assert :edit_session in tool_names
    assert :list_leave_requests in tool_names
    assert :create_leave_request in tool_names
  end

  describe "destroy/2" do
    test "deletes a session", %{user: user, project: project, scope: scope} do
      session =
        session_fixture(%{
          user_id: user.id,
          project_id: project.id,
          organization_id: user.member.organization_id
        })

      assert :ok = Session.destroy(session, scope: scope)
      assert is_nil(Repo.get(Session, session.id))
    end
  end

  describe "overlap prevention" do
    @tag capture_log: true
    test "does not double hourly salary through independently committed overlapping sessions" do
      parent = self()

      {owner, user, scope, project, salary} =
        fn ->
          Sandbox.unboxed_run(Repo, fn ->
            owner = admin_fixture()
            user = user_fixture(%{organization_id: owner.member.organization_id})
            scope = Scope.new!(user, user.member.organization_id)

            project =
              Ash.Seed.seed!(Firmowid.Timetracker.Project, %{
                name: "Concurrent hours",
                organization_id: scope.tenant
              })

            Ash.Seed.seed!(Firmowid.Timetracker.ProjectUser, %{
              project_id: project.id,
              member_id: user.member.id,
              organization_id: scope.tenant
            })

            salary =
              Ash.Seed.seed!(Firmowid.Payroll.UserSalary, %{
                organization_id: scope.tenant,
                member_id: user.member.id,
                hourly_rate: Decimal.new(100),
                starts_at: ~U[2025-01-01 00:00:00Z]
              })

            {owner, user, scope, project, salary}
          end)
        end
        |> Task.async()
        |> Task.await(10_000)

      on_exit(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          assert {:ok, :ok} =
                   Repo.transaction(fn ->
                     :ok =
                       Firmowid.Core.destroy_user_in_transaction(owner,
                         actor: with_session_claims(owner)
                       )

                     Firmowid.Core.User.destroy!(user, authorize?: false)
                   end)
        end)
      end)

      attrs = %{
        title: "Concurrent hourly work",
        project_id: project.id,
        member_id: user.member.id,
        start_datetime: ~U[2025-04-01 09:00:00Z],
        end_datetime: ~U[2025-04-01 10:00:00Z]
      }

      first =
        Task.async(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            Repo.transaction(fn ->
              session = Session.create!(attrs, scope: scope)
              %{rows: [[backend_pid]]} = Repo.query!("SELECT pg_backend_pid()")
              send(parent, {:session_inserted, self(), backend_pid})

              receive do
                :commit -> session
              after
                10_000 -> raise "session commit barrier timed out"
              end
            end)
          end)
        end)

      assert_receive {:session_inserted, first_pid, first_backend}, 10_000

      second =
        Task.async(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            %{rows: [[backend_pid]]} = Repo.query!("SELECT pg_backend_pid()")
            send(parent, {:session_backend, backend_pid})
            Session.create(attrs, scope: scope)
          end)
        end)

      assert_receive {:session_backend, backend_pid}, 10_000
      refute backend_pid == first_backend
      second_state = await_session_insert(second, backend_pid, 2_000)
      send(first_pid, :commit)
      assert {:ok, _session} = Task.await(first, 10_000)

      second_result =
        case second_state do
          :blocked -> Task.await(second, 10_000)
          {:completed, result} -> result
        end

      persisted = Ash.load!(salary, [monthly_amount: [month: ~D[2025-04-01]]], scope: scope)
      assert persisted.monthly_amount == Money.new!(:PLN, 100)
      assert {:error, _} = second_result
    end

    test "prevents overlapping sessions for the same user", %{
      user: user,
      project: project,
      scope: scope
    } do
      session_fixture(%{
        user_id: user.id,
        project_id: project.id,
        start_datetime: ~U[2025-04-01 00:00:00Z],
        end_datetime: ~U[2025-04-01 01:00:00Z],
        organization_id: user.member.organization_id
      })

      result =
        Session.create(
          %{
            title: "Overlap",
            project_id: project.id,
            member_id: user.member.id,
            start_datetime: ~U[2025-04-01 00:30:00Z],
            end_datetime: ~U[2025-04-01 01:30:00Z]
          },
          scope: scope
        )

      assert {:error, _} = result
    end

    test "prevents overlapping ongoing sessions", %{user: user, project: project, scope: scope} do
      session_fixture(%{
        user_id: user.id,
        project_id: project.id,
        start_datetime: ~U[2025-04-01 00:00:00Z],
        organization_id: user.member.organization_id
      })

      result =
        Session.create(
          %{
            title: "Overlap",
            project_id: project.id,
            member_id: user.member.id,
            start_datetime: ~U[2025-04-01 00:30:00Z]
          },
          scope: scope
        )

      assert {:error, _} = result
    end
  end

  defp await_session_insert(_task, _backend_pid, 0), do: flunk("session insert did not complete or reach its lock")

  defp await_session_insert(task, backend_pid, attempts) do
    case Task.yield(task, 0) do
      {:ok, result} ->
        {:completed, result}

      nil ->
        %{rows: [[blocked]]} =
          Repo.query!("SELECT cardinality(pg_blocking_pids($1)) > 0", [backend_pid])

        if blocked, do: :blocked, else: await_session_insert(task, backend_pid, attempts - 1)
    end
  end

  describe "auto-stop trigger" do
    test "caps a still-running session at start + 12 hours", %{
      user: user,
      project: project,
      scope: scope
    } do
      start_datetime = ~U[2026-03-10 08:00:00Z]

      {:ok, session} =
        Session.create(
          %{
            title: "Running",
            project_id: project.id,
            member_id: user.member.id,
            start_datetime: start_datetime
          },
          scope: scope
        )

      assert is_nil(session.end_datetime)

      AshOban.schedule_and_run_triggers({Session, :auto_stop})

      updated = Ash.reload!(session, scope: scope)

      assert updated.end_datetime == DateTime.shift(start_datetime, hour: 12)
    end

    test "keeps the hours a timer ran into the next month", %{
      user: user,
      project: project,
      scope: scope
    } do
      {:ok, session} =
        Session.create(
          %{
            title: "Running",
            project_id: project.id,
            member_id: user.member.id,
            start_datetime: ~U[2026-08-31 20:00:00Z]
          },
          scope: scope
        )

      AshOban.schedule_and_run_triggers({Session, :auto_stop})

      updated = Ash.reload!(session, scope: scope)

      assert updated.end_datetime == ~U[2026-09-01 08:00:00Z]
    end

    test "ends a session stored with seconds that began in the minute the previous one ended", %{
      user: user,
      project: project,
      scope: scope
    } do
      seed = fn boundaries ->
        Ash.Seed.seed!(
          Session,
          Map.merge(
            %{
              title: "Recorded before minute precision",
              project_id: project.id,
              member_id: user.member.id,
              organization_id: scope.tenant
            },
            boundaries
          )
        )
      end

      seed.(%{start_datetime: ~U[2025-02-12 13:00:00Z], end_datetime: ~U[2025-02-12 13:43:20Z]})
      running = seed.(%{start_datetime: ~U[2025-02-12 13:43:37Z]})

      AshOban.schedule_and_run_triggers({Session, :auto_stop})

      stopped = Ash.reload!(running, scope: scope)

      assert stopped.start_datetime == ~U[2025-02-12 13:43:37Z]
      assert stopped.end_datetime == ~U[2025-02-13 01:43:00Z]
    end

    test "no-ops when session is already stopped", %{project: project, scope: scope} do
      {:ok, session} =
        Session.start(%{title: "Running", project_id: project.id}, scope: scope)

      {:ok, stopped} = Session.stop(session, scope: scope)

      AshOban.schedule_and_run_triggers({Session, :auto_stop})

      reloaded = Ash.reload!(stopped, scope: scope)
      assert reloaded.end_datetime == stopped.end_datetime
    end

    test "leaves a session whose start moved after the trigger read it", %{
      user: user,
      project: project,
      scope: scope
    } do
      {:ok, read_by_trigger} =
        Session.create(
          %{
            title: "Running",
            project_id: project.id,
            member_id: user.member.id,
            start_datetime: ~U[2026-03-10 08:00:00Z]
          },
          scope: scope
        )

      {:ok, _moved} =
        Session.update(read_by_trigger, %{start_datetime: ~U[2026-03-10 07:00:00Z]}, scope: scope)

      auto_stopper = %Firmowid.SystemActor{org_id: nil, role: :session_auto_stopper}

      assert {:error, %Invalid{errors: [%Ash.Error.Changes.StaleRecord{}]}} =
               Session.auto_stop(read_by_trigger, actor: auto_stopper, tenant: scope.tenant)

      assert is_nil(Ash.reload!(read_by_trigger, scope: scope).end_datetime)
    end
  end

  # Poland is an hour ahead of UTC on 1 December and two on 1 September.
  for first_day <- [~D[2026-12-01], ~D[2026-09-01]] do
    describe "the night into #{first_day} in Poland" do
      setup %{user: user, project: project, scope: scope} do
        midnight = LocalDate.start_of(unquote(Macro.escape(first_day)))

        create = fn from_minutes, to_minutes ->
          Session.create(
            %{
              title: "Night",
              project_id: project.id,
              member_id: user.member.id,
              start_datetime: DateTime.shift(midnight, minute: from_minutes),
              end_datetime: DateTime.shift(midnight, minute: to_minutes)
            },
            scope: scope
          )
        end

        %{create: create, midnight: midnight, this_month: unquote(Macro.escape(first_day))}
      end

      test "a session counts whole towards the month it started in", %{
        user: user,
        scope: scope,
        create: create,
        this_month: this_month
      } do
        last_month = Date.shift(this_month, month: -1)

        # 22:00-00:10, then 00:10-3:00.
        assert {:ok, _evening} = create.(-120, 10)
        assert {:ok, _after_midnight} = create.(10, 180)

        assert Session.month_duration!(last_month, scope: scope) == 130 * 60
        assert Session.month_duration!(this_month, scope: scope) == 170 * 60

        assert %{member_id: user.member.id}
               |> Timetracker.months_with_sessions(scope)
               |> Enum.map(&NaiveDateTime.to_date/1) == [this_month, last_month]
      end

      test "last month's submitted hours record locks only what started before midnight", %{
        user: user,
        scope: scope,
        create: create,
        midnight: midnight,
        this_month: this_month
      } do
        {:ok, evening} = create.(-120, 10)
        seed_submitted_hours_record!(user, Date.shift(this_month, month: -1))

        assert {:ok, after_midnight} = create.(10, 180)
        assert %{lockdown: true} = Ash.load!(evening, :lockdown, scope: scope)
        assert %{lockdown: false} = Ash.load!(after_midnight, :lockdown, scope: scope)

        assert {:error, %Forbidden{}} = create.(-180, -150)

        # Nor can the new month's session move back before midnight.
        assert {:error, %Forbidden{}} =
                 Session.update(
                   after_midnight,
                   %{start_datetime: DateTime.shift(midnight, minute: -5)},
                   scope: scope
                 )
      end
    end
  end

  describe "duration limit" do
    test "rejects a session longer than 24 hours", %{user: user, project: project, scope: scope} do
      assert {:error, %Invalid{errors: [reason]}} =
               Session.create(
                 %{
                   title: "Too long",
                   project_id: project.id,
                   member_id: user.member.id,
                   start_datetime: ~U[2026-09-10 09:00:00Z],
                   end_datetime: ~U[2026-09-11 09:01:00Z]
                 },
                 scope: scope
               )

      assert reason.field == :end_datetime
    end
  end

  defp seed_submitted_hours_record!(user, date) do
    organization_id = user.member.organization_id

    blob =
      Ash.Seed.seed!(Firmowid.Blobs.Blob, %{
        blob_path: "/test/path/hours_record_#{System.unique_integer([:positive])}.pdf",
        blob_checksum: "hr-checksum-#{System.unique_integer([:positive])}",
        original_filename: "hours_record.pdf",
        organization_id: organization_id
      })

    Ash.Seed.seed!(Firmowid.Timetracker.HoursRecord, %{
      member_id: user.member.id,
      blob_id: blob.id,
      month: date.month,
      year: date.year,
      number_of_hours: 160,
      organization_id: organization_id
    })
  end
end
