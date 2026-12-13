defmodule Firmowid.Invoicing.Changes.DropStatedAmounts do
  @moduledoc """
  Drops the amounts a document states from the lines entered in Firmowid.

  Only an import records what a document states for its lines; a draft or a correction written
  here shows Firmowid's own calculation instead, so their lines state none. A correction then
  inherits those of the lines it repeats (`InheritStatedAmounts`).
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.Changes.InheritStatedAmounts

  @doc "Drops the stated amounts of the `sales_invoice_items` argument."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, _context) do
    case Ash.Changeset.get_argument(changeset, :sales_invoice_items) do
      items when is_list(items) ->
        Ash.Changeset.set_argument(
          changeset,
          :sales_invoice_items,
          InheritStatedAmounts.inherit([], items)
        )

      _unchanged ->
        changeset
    end
  end
end
