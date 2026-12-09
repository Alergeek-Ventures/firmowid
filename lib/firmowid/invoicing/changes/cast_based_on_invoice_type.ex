defmodule Firmowid.Invoicing.Changes.CastBasedOnInvoiceType do
  @moduledoc """
  Ash change that enforces field constraints based on invoice type.

  Currency and reverse charge come from the buyer (`DeriveWizardBuyerDefaults`): a
  consumer abroad pays Polish VAT on a `:poland` invoice in their own currency.

  When `invoice_type` changes to `:foreign`, clears the cash accounting choice
  (`is_cash_account` back to not chosen): a foreign invoice never uses it.

  Only acts on actual `invoice_type` changes, not on every update.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    if Ash.Changeset.changing_attribute?(changeset, :invoice_type) do
      apply_invoice_type_constraints(changeset)
    else
      changeset
    end
  end

  defp apply_invoice_type_constraints(changeset) do
    case Ash.Changeset.get_attribute(changeset, :invoice_type) do
      :foreign -> Ash.Changeset.force_change_attribute(changeset, :is_cash_account, nil)
      _ -> changeset
    end
  end
end
