defmodule Firmowid.Invoicing.Changes.MatchStatedAmountDue do
  @moduledoc """
  Gives an imported settlement invoice (ROZ) the amount due its KSeF document states (`P_15`).

  Its lines are the whole order and its deductions the advances it settles, so the grosz an issuer
  rounds differently, which `Firmowid.Invoicing.Changes.VerifyImportedDocument` accepts, would stay
  in the amount the buyer owes. The largest deduction takes it, and the lines stay as in KSeF.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.SalesInvoiceSettlementEntry

  @doc "Compares the saved invoice's amount due with the `ksef_gross_total` argument."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn changeset, invoice ->
      if invoice.ksef_invoice_kind == :settlement,
        do: match(invoice, changeset, Ash.Context.to_opts(context)),
        else: {:ok, invoice}
    end)
  end

  defp match(invoice, changeset, opts) do
    %{amount_due: amount_due, settlement_entries: entries} =
      Ash.load!(invoice, [:amount_due, :settlement_entries], opts)

    stated = Ash.Changeset.get_argument(changeset, :ksef_gross_total)
    difference = Decimal.sub(Money.to_decimal(amount_due), stated)

    if entries == [] or Decimal.eq?(difference, 0) do
      {:ok, invoice}
    else
      largest = Enum.max_by(entries, & &1.amount, Decimal)
      amount = Decimal.add(largest.amount, difference)

      with {:ok, _entry} <-
             SalesInvoiceSettlementEntry.match_document(largest, %{amount: amount}, opts),
           do: {:ok, invoice}
    end
  end
end
