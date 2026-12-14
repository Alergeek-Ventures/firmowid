defmodule Firmowid.Billing.Workers.AssistantEmailWorkerTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures

  alias Firmowid.Billing.AssistantEmail
  alias Firmowid.Billing.Workers.AssistantEmailWorker
  alias Firmowid.Core
  alias Firmowid.LocalDate
  alias Firmowid.Test.Support.AuthEmailHelpers

  setup do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    AuthEmailHelpers.drain_sent_emails()

    %{admin: admin, organization_id: organization_id}
  end

  test "emails the admins of a Free company on day 50 once, and not the other members", %{
    admin: admin,
    organization_id: organization_id
  } do
    accountant = user_in_org_fixture(organization_id, %{role: :accountant})
    AuthEmailHelpers.drain_sent_emails()
    started_days_ago(organization_id, 50)

    assert :ok = perform_job(AssistantEmailWorker, %{organization_id: organization_id})

    assert [email] = sent()
    assert email.to == [{"", to_string(admin.email)}]
    refute Enum.any?(email.to, fn {_name, address} -> address == to_string(accountant.email) end)
    assert email.subject == AssistantEmail.subject()
    assert email.html_body =~ "Wypróbuj przez 60 dni za darmo"
    assert organization(organization_id).assistant_email_sent_at

    assert :ok = perform_job(AssistantEmailWorker, %{organization_id: organization_id})
    assert sent() == []
  end

  test "waits until the last ten days of the welcome period and stops when it ends", %{
    organization_id: organization_id
  } do
    now = DateTime.utc_now()

    refute AssistantEmailWorker.due?(started_days_ago(organization_id, 49), now)
    assert AssistantEmailWorker.due?(started_days_ago(organization_id, 50), now)
    assert AssistantEmailWorker.due?(started_days_ago(organization_id, 59), now)
    refute AssistantEmailWorker.due?(started_days_ago(organization_id, 60), now)
  end

  test "leaves out a paid plan and a company deciding about its plan limits", %{
    organization_id: organization_id
  } do
    started_days_ago(organization_id, 52)

    paid = Ash.Seed.update!(organization(organization_id), %{billing_plan: :przedsiebiorca})
    refute AssistantEmailWorker.due?(loaded(paid), DateTime.utc_now())

    deciding =
      Ash.Seed.update!(paid, %{billing_plan: :free, plan_limit_decision_on: Date.utc_today()})

    refute AssistantEmailWorker.due?(loaded(deciding), DateTime.utc_now())

    assert :ok = perform_job(AssistantEmailWorker, %{organization_id: organization_id})
    assert sent() == []
    refute organization(organization_id).assistant_email_sent_at
  end

  # Tests run queued jobs at once, so the daily run's job has delivered when it returns.
  test "the daily run emails the companies due, except on the days of the month-closing email", %{
    organization_id: organization_id
  } do
    started_days_ago(organization_id, 51)

    assert :ok = perform_job(AssistantEmailWorker, %{})

    if LocalDate.today().day in [27, 28] do
      assert sent() == []
    else
      assert [_email] = sent()
      assert organization(organization_id).assistant_email_sent_at
    end
  end

  test "does nothing for a deleted organization" do
    assert :ok = perform_job(AssistantEmailWorker, %{organization_id: Ash.UUID.generate()})
    assert sent() == []
  end

  defp started_days_ago(organization_id, days) do
    started_at = DateTime.shift(DateTime.utc_now(), second: -days * 86_400 - 60)

    organization_id
    |> organization()
    |> Ash.Seed.update!(%{welcome_period_started_at: started_at})
    |> loaded()
  end

  defp organization(organization_id), do: Core.get_organization!(organization_id, authorize?: false)

  defp loaded(organization), do: Ash.load!(organization, :welcome_period_ends_at, authorize?: false)

  # The emails sent so far, one by one or in a batch.
  defp sent(emails \\ []) do
    receive do
      {:emails, batch} -> sent(emails ++ batch)
      {:email, email} -> sent(emails ++ [email])
    after
      0 -> emails
    end
  end
end
