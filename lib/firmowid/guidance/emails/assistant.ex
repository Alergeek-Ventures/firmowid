defmodule Firmowid.Guidance.Emails.Assistant do
  @moduledoc """
  The email that shows the assistant (`Firmowid.Billing.AssistantEmail`) to the admins of a
  company whose plan includes it (Przedsiębiorca and Firma), from the fourteenth day after
  the organization was created. Its variant is the plan.
  """
  @behaviour Firmowid.Guidance.Email

  alias Firmowid.Billing.AssistantEmail
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Guidance

  @impl true
  def key, do: :assistant

  @impl true
  def due?(organization, today) do
    PlanCatalog.includes?(organization.billing_plan, :advanced_assistant) and
      Guidance.days_since_signup(organization, today) >= 14
  end

  @impl true
  def audience, do: :admin

  # The plan may have changed since the dispatcher queued it: a company whose plan no longer
  # includes the assistant on the most capable model waits, as it gets the email once it
  # chooses such a plan again.
  @impl true
  def content(%{organization: %{billing_plan: plan}}) do
    if PlanCatalog.includes?(plan, :advanced_assistant), do: {:ok, %{variant: plan}}, else: :later
  end

  @impl true
  def build(recipient, _content), do: AssistantEmail.build(recipient)
end
