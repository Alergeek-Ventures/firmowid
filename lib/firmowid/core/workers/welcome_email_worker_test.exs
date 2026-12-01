defmodule Firmowid.Core.Workers.WelcomeEmailWorkerTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Swoosh.TestAssertions

  alias Firmowid.Core
  alias Firmowid.Core.Workers.WelcomeEmailWorker
  alias Firmowid.Ksef.Credential
  alias Firmowid.Test.Support.AuthEmailHelpers

  describe "perform/1" do
    setup do
      owner = admin_fixture()
      AuthEmailHelpers.drain_sent_emails()

      %{owner: owner, organization_id: owner.member.organization_id}
    end

    test "asks a company without KSeF to connect it", context do
      assert :ok = perform(context)

      assert_email_sent(fn email ->
        assert email.to == [{"", to_string(context.owner.email)}]
        assert email.html_body =~ "Cześć Anna,"
        assert email.html_body =~ "Połącz KSeF"
      end)
    end

    test "asks a company connected to KSeF for the bank", context do
      connect_ksef(context.organization_id)
      # An account added by hand brings no transfers.
      bank_account_fixture_for_organization!(context.organization_id)

      assert :ok = perform(context)
      assert_email_sent(fn email -> assert email.html_body =~ "Połącz konto bankowe" end)
    end

    test "opens the inbox of a company connected to both", context do
      connect_ksef(context.organization_id)

      bank_account_fixture_for_organization!(context.organization_id, %{
        institution_id: "PKO_BPKOPLPW"
      })

      assert :ok = perform(context)
      assert_email_sent(fn email -> assert email.html_body =~ "Otwórz skrzynkę firmy" end)
    end

    test "sends nothing once the company is gone", context do
      assert :ok = perform(%{context | organization_id: Ash.UUID.generate()})
      refute_email_sent()
    end

    test "does not read the account of another company's owner", context do
      stranger = admin_fixture()
      AuthEmailHelpers.drain_sent_emails()

      assert :ok = perform(%{context | owner: stranger})
      refute_email_sent()
    end
  end

  test "welcomes the person who sets a company up in the app" do
    user = registered_user()

    assert {:ok, _organization} =
             Core.create_organization(
               %{
                 name: "Pierwsza",
                 nip: unique_nip(),
                 owner_name: "Anna Kowalska",
                 start_onboarding: true
               },
               actor: Core.load_member(user)
             )

    assert_email_sent(to: [{"", to_string(user.email)}], subject: "Firmowid: od czego zacząć")
  end

  # The inline test engine skips uniqueness, so the job's own options are checked.
  test "queues one welcome per account" do
    job =
      WelcomeEmailWorker.new(%{
        "organization_id" => Ash.UUID.generate(),
        "user_id" => Ash.UUID.generate()
      })

    assert %{keys: [:user_id], period: :infinity} = job.changes.unique
  end

  test "does not welcome the owner of a company created outside the app" do
    user = registered_user()

    assert {:ok, _organization} =
             Core.create_organization(
               %{name: "Trzecia", nip: unique_nip(), owner_name: "Anna Kowalska"},
               actor: Core.load_member(user)
             )

    refute_email_sent()
  end

  defp perform(context) do
    perform_job(WelcomeEmailWorker, %{
      "organization_id" => context.organization_id,
      "user_id" => context.owner.id,
      "owner_name" => "Anna Kowalska"
    })
  end

  defp connect_ksef(organization_id) do
    Ash.Seed.seed!(Credential, %{
      organization_id: organization_id,
      status: :working,
      auth_type: :token,
      credentials: "token-#{System.unique_integer([:positive])}"
    })
  end

  defp registered_user do
    user =
      Core.register_with_password!(%{email: unique_user_email(), password: valid_user_password()},
        authorize?: false,
        actor: %{}
      )

    AuthEmailHelpers.drain_sent_emails()
    user
  end
end
