defmodule Firmowid.Checks.ChecksMatrixTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures

  alias Firmowid.Core
  alias Firmowid.Core.ServiceAccount
  alias Firmowid.Finances
  alias Firmowid.Finances.Requisition
  alias Firmowid.SystemActor

  # The read policy on Requisition is {AtLeastRole, role: :invoicing} on a
  # multitenant resource, so who sees a seeded requisition shows ActorRole's
  # tenant rule and AtLeastRole's hierarchy across actor kinds. The cross-tenant
  # and tenantless cases of ActorRole and SystemActorRole themselves are in
  # actor_role_test.exs and system_actor_role_test.exs.
  test "who reads a requisition: role hierarchy, service account, superuser, system actor" do
    owner = admin_fixture()
    organization_id = owner.member.organization_id

    requisition =
      Ash.Seed.seed!(Requisition, %{id: Ecto.UUID.generate()}, tenant: organization_id)

    # A denied read is either an empty filter result or a Forbidden when no
    # policy applies to the actor at all; both mean the requisition is not visible.
    visible = fn actor, tenant ->
      case Finances.list_requisitions(actor: actor, tenant: tenant) do
        {:ok, requisitions} -> Enum.map(requisitions, & &1.id)
        {:error, %Ash.Error.Forbidden{}} -> []
      end
    end

    # Below invoicing, :sales_invoicing ranks as :employee, so neither reads.
    for role <- [:employee, :sales_invoicing] do
      actor = user_in_org_fixture(organization_id, %{role: role})
      assert visible.(actor, organization_id) == []
    end

    for role <- [:invoicing, :accountant, :admin] do
      actor = user_in_org_fixture(organization_id, %{role: role})
      assert visible.(actor, organization_id) == [requisition.id]
    end

    # A company key's service account reads as its role in its own organization only.
    service_account =
      Ash.Seed.seed!(ServiceAccount, %{organization_id: organization_id, role: :accountant})

    assert visible.(service_account, organization_id) == [requisition.id]

    other = admin_fixture()
    other_organization_id = other.member.organization_id

    foreign =
      Ash.Seed.seed!(Requisition, %{id: Ecto.UUID.generate()}, tenant: other_organization_id)

    assert visible.(service_account, other_organization_id) == []

    # A superuser keeps their member role in another organization's tenant.
    superuser =
      owner
      |> Ash.Seed.update!(%{system_role: :superuser})
      |> Core.load_member()

    assert visible.(superuser, other_organization_id) == [foreign.id]
    assert visible.(owner, other_organization_id) == []

    # A system actor without an organization holds its role in any tenant.
    bank_sync = %SystemActor{org_id: nil, role: :bank_sync}
    assert visible.(bank_sync, organization_id) == [requisition.id]
    assert visible.(bank_sync, other_organization_id) == [foreign.id]
  end
end
