defmodule Firmowid.Invoicing.Changes.CaptureInvoiceCreated do
  @moduledoc """
  Captures one `invoice_created` event after an invoice has been issued.

  The issuing action names its path in the action context (`:analytics_source`), so dashboards can
  tell a user-issued invoice from an automatic one. A call that names no path captures nothing.
  Only the actions that number an invoice carry this change, so a saved draft is never counted,
  and a failed issue never reaches the hook. An invoice KSeF rejects and the app returns to draft
  is issued again, so it reports one event for each issue.

  A company API key (see `Firmowid.Core.ServiceAccount`) has no user behind the invoice, so its
  event is attributed to the organization alone.
  """

  use Ash.Resource.Change

  alias Firmowid.Analytics
  alias Firmowid.Core.ServiceAccount
  alias Firmowid.Core.User

  @doc false
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    case changeset.context[:analytics_source] do
      nil ->
        changeset

      source ->
        Ash.Changeset.after_transaction(changeset, fn
          _changeset, {:ok, _invoice} = result ->
            capture(context, source)
            result

          _changeset, error ->
            error
        end)
    end
  end

  defp capture(%{actor: %User{} = user, tenant: organization_id}, source) when not is_nil(organization_id) do
    Analytics.capture_business_event(:invoice_created, user, organization_id, %{source: source})
  end

  defp capture(%{actor: %ServiceAccount{} = actor, tenant: organization_id}, source) when not is_nil(organization_id) do
    Analytics.capture_business_event(:invoice_created, actor, organization_id, %{source: source})
  end

  defp capture(_context, _source), do: :ok
end
