defmodule Firmowid.Invoicing.Changes.LockIssuance do
  @moduledoc """
  Holds the organization's issuance lock (`Numbering.lock_issuance/1`) for the transaction that
  numbers an invoice, so the number `Validations.CheckInvoiceNumberFree` then finds free inside it
  stays free until the invoice is saved.

  Comes before every change that locks a row: an issuance waiting for this lock while it holds an
  invoice would deadlock with a correction of that invoice, which holds this lock and references it.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.SalesInvoice.Numbering

  @doc "Takes the lock as the first step inside the transaction."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      :ok = Numbering.lock_issuance(context.tenant)
      changeset
    end)
  end
end
