defmodule Firmowid.Billing.Workers.AssistantEmailWorker do
  @moduledoc """
  Emails the admins of a company on the Free plan the email that shows the assistant
  (`Firmowid.Billing.AssistantEmail`), once, ten days before its welcome period ends.

  Without arguments (the daily crontab run) it queues one job for every organization due: on
  the Free plan, in the last ten days of its welcome period (from day 50 of 60), without a
  pending plan-limit decision, whose email has not gone out. The plan-limit emails already
  ask those admins to choose a higher plan, so they do not get a second offer.

  On the 27th and 28th it queues nothing: the monthly email about closing the month goes out
  on those days, so the companies due wait for the 29th, still before their period ends.

  With `organization_id` it checks the organization again and delivers the email in one batch;
  the organization records when it went out, so a retried or repeated job never sends it twice.
  """
  use Oban.Worker, queue: :notification_emails, max_attempts: 3

  alias Firmowid.Billing.AssistantEmail
  alias Firmowid.Billing.Subscription.Actions.TrialAvailable
  alias Firmowid.Core
  alias Firmowid.LocalDate
  alias Firmowid.Mailer
  alias Firmowid.Oban, as: FirmowidOban
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  # The email goes out in the last ten days of the welcome period.
  @days_before_end 10

  # The days of the monthly email about closing the month.
  @quiet_days [27, 28]

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"organization_id" => organization_id}}) do
    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :assistant_mailer},
      tenant: organization_id
    }

    with {:ok, organization} <- organization(organization_id, scope),
         true <- due?(organization, DateTime.utc_now()),
         [_ | _] = admins <- admins(scope),
         {:ok, trial?} <- TrialAvailable.available?(organization) do
      deliver(organization, admins, trial?, scope)
    else
      {:error, error} -> {:error, error}
      _nothing_to_send -> :ok
    end
  end

  def perform(%Oban.Job{}) do
    if LocalDate.today().day in @quiet_days do
      :ok
    else
      dispatch(DateTime.utc_now())
    end
  end

  @doc """
  Whether the organization gets the email now: on the Free plan, in the last
  `#{@days_before_end}` days of its welcome period, without a pending plan-limit decision and
  without the email sent before. Needs `:welcome_period_ends_at` loaded.
  """
  @spec due?(Core.Organization.t(), DateTime.t()) :: boolean()
  def due?(organization, now) do
    ends_at = organization.welcome_period_ends_at

    organization.billing_plan == :free and is_nil(organization.assistant_email_sent_at) and
      is_nil(organization.plan_limit_decision_on) and DateTime.after?(ends_at, now) and
      DateTime.diff(ends_at, now, :day) < @days_before_end
  end

  defp dispatch(now) do
    scope = %Scope{actor: %SystemActor{org_id: nil, role: :cross_tenant_reader}, tenant: nil}

    [load: [:welcome_period_ends_at], scope: scope]
    |> Core.list_organizations!()
    |> Enum.filter(&due?(&1, now))
    |> Enum.each(fn %{id: organization_id} ->
      %{organization_id: organization_id}
      |> new()
      |> FirmowidOban.insert!(organization_id: organization_id)
    end)
  end

  # A deleted organization needs nothing.
  defp organization(organization_id, scope) do
    case Core.get_organization(organization_id,
           load: [:welcome_period_ends_at],
           scope: scope,
           not_found_error?: false
         ) do
      {:ok, %{id: _id} = organization} -> {:ok, organization}
      _gone -> :skip
    end
  end

  defp admins(scope), do: Core.list_users!(%{status: :active, role: :admin}, load: [:member], scope: scope)

  # One batch request: a rejected batch reached no admin, so its retry repeats nothing.
  defp deliver(organization, admins, trial?, scope) do
    emails = Enum.map(admins, &AssistantEmail.build(recipient(&1), trial?))

    with {:ok, _metadata} <- Mailer.deliver_many(emails),
         {:ok, _organization} <-
           Core.record_organization_assistant_email(organization, scope: scope) do
      :ok
    end
  end

  defp recipient(user), do: %{email: to_string(user.email), first_name: first_name(user.member.name)}

  defp first_name(nil), do: nil
  defp first_name(name), do: name |> String.split() |> List.first()
end
