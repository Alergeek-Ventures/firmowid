defmodule Firmowid.Ksef.Notifiers.OnboardingStepCompleted do
  @moduledoc """
  Reports the KSeF step of the first steps once the connection first works.

  The credential marks itself working in a background session, so the step counts even when the
  owner has already left the first steps page, and no page open at that moment decides it. A
  renewal marks a working credential working again; only the move from `:authenticating` is the
  step.

  The owner is attributed through the organization, since the background session is a system
  actor (see `Firmowid.Analytics.capture_onboarding_step/2`).
  """

  use Ash.Notifier

  alias Ash.Notifier.Notification
  alias Firmowid.Analytics

  @doc false
  @impl true
  @spec notify(Notification.t()) :: :ok
  def notify(%Notification{
        action: %{name: :mark_working},
        changeset: %{data: %{status: :authenticating}},
        data: %{organization_id: organization_id}
      }) do
    Analytics.capture_onboarding_step(:ksef, organization_id)
  end

  def notify(_notification), do: :ok
end
