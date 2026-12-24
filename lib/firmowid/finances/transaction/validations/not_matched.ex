defmodule Firmowid.Finances.Transaction.Validations.NotMatched do
  @moduledoc "Rejects changes to a transaction already linked to an invoice, a salary, a business trip or an expected transaction."
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidChanges

  @impl true
  def validate(changeset, _opts, context) do
    transaction = Ash.load!(changeset.data, :reconciliation_status, Ash.Context.to_opts(context))

    if transaction.reconciliation_status == :matched do
      {:error,
       InvalidChanges.exception(
         fields: [:skip_invoicing],
         message: gettext_noop("The transaction is already matched. Unlink it first.")
       )}
    else
      :ok
    end
  end
end
