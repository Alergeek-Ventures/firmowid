defmodule Firmowid.Invoicing.Validations.NotMatched do
  @moduledoc "Rejects skipping an invoice already matched with a payment."
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidChanges

  @impl true
  def validate(changeset, _opts, context) do
    invoice = Ash.load!(changeset.data, :reconciliation_status, Ash.Context.to_opts(context))

    if invoice.reconciliation_status == :matched do
      {:error,
       InvalidChanges.exception(
         fields: [],
         message: gettext_noop("The invoice is already matched with a payment. Unlink it first.")
       )}
    else
      :ok
    end
  end
end
