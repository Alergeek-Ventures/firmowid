defmodule Firmowid.Finances.Notifiers.OnboardingStepCompleted do
  @moduledoc """
  Reports the bank step of the first steps once a requisition is accepted.

  The status check accepts a requisition in a background job, so the step counts even when the
  owner has already left the first steps page. Only an acceptance counts: a bank account connected
  later, after the setup, belongs to no step (see `Firmowid.Analytics.capture_onboarding_step/2`).
  """

  use Ash.Notifier

  alias Ash.Notifier.Notification
  alias Firmowid.Analytics

  @doc false
  @impl true
  @spec notify(Notification.t()) :: :ok
  def notify(%Notification{action: %{name: :accept}, data: %{organization_id: organization_id}}) do
    Analytics.capture_onboarding_step(:bank, organization_id)
  end

  def notify(_notification), do: :ok
end
