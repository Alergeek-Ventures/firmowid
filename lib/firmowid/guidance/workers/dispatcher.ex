defmodule Firmowid.Guidance.Workers.Dispatcher do
  @moduledoc """
  On working days at 10:00 Polish time (the cron in `config/config.exs`), queues for each
  organization the guidance emails it is due that day (`Firmowid.Guidance.due/3`), one
  `Firmowid.Guidance.Workers.EmailWorker` job per organization, which sends the first that
  applies. An organization whose job is still queued gets no second one.

  The monthly news email (`Firmowid.Guidance.News`) is queued first, here and not by a job of its
  own, so an organization never gets both on one day.
  """
  use Oban.Worker, queue: :notification_emails, max_attempts: 1

  alias Firmowid.Core
  alias Firmowid.Guidance
  alias Firmowid.Guidance.News
  alias Firmowid.Guidance.Workers.EmailWorker
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    # cross_tenant_reader: reads each organization's age, plan and terms, its active members and
    # what they already got; each email then goes out under an actor bound to its organization.
    scope = %Scope{actor: %SystemActor{org_id: nil, role: :cross_tenant_reader}, tenant: nil}

    today = LocalDate.today()

    organizations =
      Core.list_organizations!(scope: scope, load: [:welcome_period_ends_at | News.policy_load()])

    deliveries = Guidance.list_deliveries!(scope: scope)
    with_news = News.dispatch(organizations, deliveries, today, scope)

    organizations
    |> Enum.reject(&(&1.id in with_news))
    |> Guidance.due(deliveries, today)
    |> Enum.each(fn {organization_id, emails} ->
      %{organization_id: organization_id, emails: Enum.map(emails, & &1.key())}
      |> EmailWorker.new()
      |> Firmowid.Oban.insert!(organization_id: organization_id)
    end)
  end
end
