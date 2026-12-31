defmodule Firmowid.Core.Workers.SignUpFollowUpWorkerTest do
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.OnboardingFixtures

  alias Firmowid.Analytics
  alias Firmowid.Core
  alias Firmowid.Core.UserIdentity
  alias Firmowid.Core.Workers.SignUpFollowUpWorker

  setup do
    config =
      PostHog.Config.validate!(
        supervisor_name: PostHog,
        api_key: "phc_test",
        test_mode: true,
        before_send: &Analytics.geoip/1
      )

    start_supervised!(PostHog.Supervisor.child_spec(config))
    :ok
  end

  test "an account without a company is reported once, a day after the sign-up, with the step it stopped on" do
    user = aged(user_without_company_fixture(), hours: 25)
    active_at = DateTime.shift(DateTime.utc_now(), day: -1)

    onboarding_draft!(%{
      user_id: user.id,
      nip: unique_nip(),
      last_step: :ksef,
      ksef_state: :failed,
      ksef_failure: :authentication_failed,
      last_activity_at: active_at
    })

    link_google(user, DateTime.utc_now())
    beginner = aged(user_without_company_fixture(), hours: 25)
    link_google(beginner, beginner.inserted_at)
    fresh = aged(user_without_company_fixture(), hours: 23)
    expired = aged(user_without_company_fixture(), hours: 31 * 24)

    run()

    assert %{"sign_up_unfinished" => [stopped]} = events(user)

    assert %{
             "method" => "password",
             "step" => "bank",
             "ksef_failure" => "authentication_failed",
             "bank_failed" => false,
             "$set" => %{"email" => email}
           } = stopped.properties

    assert email == to_string(user.email)
    assert stopped.properties["last_active_at"] == DateTime.to_iso8601(active_at)

    assert %{
             "sign_up_unfinished" => [
               %{properties: %{"method" => "google", "step" => "company", "ksef_failure" => nil}}
             ]
           } =
             events(beginner)

    assert events(fresh) == %{}
    assert events(expired) == %{}

    run()
    assert %{"sign_up_unfinished" => [_only]} = events(user)
  end

  test "an owner, an invited member and the team's account are not reported, also after they lose the company" do
    owner = admin_fixture()
    invited = user_in_org_fixture(owner.member.organization_id)
    team = user_without_company_fixture()
    Ash.Seed.update!(team, %{system_role: :superuser})
    Enum.each([owner, invited, team], &aged(&1, hours: 25))

    run()
    Enum.each([owner, invited, team], &assert(events(&1) == %{}))

    Repo.query!("DELETE FROM members WHERE user_id = $1", [Ecto.UUID.dump!(invited.id)])
    run()
    assert events(invited) == %{}
  end

  test "a company founded after the report is reported once" do
    user = aged(user_without_company_fixture(), hours: 25)
    run()

    Core.create_organization!(
      %{name: "Acme Sp. z o.o.", nip: unique_nip(), owner_name: "Jan Kowalski"},
      actor: user
    )

    run()
    run()

    assert %{"sign_up_unfinished" => [_], "sign_up_finished_late" => [finished]} = events(user)
    assert finished.properties["$set"] == %{"email" => to_string(user.email)}
  end

  defp run, do: assert(:ok = SignUpFollowUpWorker.perform(%Oban.Job{}))

  defp events(user) do
    PostHog.Test.all_captured()
    |> Enum.filter(&(&1.distinct_id == user.id and String.starts_with?(&1.event, "sign_up_")))
    |> Enum.group_by(& &1.event)
  end

  defp link_google(user, linked_at) do
    Ash.Seed.seed!(UserIdentity, %{
      user_id: user.id,
      strategy: "google",
      uid: "google-#{user.id}",
      inserted_at: linked_at
    })
  end

  defp aged(user, hours: hours) do
    created_at = DateTime.shift(DateTime.utc_now(), hour: -hours)
    Ash.Seed.update!(user, %{inserted_at: created_at, last_signed_in_at: created_at})
  end
end
