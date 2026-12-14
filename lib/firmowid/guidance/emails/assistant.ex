defmodule Firmowid.Guidance.Emails.Assistant do
  @moduledoc """
  The email that shows the assistant (`Firmowid.Billing.AssistantEmail`) to the admins of a
  company on the Free plan, in the last ten days of its 60-day welcome period (from day
  50), without a pending plan-limit decision: the plan-limit emails already ask those
  admins to choose a higher plan, so they get no second offer.

  A company that never had a Stripe subscription is offered the plan with the free 60 days
  (variant `:trial`), one that had it without them (`:no_trial`).
  """
  @behaviour Firmowid.Guidance.Email

  alias Firmowid.Billing.AssistantEmail
  alias Firmowid.Billing.Subscription.Actions.TrialAvailable
  alias Firmowid.LocalDate

  @days_before_end 10

  @impl true
  def key, do: :assistant

  # Needs `:welcome_period_ends_at` loaded, as the dispatcher loads it.
  @impl true
  def due?(organization, today) do
    days_left = Date.diff(LocalDate.of(organization.welcome_period_ends_at), today)

    organization.billing_plan == :free and is_nil(organization.plan_limit_decision_on) and
      days_left in 1..@days_before_end
  end

  @impl true
  def audience, do: :admin

  # The plan may have changed since the dispatcher queued it: a company that left the Free
  # plan or went above its plan's limits waits, as the plan may come back to Free while
  # the welcome period lasts.
  @impl true
  def content(%{organization: %{billing_plan: plan}}) when plan != :free, do: :later
  def content(%{organization: %{plan_limit_decision_on: %Date{}}}), do: :later

  def content(%{organization: organization}) do
    with {:ok, trial?} <- TrialAvailable.available?(organization) do
      {:ok, %{variant: if(trial?, do: :trial, else: :no_trial), trial?: trial?}}
    end
  end

  @impl true
  def build(recipient, %{trial?: trial?}), do: AssistantEmail.build(recipient, trial?)
end
