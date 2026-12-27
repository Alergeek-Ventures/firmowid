defmodule Firmowid.Invoicing.ExpectedInvoice.Changes.FollowCycle do
  @moduledoc "Takes the data of an occurrence from its cycle, dropping what a person changed in it."
  use Ash.Resource.Change

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.RecurringInvoice.Occurrences

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      id = Ash.Changeset.get_attribute(changeset, :recurring_invoice_id)

      case Invoicing.get_recurring_invoice(id, Ash.Context.to_opts(context)) do
        {:ok, cycle} ->
          planned = Occurrences.planned(cycle, Ash.Changeset.get_attribute(changeset, :period))

          Ash.Changeset.force_change_attributes(
            changeset,
            Map.merge(planned, %{edited_at: nil, issue_failure: nil})
          )

        {:error, error} ->
          Ash.Changeset.add_error(changeset, error)
      end
    end)
  end
end
