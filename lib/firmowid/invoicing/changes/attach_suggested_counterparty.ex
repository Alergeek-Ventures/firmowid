defmodule Firmowid.Invoicing.Changes.AttachSuggestedCounterparty do
  @moduledoc """
  Resolves the selected counterparty and applies the requested attachment.

  Atomic eligibility checks are enforced in the action-level write filter.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidAttribute
  alias Firmowid.Invoicing.Counterparty

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      counterparty_id = Ash.Changeset.get_argument(changeset, :counterparty_id)
      tenant = changeset.tenant
      actor = context.actor

      case get_counterparty(counterparty_id, actor, tenant) do
        {:ok, %Counterparty{} = counterparty} ->
          Ash.Changeset.force_change_attribute(
            changeset,
            :counterparty_id,
            Counterparty.current_id(counterparty)
          )

        {:ok, nil} ->
          Ash.Changeset.add_error(changeset, not_found_error())

        {:error, error} ->
          Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  defp get_counterparty(counterparty_id, actor, tenant) do
    Counterparty.get(counterparty_id, actor: actor, tenant: tenant, not_found_error?: false)
  end

  defp not_found_error do
    InvalidAttribute.exception(
      field: :counterparty_id,
      message: gettext_noop("Counterparty not found")
    )
  end
end
