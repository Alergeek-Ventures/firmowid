defmodule Firmowid.Finances.Notifiers.BankConnectionCompleted do
  @moduledoc """
  Reports a completed bank connection once a requisition is accepted.

  The status check accepts a requisition in a background job, so the connection counts once,
  whether its owner has closed the page or has several open. The job knows no session, so the
  event names the organization's owner (see `Firmowid.Analytics.capture_bank_connection_completed/1`).
  """

  use Ash.Notifier

  alias Ash.Notifier.Notification
  alias Firmowid.Analytics

  @doc false
  @impl true
  @spec notify(Notification.t()) :: :ok
  def notify(%Notification{action: %{name: :accept}, data: %{organization_id: organization_id}}) do
    Analytics.capture_bank_connection_completed(organization_id)
  end

  def notify(_notification), do: :ok
end
