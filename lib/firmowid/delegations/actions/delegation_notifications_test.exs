defmodule Firmowid.Delegations.Actions.DelegationNotificationsTest do
  use Firmowid.DataCase, async: true

  import Ash.Signals.Test
  import Firmowid.AccountsFixtures
  import Swoosh.TestAssertions

  alias Firmowid.Core.Member
  alias Firmowid.Delegations.Delegation
  alias Firmowid.Delegations.Signals
  alias Firmowid.Test.Support.AuthEmailHelpers

  test "delivers a delegation notification to organization admins" do
    employee = user_fixture()
    admin = admin_fixture(%{organization_id: employee.member.organization_id})
    AuthEmailHelpers.drain_sent_emails()

    delegation =
      Ash.Seed.seed!(Delegation, %{
        id: Ash.UUIDv7.generate(),
        organization_id: employee.member.organization_id,
        member_id: employee.member.id,
        reference: "TEST-2026-08-1",
        title: "Spotkanie z klientem",
        billing_month: ~D[2026-08-01],
        destination: "Kraków",
        transport_types: [:railway],
        purpose: "Spotkanie z klientem",
        expected_cost: Money.new(:PLN, 100),
        start_date: ~D[2026-08-10],
        end_date: ~D[2026-08-11],
        status: :pending
      })

    assert :ok =
             react_to_signal(
               Signals,
               :delegation_submitted,
               %{delegation_id: delegation.id, organization_id: employee.member.organization_id},
               only: Delegation,
               inline?: true,
               tenant: employee.member.organization_id
             )

    assert_email_sent(
      subject: "Polecenie wyjazdu czeka na zatwierdzenie",
      to: [to_string(admin.email)]
    )
  end

  test "delivers an approval confirmation to the employee" do
    employee = user_fixture()
    AuthEmailHelpers.drain_sent_emails()

    delegation =
      Ash.Seed.seed!(Delegation, %{
        id: Ash.UUIDv7.generate(),
        organization_id: employee.member.organization_id,
        member_id: employee.member.id,
        reference: "TEST-2026-08-1",
        title: "Spotkanie z klientem",
        billing_month: ~D[2026-08-01],
        destination: "Kraków",
        transport_types: [:railway],
        purpose: "Spotkanie z klientem",
        expected_cost: Money.new(:PLN, 100),
        start_date: ~D[2026-08-10],
        end_date: ~D[2026-08-11],
        status: :in_progress
      })

    assert :ok =
             react_to_signal(
               Signals,
               :delegation_approved,
               %{delegation_id: delegation.id, organization_id: employee.member.organization_id},
               only: Delegation,
               inline?: true,
               tenant: employee.member.organization_id
             )

    assert_email_sent(subject: "Delegacja została zatwierdzona", to: [to_string(employee.email)])
  end

  test "tells the employee about a cancellation only when an admin cancelled the trip" do
    employee = user_fixture()
    admin = admin_fixture(%{organization_id: employee.member.organization_id})
    AuthEmailHelpers.drain_sent_emails()

    delegation =
      Ash.Seed.seed!(Delegation, %{
        id: Ash.UUIDv7.generate(),
        organization_id: employee.member.organization_id,
        member_id: employee.member.id,
        reference: "TEST-2026-08-1",
        title: "Spotkanie z klientem",
        billing_month: ~D[2026-08-01],
        destination: "Kraków",
        transport_types: [:railway],
        purpose: "Spotkanie z klientem",
        expected_cost: Money.new(:PLN, 100),
        start_date: ~D[2026-08-10],
        end_date: ~D[2026-08-11],
        status: :cancelled
      })

    cancel_by = fn member ->
      react_to_signal(
        Signals,
        :delegation_cancelled,
        %{
          delegation_id: delegation.id,
          organization_id: employee.member.organization_id,
          cancelled_by_member_id: member.id
        },
        only: Delegation,
        inline?: true,
        tenant: employee.member.organization_id
      )
    end

    assert :ok = cancel_by.(employee.member)
    refute_email_sent()

    assert :ok = cancel_by.(admin.member)
    assert_email_sent(subject: "Delegacja została anulowana", to: [to_string(employee.email)])
  end

  test "delivers a submitted settlement notification to organization admins" do
    employee = user_fixture()
    admin = admin_fixture(%{organization_id: employee.member.organization_id})
    AuthEmailHelpers.drain_sent_emails()

    delegation =
      Ash.Seed.seed!(Delegation, %{
        id: Ash.UUIDv7.generate(),
        organization_id: employee.member.organization_id,
        member_id: employee.member.id,
        reference: "SETTLEMENT-2026-08-1",
        title: "Spotkanie z klientem",
        billing_month: ~D[2026-08-01],
        destination: "Kraków",
        transport_types: [:railway],
        purpose: "Spotkanie z klientem",
        expected_cost: Money.new(:PLN, 100),
        advance_amount: Money.new(:PLN, 50),
        start_date: ~D[2026-08-10],
        end_date: ~D[2026-08-11],
        status: :submitted,
        settlement_sequence: 1,
        settlement_year: 2026,
        settlement_prepared_at: ~U[2026-08-12 09:00:00Z],
        submitted_at: ~U[2026-08-12 10:00:00Z]
      })

    assert :ok =
             react_to_signal(
               Signals,
               :settlement_submitted,
               %{delegation_id: delegation.id, organization_id: employee.member.organization_id},
               only: Delegation,
               inline?: true,
               tenant: employee.member.organization_id
             )

    assert_email_sent(
      subject: "Rozliczenie delegacji czeka na sprawdzenie",
      to: [to_string(admin.email)]
    )
  end

  test "keeps admins informed about a delegation of a member without an account" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    member = Ash.Seed.seed!(Member, %{organization_id: organization_id})

    AuthEmailHelpers.drain_sent_emails()

    delegation =
      Ash.Seed.seed!(Delegation, %{
        organization_id: organization_id,
        member_id: member.id,
        reference: "TEST-2026-08-2",
        title: "Spotkanie z klientem",
        billing_month: ~D[2026-08-01],
        destination: "Kraków",
        transport_types: [:railway],
        purpose: "Spotkanie z klientem",
        expected_cost: Money.new(:PLN, 100),
        start_date: ~D[2026-08-10],
        end_date: ~D[2026-08-11],
        status: :pending
      })

    assert :ok =
             react_to_signal(
               Signals,
               :delegation_submitted,
               %{delegation_id: delegation.id, organization_id: organization_id},
               only: Delegation,
               inline?: true,
               tenant: organization_id
             )

    assert_email_sent(fn email ->
      assert email.html_body =~ "/zarzadzanie/pracownicy"
      refute email.html_body =~ "/pracownicy//"
      true
    end)

    AuthEmailHelpers.drain_sent_emails()

    assert :ok =
             react_to_signal(
               Signals,
               :delegation_approved,
               %{delegation_id: delegation.id, organization_id: organization_id},
               only: Delegation,
               inline?: true,
               tenant: organization_id
             )

    refute_email_sent()
  end
end
