defmodule Firmowid.Core.MemberPoliciesTest do
  @moduledoc "Checks who may read and manage a membership whose account was closed."
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures

  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias Ash.Error.Query.NotFound
  alias Firmowid.Core
  alias Firmowid.Core.Member
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  test "the organization's admin reads a membership without an account" do
    admin = admin_fixture()
    detached = detached_member(admin.member.organization_id, "Anna Zamknieta")

    assert %Member{id: id, name: "Anna Zamknieta"} =
             Core.get_member!(detached.id, scope: scope(admin))

    assert id == detached.id
  end

  test "another member of the organization cannot read a membership without an account" do
    admin = admin_fixture()
    coworker = user_in_org_fixture(admin.member.organization_id, %{role: :employee})
    detached = detached_member(admin.member.organization_id, "Anna Zamknieta")

    assert {:error, error} = Core.get_member(detached.id, scope: scope(coworker))

    assert %Invalid{errors: [%NotFound{}]} =
             Ash.Error.to_error_class(error)
  end

  test "another member cannot change the role of a membership without an account" do
    admin = admin_fixture()
    coworker = user_in_org_fixture(admin.member.organization_id, %{role: :employee})
    detached = detached_member(admin.member.organization_id, "Anna Zamknieta")

    assert {:error, error} =
             Core.update_member_role(detached, %{role: :admin}, scope: scope(coworker))

    assert match?(%Forbidden{}, Ash.Error.to_error_class(error))
  end

  test "only account cleanup detaches a membership; an organization admin cannot" do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id)

    assert {:error, error} = Member.detach(employee.member, scope: scope(admin))
    assert match?(%Forbidden{}, Ash.Error.to_error_class(error))

    assert Firmowid.Repo.get!(Member, employee.member.id).user_id == employee.id
  end

  # A detached membership has a nil user, so a policy comparing it to an actor's
  # nil user would authorize anyone. An actor without an id that is not one of the
  # allowed system roles must stay locked out even inside the same organization.
  test "a system actor without the read role cannot read a membership without an account" do
    admin = admin_fixture()
    detached = detached_member(admin.member.organization_id, "Anna Zamknieta")

    scope = %Scope{
      actor: %SystemActor{org_id: admin.member.organization_id, role: :invoice_matcher},
      tenant: admin.member.organization_id
    }

    assert {:error, error} = Core.get_member(detached.id, scope: scope)

    assert %Invalid{errors: [%NotFound{}]} =
             Ash.Error.to_error_class(error)
  end

  defp detached_member(organization_id, name) do
    Ash.Seed.seed!(Member, %{
      organization_id: organization_id,
      role: :employee,
      name: name,
      archived_at: LocalDate.today()
    })
  end

  defp scope(user), do: %Scope{actor: user, tenant: user.member.organization_id}
end
