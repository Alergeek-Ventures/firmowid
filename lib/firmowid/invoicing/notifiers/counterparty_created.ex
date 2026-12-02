defmodule Firmowid.Invoicing.Notifiers.CounterpartyCreated do
  @moduledoc """
  Captures one `counterparty_created` event once the counterparty has been committed.

  A notifier rather than an after-transaction hook: accepting a review suggestion creates the
  counterparty and links the group's invoices in one transaction, so the event may be sent only
  after that whole transaction commits.

  The creating call names its path in the action context (`:analytics_source`); a call that names
  no path captures nothing, so an unannotated creation is never counted as a manual one.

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
    Analytics.capture_business_event(:counterparty_created, user, organization_id, %{
      source: source
    })
  end

  def notify(_notification), do: :ok
end
