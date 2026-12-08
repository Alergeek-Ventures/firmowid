defmodule Firmowid.Core.OrganizationInvite.RedemptionTest do
  @moduledoc """
  Checks that redeeming an invitation locks the membership and then the account,
  in the order `Firmowid.Core` sets for the account's deletion, the company's
  deletion and a plan change, so none of them deadlocks when a person returns to a
  company that archived their membership. Each race pauses one side after it took
  its locks and lets the other side block on it before resuming.
  """

  # The race needs independent connections; sandboxed async tests can exhaust the pool.
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.Test.Support.LockRace

  alias Ash.Error.Changes.InvalidAttribute
  alias Ash.Error.Changes.StaleRecord
  alias Ash.Error.Invalid
  alias Ecto.Adapters.SQL.Sandbox
  alias Firmowid.Core
  alias Firmowid.Core.Member
  alias Firmowid.Core.OrganizationInvite
  alias Firmowid.Core.User
  alias Firmowid.Repo

  test "deleting an account waits for a concurrent redemption of an invitation to a company the person left" do
    %{user: user, invite: invite, organization_id: organization_id} = committed_invitation()

    # The redemption holds the membership and the account, and has not restored the
    # archived membership yet.
    redemption =
      paused(["\"users\"", "FOR NO KEY UPDATE"], fn -> redeem(invite, user, organization_id) end)

    deletion = blocked(fn -> destroy_user(user) end)

    assert {:ok, {:ok, %OrganizationInvite{consumed_at: %DateTime{}}}} = resume(redemption)
    assert :ok = Task.await(deletion, 10_000)

    assert {:ok, nil} =
             independently(fn ->
               Core.get_user(user.id, authorize?: false, not_found_error?: false)
             end)

    assert %Member{user_id: nil, archived_at: %Date{}} =
             independently(fn ->
               Core.get_member!(user.member.id, tenant: organization_id, authorize?: false)
             end)

    # Consuming the invitation links it to the account, and deleting the account
    # removes it through the foreign key's cascade.
    assert {:ok, nil} =
             independently(fn ->
               Core.get_invite(invite.id,
                 tenant: organization_id,
                 authorize?: false,
                 not_found_error?: false
               )
             end)
  end

  test "deleting a company waits for a concurrent redemption of an invitation to it" do
    %{owner: owner, user: user, invite: invite, organization_id: organization_id} =
      committed_invitation()

    # The company's deletion locked its members and has not reached the invitations yet.
    deletion =
      paused(["\"members\"", "FOR UPDATE"], fn ->
        organization = Core.get_organization!(organization_id, authorize?: false)
        Core.destroy_organization(organization, actor: with_session_claims(owner))
      end)

    redemption = blocked(fn -> redeem(invite, user, organization_id) end)

    assert {:ok, :ok} = resume(deletion)

    # The deletion removed the company's row first, so the membership the redemption
    # writes cannot reference it.
    assert {:error,
            %Invalid{
              errors: [
                %InvalidAttribute{field: :organization_id, message: "does not exist"}
              ]
            }} = Task.await(redemption, 10_000)

    assert {:ok, nil} =
             independently(fn ->
               Core.get_organization(organization_id, authorize?: false, not_found_error?: false)
             end)
  end

  test "lowering the plan waits for a concurrent redemption of an invitation to the company" do
    %{user: user, invite: invite, organization_id: organization_id, excess: excess} =
      committed_invitation_with_plan_limit()

    # The plan change locked the company's members and has not archived the excess yet.
    plan_change = paused(["\"members\"", "FOR UPDATE"], fn -> lower_plan(organization_id) end)

    redemption = blocked(fn -> redeem(invite, user, organization_id) end)

    assert {:ok, {:ok, %{billing_plan: :free}}} = resume(plan_change)

    # The plan change revoked the pending invitation, so there is nothing to consume.
    assert {:error, %Invalid{errors: [%StaleRecord{resource: OrganizationInvite}]}} =
             Task.await(redemption, 10_000)

    assert %Member{archived_at: %Date{}, suspended_by_plan_at: %DateTime{}} =
             independently(fn ->
               Core.get_member!(excess.member.id, tenant: organization_id, authorize?: false)
             end)

    # The failed consumption rolled back the join, so the person's membership stays
    # archived.
    assert %Member{archived_at: %Date{}} =
             independently(fn ->
               Core.get_member!(user.member.id, tenant: organization_id, authorize?: false)
             end)

    assert {:ok, nil} =
             independently(fn ->
               Core.get_invite(invite.id,
                 tenant: organization_id,
                 authorize?: false,
                 not_found_error?: false
               )
             end)
  end

  # The person's membership is archived before the invitation is issued, which
  # archiving revokes every pending invitation.
  defp committed_invitation do
    invitation =
      independently(fn ->
        owner = admin_fixture(%{plan: :przedsiebiorca})
        organization_id = owner.member.organization_id
        user = user_in_org_fixture(organization_id)

        Core.archive_member!(user.member, actor: owner, tenant: organization_id)

        invite =
          Core.create_invite!(%{issued_by_id: owner.id}, actor: owner, tenant: organization_id)

        %{owner: owner, user: user, organization_id: organization_id, invite: invite}
      end)

    cleanup_on_exit([invitation.user, invitation.owner])
    invitation
  end

  # The Free plan keeps the owner and one employee, so the second employee beside
  # the archived person makes the company exceed it. Its decision ended long ago,
  # so lowering the plan switches the newest employee off at once.
  defp committed_invitation_with_plan_limit do
    invitation =
      independently(fn ->
        owner = admin_fixture(%{plan: :przedsiebiorca})
        organization_id = owner.member.organization_id
        user = user_in_org_fixture(organization_id)

        Core.archive_member!(user.member, actor: owner, tenant: organization_id)

        invite =
          Core.create_invite!(%{issued_by_id: owner.id}, actor: owner, tenant: organization_id)

        earlier = user_in_org_fixture(organization_id)
        excess = user_in_org_fixture(organization_id)

        Ash.Seed.update!(earlier.member, %{
          inserted_at: DateTime.shift(excess.member.inserted_at, day: -1)
        })

        Ash.Seed.update!(Core.get_organization!(organization_id, authorize?: false), %{
          plan_limit_decision_on: ~D[2020-01-01],
          plan_limit_free_month_used_at: ~U[2020-01-01 00:00:00Z]
        })

        %{
          owner: owner,
          user: user,
          invite: invite,
          organization_id: organization_id,
          earlier: earlier,
          excess: excess
        }
      end)

    cleanup_on_exit([invitation.user, invitation.excess, invitation.earlier, invitation.owner])
    invitation
  end

  defp cleanup_on_exit(users) do
    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        # The race may have deleted the account already.
        for user <- users,
            match?({:ok, %User{}}, Core.get_user(user.id, authorize?: false)) do
          assert {:ok, :ok} =
                   Repo.transaction(fn ->
                     Core.destroy_user_in_transaction(with_session_claims(user))
                   end)
        end
      end)
    end)
  end

  defp lower_plan(organization_id) do
    organization = Core.get_organization!(organization_id, authorize?: false)
    Core.update_organization_billing_plan(organization, %{billing_plan: :free}, authorize?: false)
  end

  defp redeem(invite, user, organization_id) do
    Core.consume_invite(invite, %{name: "Jan Kowalski"},
      tenant: organization_id,
      actor: user
    )
  end

  defp destroy_user(user) do
    Core.destroy_user(user, actor: with_session_claims(user))
  end
end
