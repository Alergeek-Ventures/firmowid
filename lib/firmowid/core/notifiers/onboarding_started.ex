defmodule Firmowid.Core.Notifiers.OnboardingStarted do
  @moduledoc """
  Captures one `onboarding_started` event once a company created into the first steps is committed.

  The event follows the creation alone, so opening the page again or reconnecting repeats nothing,
  and a company created already set up is never counted.

  Nothing is captured in a superuser's session as the user (see `Firmowid.Core.impersonator_id/1`):
  the notification carries the signed-in actor of the creation.
  """

  use Ash.Notifier

  alias Ash.Notifier.Notification
  alias Firmowid.Analytics
  alias Firmowid.Core.User

  @doc false
  @impl true
  @spec notify(Notification.t()) :: :ok
  def notify(%Notification{
        action: %{type: :create},
        actor: %User{} = user,
        data: %{id: organization_id, onboarding_completed_at: nil}
      }) do
    Analytics.capture_business_event(:onboarding_started, user, organization_id)
  end

  def notify(_notification), do: :ok
end
