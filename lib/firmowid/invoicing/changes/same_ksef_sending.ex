defmodule Firmowid.Invoicing.Changes.SameKsefSending do
  @moduledoc """
  Lets a withdrawal from KSeF through only while the invoice is in the same sending as when it was
  read. Once another job withdrew the invoice or sends it again, the update is refused
  (`StaleRecord`), so it does not unlock an invoice on its way to KSeF.
  """
  use Ash.Resource.Change

  require Ash.Expr

  @impl true
  def change(changeset, _opts, _context) do
    checksum = changeset.data.ksef_invoice_checksum

    Ash.Changeset.filter(
      changeset,
      Ash.Expr.expr(is_not_distinct_from(ksef_invoice_checksum, ^checksum))
    )
  end
end
