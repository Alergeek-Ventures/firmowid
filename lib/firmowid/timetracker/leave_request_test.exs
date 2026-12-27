defmodule Firmowid.Timetracker.LeaveRequestTest do
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Swoosh.TestAssertions

  alias Ash.Error.Forbidden
  alias Firmowid.Core.Notifiers.InboxChanged
  alias Firmowid.Scope
  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.LeaveRequest

  setup do
    user = user_fixture(%{plan: :przedsiebiorca})
    admin = admin_fixture(%{organization_id: user.member.organization_id})

    employee_scope = %Scope{actor: user, tenant: user.member.organization_id}
    admin_scope = %Scope{actor: admin, tenant: user.member.organization_id}

    %{
      user: user,
      admin: admin,
      employee_scope: employee_scope,
      admin_scope: admin_scope
    }
  end

  defp today, do: Date.utc_today()
  defp days_from_today(n), do: Date.add(today(), n)

  defp create_request!(scope, attrs) do
    attrs =
      Map.merge(
        %{
          starts_on: days_from_today(10),
          ends_on: days_from_today(12),
          reason: :rest
        },
        attrs
      )

    Timetracker.create_leave_request!(attrs, scope: scope)
  end

  describe "read and list authorization" do
    test "employee cannot use list filters to read another user's requests", %{
      user: user,
      admin: admin,
      employee_scope: employee_scope,
      admin_scope: admin_scope
    } do
      own_request = create_request!(employee_scope, %{})
      create_request!(admin_scope, %{})

      assert {:ok, [read_request]} = LeaveRequest.read(scope: employee_scope)
      assert read_request.id == own_request.id

      assert {:ok, [listed_request]} =
               Timetracker.list_leave_requests(%{member_id: user.member.id},
                 scope: employee_scope
               )

      assert listed_request.id == own_request.id

      assert {:ok, []} =
               Timetracker.list_leave_requests(%{member_id: admin.member.id},
                 scope: employee_scope
               )
    end
  end

  describe "overlap prevention on create" do
    test "rejects create that overlaps an accepted request", %{
      employee_scope: employee_scope,
      admin_scope: admin_scope
    } do
      accepted =
        create_request!(employee_scope, %{
          starts_on: days_from_today(20),
          ends_on: days_from_today(25),
          reason: :rest
        })

      assert {:ok, _} = Timetracker.accept_leave_request(accepted.id, scope: admin_scope)

      assert {:error, _} =
               Timetracker.create_leave_request(
                 %{
                   starts_on: days_from_today(23),
                   ends_on: days_from_today(27),
                   reason: :other
                 },
                 scope: employee_scope
               )
    end

    test "rejects create that overlaps a pending request", %{employee_scope: employee_scope} do
      create_request!(employee_scope, %{
        starts_on: days_from_today(20),
        ends_on: days_from_today(25),
        reason: :rest
      })

      assert {:error, _} =
               Timetracker.create_leave_request(
                 %{
                   starts_on: days_from_today(23),
                   ends_on: days_from_today(27),
                   reason: :other
                 },
                 scope: employee_scope
               )
    end

    test "allows adjacent ranges that do not share days", %{
      employee_scope: employee_scope,
      admin_scope: admin_scope
    } do
      accepted =
        create_request!(employee_scope, %{
          starts_on: days_from_today(20),
          ends_on: days_from_today(22),
          reason: :rest
        })

      assert {:ok, _} = Timetracker.accept_leave_request(accepted.id, scope: admin_scope)

      assert {:ok, _} =
               Timetracker.create_leave_request(
                 %{
                   starts_on: days_from_today(23),
                   ends_on: days_from_today(24),
                   reason: :other
                 },
                 scope: employee_scope
               )
    end

    test "allows overlapping a declined request", %{
      user: user,
      employee_scope: employee_scope,
      admin_scope: admin_scope
    } do
      # Seed directly - decline is restricted to leave-category requests,
      # which the create action cannot produce yet.
      declined =
        Ash.Seed.seed!(LeaveRequest, %{
          id: Ash.UUIDv7.generate(),
          member_id: user.member.id,
          organization_id: user.member.organization_id,
          starts_on: days_from_today(20),
          ends_on: days_from_today(25),
          category: :leave,
          reason: :vacation,
          status: :pending
        })

      assert {:ok, _} = Timetracker.decline_leave_request(declined.id, scope: admin_scope)

      assert {:ok, _} =
               Timetracker.create_leave_request(
                 %{
                   starts_on: days_from_today(23),
                   ends_on: days_from_today(27),
                   reason: :other
                 },
                 scope: employee_scope
               )
    end
  end

  test "a decision taken on a page opened before another one is refused and announced to no one",
       %{
         user: user,
         admin_scope: admin_scope
       } do
    InboxChanged.subscribe(user.member.organization_id)
    flush_fixture_emails()

    decide = fn read_earlier, action ->
      read_earlier |> Ash.Changeset.for_update(action, %{}, scope: admin_scope) |> Ash.update()
    end

    for {first, status, second, days} <- [
          {:accept, :accepted, :decline, 20},
          {:decline, :declined, :accept, 30}
        ] do
      # Seeded, as members cannot submit a `:leave` request, the only kind that can be declined.
      request =
        Ash.Seed.seed!(LeaveRequest, %{
          member_id: user.member.id,
          organization_id: user.member.organization_id,
          starts_on: days_from_today(days),
          ends_on: days_from_today(days),
          category: :leave,
          reason: :vacation
        })

      assert {:ok, %{status: ^status}} = decide.(request, first)
      assert_received {:inbox_changed, :company, _node}

      assert {:error, error} = decide.(request, second)
      assert LeaveRequest.already_decided_error?(error)
      assert Timetracker.get_leave_request!(request.id, scope: admin_scope).status == status
      refute_received {:inbox_changed, _kind, _node}
      assert_no_email_sent()
    end
  end

  defp flush_fixture_emails do
    receive do
      {:email, _email} -> flush_fixture_emails()
    after
      0 -> :ok
    end
  end

  describe "create_with_upload" do
    test "lets a member file their own request with an attachment", %{
      user: user,
      employee_scope: employee_scope
    } do
      upload_path = Briefly.create!(extname: ".pdf")
      File.write!(upload_path, "%PDF-1.4 sick note #{System.unique_integer()}")

      assert {:ok, request} =
               Timetracker.create_leave_request_with_upload(
                 %{
                   starts_on: days_from_today(10),
                   ends_on: days_from_today(11),
                   reason: :indisposition,
                   upload_path: upload_path,
                   upload_filename: "zwolnienie.pdf"
                 },
                 scope: employee_scope
               )

      assert request.member_id == user.member.id
      assert request.blob_id
    end
  end

  describe "plan gate" do
    test "a plan without leave requests refuses everyone, admins included, and a plan with them does not" do
      free_admin = admin_fixture()
      free_scope = %Scope{actor: free_admin, tenant: free_admin.member.organization_id}
      free_employee = user_in_org_fixture(free_admin.member.organization_id)

      free_employee_scope = %Scope{
        actor: free_employee,
        tenant: free_admin.member.organization_id
      }

      attrs = %{starts_on: days_from_today(10), ends_on: days_from_today(11), reason: :rest}

      assert {:error, %Forbidden{}} = Timetracker.create_leave_request(attrs, scope: free_scope)

      assert {:error, %Forbidden{}} =
               Timetracker.create_leave_request(attrs, scope: free_employee_scope)

      paid_admin = admin_fixture(%{plan: :przedsiebiorca})
      paid_scope = %Scope{actor: paid_admin, tenant: paid_admin.member.organization_id}
      assert {:ok, _request} = Timetracker.create_leave_request(attrs, scope: paid_scope)

      # A user of another organization gets no access through this organization's plan.
      outsider = user_fixture(%{plan: :przedsiebiorca})

      assert {:error, %Forbidden{}} =
               Timetracker.create_leave_request(attrs,
                 scope: %Scope{actor: outsider, tenant: paid_admin.member.organization_id}
               )
    end
  end

  describe "create action input" do
    test "only accepts absence reasons", %{employee_scope: employee_scope} do
      assert {:ok, request} =
               Timetracker.create_leave_request(
                 %{
                   starts_on: days_from_today(30),
                   ends_on: days_from_today(30),
                   reason: :rest
                 },
                 scope: employee_scope
               )

      assert request.category == :absence
      assert request.reason == :rest
      assert request.status == :pending

      assert {:error, _} =
               Timetracker.create_leave_request(
                 %{
                   starts_on: days_from_today(32),
                   ends_on: days_from_today(32),
                   reason: :vacation
                 },
                 scope: employee_scope
               )
    end

    test "publishes the requestable reasons in the MCP tool schema" do
      tool =
        Timetracker
        |> AshAi.Info.tools()
        |> Enum.find(&(&1.name == :create_leave_request))
        |> then(&%{&1 | domain: Timetracker, action: Ash.Resource.Info.action(&1.resource, &1.action)})

      schema = AshAi.Tool.Schema.for_tool(tool)

      assert get_in(schema, ["properties", "input", "properties", "reason", "enum"]) == [
               "indisposition",
               "rest",
               "other"
             ]

      refute Map.has_key?(get_in(schema, ["properties", "input", "properties"]), "upload_path")

      refute Map.has_key?(
               get_in(schema, ["properties", "input", "properties"]),
               "upload_filename"
             )
    end
  end

  describe "accepted_leave_days_for_year" do
    test "clamps requests that span year boundaries", %{
      user: user,
      admin_scope: admin_scope
    } do
      # A fixed year: January 1-3 2026 is Thursday to Saturday, so two working days.
      year = 2026
      year_start = Date.new!(year, 1, 1)
      prev_year_end = Date.add(year_start, -2)

      # Seed across year boundary - bypass create validations (starts_on >= today).
      Ash.Seed.seed!(LeaveRequest, %{
        id: Ash.UUIDv7.generate(),
        member_id: user.member.id,
        organization_id: user.member.organization_id,
        starts_on: prev_year_end,
        ends_on: Date.add(year_start, 2),
        category: :absence,
        reason: :rest,
        status: :accepted
      })

      loaded =
        Ash.load!(user.member, [accepted_leave_days_for_year: %{year: year}], scope: admin_scope)

      # Jan 1..Jan 3 inclusive = 2 days in the selected year (exclude weekends)
      assert loaded.accepted_leave_days_for_year == 2
    end
  end

  describe "years_with_leave_requests/2" do
    test "lists years for an employee", %{
      user: user,
      employee_scope: employee_scope,
      admin_scope: admin_scope
    } do
      request = create_request!(employee_scope, %{})
      assert {:ok, _} = Timetracker.accept_leave_request(request.id, scope: admin_scope)

      # Near the year end the request can reach into the next year.
      expected_years = Enum.uniq([request.ends_on.year, request.starts_on.year])

      assert Timetracker.years_with_leave_requests(user.member.id, admin_scope) == expected_years
    end
  end

  describe "list_current_user/1" do
    test "only returns the acting user's requests", %{user: user, employee_scope: employee_scope} do
      own_request = create_request!(employee_scope, %{})
      other_user = user_in_org_fixture(user.member.organization_id)
      other_scope = %Scope{actor: other_user, tenant: user.member.organization_id}

      _other_request =
        create_request!(other_scope, %{
          starts_on: days_from_today(30),
          ends_on: days_from_today(32)
        })

      assert [request] = Timetracker.list_current_user_leave_requests!(scope: employee_scope)
      assert request.id == own_request.id
    end
  end
end
