defmodule Firmowid.Guidance.Emails.Assistant do
  @moduledoc """
  The email that shows the assistant (`Firmowid.Billing.AssistantEmail`) to the admins of a
  company on any plan with the assistant, from the fourteenth day after the organization was
  created. Its variant is the plan; below the plans with the most capable model it also tells
  the model and the questions of the welcome period and after it.
  """
  @behaviour Firmowid.Guidance.Email

  alias Firmowid.Billing.AssistantEmail
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Guidance

  @impl true
  def key, do: :assistant

  @impl true
  def due?(organization, today) do
    PlanCatalog.includes?(organization.billing_plan, :assistant) and
      Guidance.days_since_signup(organization, today) >= 14
  end

  @impl true
  def audience, do: :admin

  # The plan may have changed since the dispatcher queued it: a company whose plan no longer
  # includes the assistant waits, as it gets the email once it chooses such a plan again.
  @impl true
  def content(%{organization: %{billing_plan: plan} = organization, scope: scope}) do
    if PlanCatalog.includes?(plan, :assistant) do
      %{in_welcome_period?: welcome?} = Ash.load!(organization, :in_welcome_period?, scope: scope)
      {:ok, %{variant: plan, welcome?: welcome?}}
    else
      :later
    end
  end

  @impl true
  def build(recipient, content), do: AssistantEmail.build(recipient, content)
end
