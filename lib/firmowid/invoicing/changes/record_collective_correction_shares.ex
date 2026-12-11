defmodule Firmowid.Invoicing.Changes.RecordCollectiveCorrectionShares do
  @moduledoc """
  Splits an imported collective correction across the invoices it corrects.

  `LinkCorrectedKsefInvoice` leaves a correction of several invoices unlinked and puts the
  invoices it resolved in the changeset context. This change divides the correction's VAT rate
  group differences among them (see `Firmowid.Invoicing.Services.CollectiveCorrectionSplit`) and,
  once the correction row is saved, stores one share per invoice in the same transaction.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceCorrectionShare
  alias Firmowid.Invoicing.Services.CollectiveCorrectionSplit

  @doc "Records the shares of a collective correction from the invoices in the changeset context."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    case changeset.context[:collective_correction_invoices] do
      nil ->
        changeset

      invoices ->
        ksef_vat = Ash.Changeset.get_argument(changeset, :ksef_vat)

        shares =
          invoices |> Enum.map(&effective_state/1) |> CollectiveCorrectionSplit.split(ksef_vat)

        opts = Ash.Context.to_opts(context)

        Ash.Changeset.after_action(changeset, fn _changeset, invoice ->
          create_shares(invoice, shares, opts)
        end)
    end
  end

  # The invoice's current state: the items and gross total after its latest issued correction.
  defp effective_state(%SalesInvoice{latest_correction: %SalesInvoice{} = latest} = invoice) do
    %{id: invoice.id, items: latest.sales_invoice_items, gross: latest.gross_value}
  end

  defp effective_state(%SalesInvoice{} = invoice) do
    %{id: invoice.id, items: invoice.sales_invoice_items, gross: invoice.gross_value}
  end

  defp create_shares(invoice, [], _opts), do: {:ok, invoice}

  defp create_shares(invoice, shares, opts) do
    opts = Keyword.put(opts, :tenant, invoice.organization_id)

    Enum.reduce_while(shares, {:ok, invoice}, fn share, _acc ->
      share = Map.put(share, :correction_id, invoice.id)

      case SalesInvoiceCorrectionShare.create(share, opts) do
        {:ok, _share} ->
          {:cont, {:ok, invoice}}

        {:error, error} ->
          {:halt, {:error, error}}
      end
    end)
  end
end
