defmodule Firmowid.Invoicing.Validations.NotMatched do
  @moduledoc """
  Rejects skipping an invoice already matched with a payment.

  ## Options

    * `:paid_elsewhere` — a boolean calculation of the invoice that is true when a payment for it
      is linked to another document
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidChanges

  @impl true
  def validate(changeset, opts, context) do
    paid_elsewhere = List.wrap(opts[:paid_elsewhere])

    invoice =
      Ash.load!(
        changeset.data,
        [:reconciliation_status | paid_elsewhere],
        Ash.Context.to_opts(context)
      )

    if invoice.reconciliation_status == :matched or
         Enum.any?(paid_elsewhere, &Map.fetch!(invoice, &1)) do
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
