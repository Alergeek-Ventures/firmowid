defmodule Firmowid.Payroll.UserEmploymentContractTest do
  use Firmowid.DataCase, async: true

  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures
  import Swoosh.TestAssertions

  alias Ash.Error.Forbidden
  alias Firmowid.Blobs.Blob
  alias Firmowid.Payroll
  alias Firmowid.Payroll.UserEmploymentContract
  alias Firmowid.Payroll.Workers.EmployeeReminderWorker
  alias Firmowid.Payroll.Workers.EmploymentContractEmailWorker
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Test.Support.AuthEmailHelpers

  setup do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id)
    org_id = admin.member.organization_id

    %{
      admin: admin,
      employee: employee,
      org_id: org_id,
      admin_scope: scope(admin),
      employee_scope: scope(employee),
      processor_scope: processor_scope(org_id)
    }
  end

  describe "read and list authorization" do
    test "employee reads only their own contracts even when listing another user", %{
      admin: admin,
      employee: employee,
      employee_scope: employee_scope,
      processor_scope: processor_scope
    } do
      own_contract = contract_fixture!(employee, processor_scope, %{})
      contract_fixture!(admin, processor_scope, %{})

      assert {:ok, [read_contract]} = UserEmploymentContract.read(scope: employee_scope)
      assert read_contract.id == own_contract.id
      assert {:ok, [listed_contract]} = Payroll.list_employment_contracts(scope: employee_scope)
      assert listed_contract.id == own_contract.id

      assert {:ok, []} =
               Payroll.list_employment_contracts(%{member_id: admin.member.id},
                 scope: employee_scope
               )

      assert {:ok, fetched_contract} =
               Payroll.get_employment_contract(own_contract.id, scope: employee_scope)

      assert fetched_contract.id == own_contract.id
    end

    test "organization cleanup keeps list access without gaining framework read access", %{
      employee: employee,
      org_id: org_id,
      processor_scope: processor_scope
    } do
      contract = contract_fixture!(employee, processor_scope, %{})

      cleanup_scope = %Scope{
        actor: %SystemActor{org_id: org_id, role: :organization_cleanup},
        tenant: org_id
      }

      assert {:ok, [listed_contract]} = Payroll.list_employment_contracts(scope: cleanup_scope)
      assert listed_contract.id == contract.id
      assert {:ok, []} = UserEmploymentContract.read(scope: cleanup_scope)
    end
  end

  describe "remind_employee/3" do
    test "an admin's reminder of a contract goes out once in a few days, while it waits for the signature",
         %{
           employee: employee,
           org_id: org_id,
           admin_scope: admin_scope,
           employee_scope: employee_scope,
           processor_scope: processor_scope
         } do
      contract = contract_fixture!(employee, processor_scope, %{})

      assert {:error, %Forbidden{}} =
               Payroll.remind_employee(:contract, contract.id, scope: employee_scope)

      Oban.Testing.with_testing_mode(:manual, fn ->
        assert {:ok, :sent} = Payroll.remind_employee(:contract, contract.id, scope: admin_scope)

        assert {:ok, :sent_recently} =
                 Payroll.remind_employee(:contract, contract.id, scope: admin_scope)

        assert [_job] = all_enqueued(worker: EmployeeReminderWorker)
      end)

      args = %{about: "contract", record_id: contract.id, organization_id: org_id}
      assert {:ok, [email]} = perform_job(EmployeeReminderWorker, args)
      assert email.to == [{"", to_string(employee.email)}]

      Payroll.submit_signed!(contract, signed_upload_path!(), "signed.pdf", scope: employee_scope)
      assert :ok = perform_job(EmployeeReminderWorker, args)
    end

    test "a reminder of the account number goes out only while it is missing", %{
      employee: employee,
      org_id: org_id
    } do
      args = %{about: "payout_details", record_id: employee.member.id, organization_id: org_id}

      assert {:ok, [email]} = perform_job(EmployeeReminderWorker, args)
      assert email.to == [{"", to_string(employee.email)}]

      employee.member
      |> Ash.Changeset.for_update(:update_profile, %{}, scope: scope(employee))
      |> Ash.Changeset.force_change_attribute(
        :bank_account_number,
        "PL61109010140000071219812874"
      )
      |> Ash.update!()

      assert :ok = perform_job(EmployeeReminderWorker, args)
    end
  end

  describe "add_by_hand" do
    test "takes effect without an email, keeps the bank account and adds no second rate", %{
      employee: employee,
      admin_scope: admin_scope,
      employee_scope: employee_scope
    } do
      account = "PL61109010140000071219812874"
      Ash.Seed.update!(employee.member, %{bank_account_number: account})

      attrs = %{
        member_id: employee.member.id,
        contract_type: :uz,
        hourly_rate: 80,
        starts_at: Date.utc_today()
      }

      assert {:error, %Forbidden{}} =
               Payroll.add_employment_contract_by_hand(attrs, scope: employee_scope)

      Oban.Testing.with_testing_mode(:manual, fn ->
        current = Payroll.add_employment_contract_by_hand!(attrs, scope: admin_scope)
        assert current.status == :active
        assert current.blob_id == nil

        upcoming =
          Payroll.add_employment_contract_by_hand!(
            %{attrs | hourly_rate: 90, starts_at: Date.add(Date.utc_today(), 30)},
            scope: admin_scope
          )

        assert upcoming.status == :signed
        refute_enqueued(worker: EmploymentContractEmailWorker)
      end)

      assert Ash.reload!(employee.member, scope: admin_scope).bank_account_number == account

      assert [%{hourly_rate: rate}] =
               Payroll.list_salaries!(%{member_id: employee.member.id}, scope: admin_scope)

      assert Decimal.equal?(rate, 80)
    end
  end

  describe "submit_signed/3 activation" do
    test "activates contract when starts_at is today or in the past", %{
      employee: employee,
      employee_scope: employee_scope,
      processor_scope: processor_scope
    } do
      contract =
        contract_fixture!(employee, processor_scope, %{
          starts_at: Date.utc_today(),
          status: :pending_signature
        })

      assert {:ok, updated} =
               Payroll.submit_signed(
                 contract,
                 signed_upload_path!(),
                 "signed.pdf",
                 scope: employee_scope
               )

      assert updated.status == :active
    end

    test "keeps contract signed when starts_at is in the future", %{
      employee: employee,
      employee_scope: employee_scope,
      processor_scope: processor_scope
    } do
      contract =
        contract_fixture!(employee, processor_scope, %{
          starts_at: Date.add(Date.utc_today(), 30),
          status: :pending_signature
        })

      assert {:ok, updated} =
               Payroll.submit_signed(
                 contract,
                 signed_upload_path!(),
                 "signed.pdf",
                 scope: employee_scope
               )

      assert updated.status == :signed
    end
  end

  describe "activate/2" do
    test "allows admin and document_blob_processor to activate contract", %{
      employee: employee,
      admin_scope: admin_scope,
      processor_scope: processor_scope
    } do
      contract_for_admin =
        contract_fixture!(employee, processor_scope, %{
          starts_at: Date.add(Date.utc_today(), 10),
          status: :signed
        })

      assert {:ok, activated} = Payroll.activate(contract_for_admin, scope: admin_scope)
      assert activated.status == :active

      contract_for_processor =
        contract_fixture!(employee, processor_scope, %{
          starts_at: Date.add(Date.utc_today(), 1),
          status: :signed
        })

      assert {:ok, activated} = Payroll.activate(contract_for_processor, scope: processor_scope)
      assert activated.status == :active
    end
  end

  describe "nightly activation" do
    test "activates due signed contracts of every organization and emails nobody", %{
      employee: employee,
      processor_scope: processor_scope
    } do
      other_employee = user_in_org_fixture(admin_fixture().member.organization_id)
      other_scope = processor_scope(other_employee.member.organization_id)
      today = Date.utc_today()

      due_today = contract_with_status!(employee, processor_scope, :signed, today)
      overdue = contract_with_status!(other_employee, other_scope, :signed, Date.add(today, -40))
      upcoming = contract_with_status!(employee, processor_scope, :signed, Date.add(today, 1))

      unsigned =
        contract_with_status!(employee, processor_scope, :pending_signature, Date.add(today, -1))

      AuthEmailHelpers.drain_sent_emails()

      AshOban.schedule_and_run_triggers({UserEmploymentContract, :activate_signed_contracts})

      assert Ash.reload!(due_today, scope: processor_scope).status == :active
      assert Ash.reload!(overdue, scope: other_scope).status == :active
      assert Ash.reload!(upcoming, scope: processor_scope).status == :signed
      assert Ash.reload!(unsigned, scope: processor_scope).status == :pending_signature
      refute_email_sent()
    end

    test "refuses the read across organizations to everyone else", %{admin_scope: admin_scope} do
      assert {:error, %Forbidden{}} = UserEmploymentContract.read_global(scope: admin_scope)
      assert {:error, %Forbidden{}} = UserEmploymentContract.read_global(actor: nil)
    end
  end

  describe "email notifications" do
    test "submit_signed enqueues admin notification job", %{
      employee: employee,
      employee_scope: employee_scope,
      org_id: org_id,
      processor_scope: processor_scope
    } do
      contract =
        contract_fixture!(employee, processor_scope, %{
          starts_at: Date.add(Date.utc_today(), 30),
          status: :pending_signature
        })

      Oban.Testing.with_testing_mode(:manual, fn ->
        assert {:ok, _contract} =
                 Payroll.submit_signed(
                   contract,
                   signed_upload_path!(),
                   "signed.pdf",
                   scope: employee_scope
                 )

        assert_enqueued(
          worker: AshOban.Signals.Worker,
          args: %{
            "listener" => "notify_admins",
            "payload" => %{"contract_id" => contract.id, "organization_id" => org_id}
          }
        )
      end)
    end

    test "create pending_signature enqueues employee email", %{
      employee: employee,
      org_id: org_id,
      processor_scope: processor_scope
    } do
      Oban.Testing.with_testing_mode(:manual, fn ->
        contract =
          contract_fixture!(employee, processor_scope, %{
            starts_at: Date.utc_today(),
            status: :pending_signature
          })

        assert_enqueued(
          worker: EmploymentContractEmailWorker,
          args: %{
            "contract_id" => contract.id,
            "organization_id" => org_id
          }
        )
      end)
    end

    test "skips the employee email when the member has no account", %{
      employee: employee,
      org_id: org_id,
      processor_scope: processor_scope
    } do
      contract =
        Oban.Testing.with_testing_mode(:manual, fn ->
          contract_fixture!(employee, processor_scope, %{
            starts_at: Date.utc_today(),
            status: :pending_signature
          })
        end)

      Ash.Seed.update!(employee.member, %{user_id: nil})
      AuthEmailHelpers.drain_sent_emails()

      capture_log(fn ->
        assert :ok =
                 perform_job(EmploymentContractEmailWorker, %{
                   "contract_id" => contract.id,
                   "organization_id" => org_id
                 })
      end)

      refute_email_sent()
    end
  end

  describe "update/2 policies" do
    test "admin can update contract details, employee cannot", %{
      admin: admin,
      employee: employee,
      admin_scope: admin_scope,
      employee_scope: employee_scope,
      processor_scope: processor_scope
    } do
      contract =
        contract_fixture!(employee, processor_scope, %{
          starts_at: Date.utc_today(),
          status: :pending_signature,
          position: "Developer"
        })

      assert {:ok, updated} =
               Payroll.update_employment_contract(
                 contract,
                 %{position: "Lead Developer"},
                 scope: admin_scope,
                 actor: admin
               )

      assert updated.position == "Lead Developer"

      assert {:error, %Forbidden{}} =
               Payroll.update_employment_contract(
                 updated,
                 %{position: "Hacker"},
                 scope: employee_scope,
                 actor: employee
               )
    end
  end

  defp scope(actor) do
    %Scope{actor: actor, tenant: actor.member.organization_id}
  end

  defp processor_scope(org_id) do
    %Scope{
      actor: %SystemActor{org_id: org_id, role: :document_blob_processor},
      tenant: org_id
    }
  end

  defp contract_fixture!(employee, processor_scope, attrs) do
    blob = blob_fixture!(employee.member.organization_id)

    defaults = %{
      member_id: employee.member.id,
      starts_at: Date.utc_today(),
      salary: Money.new!(:PLN, Decimal.new("100")),
      blob_id: blob.id,
      status: :pending_signature,
      contract_type: :uop,
      position: "Developer"
    }

    attrs = Map.merge(defaults, attrs)

    Payroll.create_employment_contract!(attrs, scope: processor_scope)
  end

  # Creating a signed contract that already started activates it at once.
  defp contract_with_status!(employee, processor_scope, status, starts_at) do
    employee
    |> contract_fixture!(processor_scope, %{starts_at: Date.add(starts_at, 100), status: status})
    |> Ash.Seed.update!(%{starts_at: starts_at})
  end

  defp blob_fixture!(organization_id) do
    Ash.Seed.seed!(Blob, %{
      blob_path: "/test/contracts/#{System.unique_integer([:positive])}.pdf",
      blob_checksum: "contract-#{System.unique_integer([:positive])}",
      original_filename: "contract.pdf",
      organization_id: organization_id
    })
  end

  defp signed_upload_path! do
    {:ok, path} = Briefly.create()
    File.write!(path, "%PDF-1.4 signed #{System.unique_integer([:positive])}")
    path
  end
end
