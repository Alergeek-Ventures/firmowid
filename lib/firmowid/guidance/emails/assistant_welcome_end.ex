defmodule Firmowid.Guidance.Emails.AssistantWelcomeEnd do
  @moduledoc """
  The goodbye to the stronger assistant (`Firmowid.Billing.AssistantEmail.build_welcome_end/2`):
  once the organization's welcome period is over, the admins of a company whose plan lacks
  the most capable model learn that the assistant moved to a simpler one, with the questions
  the plan has after the welcome period, as the last KSeF invoice email of the welcome period
  says the emails end.

  It is due from the day after the welcome period ends, which may end late in the day, for two
  weeks, so a company that drops to such a plan long after it does not get it.
  """
  @behaviour Firmowid.Guidance.Email

  alias Firmowid.Billing.AssistantEmail
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.LocalDate

  @window_days 14

  @impl true
  def key, do: :assistant_welcome_end

  @impl true
  def due?(organization, today) do
    days_since_end = Date.diff(today, LocalDate.of(organization.welcome_period_ends_at))

    basic_assistant?(organization.billing_plan) and days_since_end in 1..@window_days
  end

  @impl true
  def audience, do: :admin

  # A company that chose a plan with the most capable model since then has nothing to lose.
  @impl true
  def content(%{organization: %{billing_plan: plan}}) do
    if basic_assistant?(plan), do: {:ok, %{variant: plan}}, else: :skip
  end

  @impl true
  def build(recipient, %{variant: plan}), do: AssistantEmail.build_welcome_end(recipient, plan)

  defp basic_assistant?(plan),
    do: PlanCatalog.includes?(plan, :assistant) and not PlanCatalog.includes?(plan, :advanced_assistant)
end
