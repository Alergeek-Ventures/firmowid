defmodule Firmowid.Timetracker.Notifiers.TimeEntryCreated do
  @moduledoc """
  Captures one `time_entry_created` event once the session has been committed.

  A notifier rather than an after-transaction hook: the overlap resolver creates a session
  together with trims, splits and deletes of other sessions in one transaction, so the event
  may be sent only after that whole transaction commits.

  The creating call names its path in the action context (`:analytics_source`); a call that
  names no path captures nothing. The overlap resolver's split names no path, because the
  remainder it creates is the rest of an existing session, not work the member just entered.

  Nothing is captured in a superuser's session as the user (see `Firmowid.Core.impersonator_id/1`).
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
        changeset: %{context: %{analytics_source: source}},
        data: %{organization_id: organization_id}
      }) do
    Analytics.capture_business_event(:time_entry_created, user, organization_id, %{source: source})
  end

  def notify(_notification), do: :ok
end
