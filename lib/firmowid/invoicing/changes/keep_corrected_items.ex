defmodule Firmowid.Invoicing.Changes.KeepCorrectedItems do
  @moduledoc """
  Gives an imported correction that lists no lines the lines of the state it corrects.

  FA(3) leaves out the lines of a correction that changes none of them, as `InvoiceRenderer`
  does for a correction of the buyer's details, while a correction in Firmowid keeps its
  complete state after the correction. That state before it is the latest one in the chain of
  the invoice `LinkCorrectedKsefInvoice` linked, as for a correction issued in Firmowid.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.SalesInvoice

  @item_fields [:index, :name, :quantity, :unit, :unit_price, :discount, :vat_rate, :gtu]

  @doc "Sets a linked correction's missing `sales_invoice_items` argument from the latest state."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    corrected_invoice_id = Ash.Changeset.get_attribute(changeset, :corrected_invoice_id)

    if is_nil(Ash.Changeset.get_argument(changeset, :sales_invoice_items)) and
         not is_nil(corrected_invoice_id),
       do: keep_items(changeset, corrected_invoice_id, Ash.Context.to_opts(context)),
       else: changeset
  end

  defp keep_items(changeset, corrected_invoice_id, opts) do
    with {:ok, corrected} <-
           SalesInvoice.by_id(
             corrected_invoice_id,
             Keyword.put(opts, :load, [:effective_snapshot])
           ),
         {:ok, latest} <- Ash.load(corrected.effective_snapshot, [:sales_invoice_items], opts) do
      items = Enum.map(latest.sales_invoice_items, &Map.take(&1, @item_fields))
      Ash.Changeset.set_argument(changeset, :sales_invoice_items, items)
    else
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end
end
