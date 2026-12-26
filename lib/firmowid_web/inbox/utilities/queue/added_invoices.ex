defmodule FirmowidWeb.Inbox.Utilities.Queue.AddedInvoices do
  @moduledoc """
  What became of the invoice files added to transfers right in the inbox (`MissingInvoices`).

  A transfer takes the invoice read from its file on its own when they surely belong together
  (`Firmowid.Invoicing.InvoiceMatching.match_cost_invoice_to_transaction/3`), and leaves the inbox.
  Otherwise its item shows the invoice beside the transfer and asks whether to connect them.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Blobs.Blob
  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias FirmowidWeb.Inbox.Utilities.Queue.Books
  alias FirmowidWeb.Inbox.Utilities.Queue.Item

  require Ash.Query

  @typedoc "Ids of files (`Firmowid.Blobs.Blob`), the last added first, by the id of their transfer."
  @type files :: %{String.t() => [String.t()]}

  @doc "The files still being read, also those added on the transfer's page or by someone else."
  @spec reading(Ash.Scope.t()) :: files()
  def reading(scope) do
    :cost_invoice
    |> Blob.list_processing!(nil,
      scope: scope,
      query: [select: [:id, :processing_metadata], sort: [inserted_at: :desc]]
    )
    |> Enum.filter(&is_map_key(&1.processing_metadata, "transaction_id"))
    |> Enum.group_by(& &1.processing_metadata["transaction_id"], & &1.id)
  end

  @doc "Puts the invoices read from `files` on the items of their transfers."
  @spec offer([Item.t()], files(), Ash.Scope.t()) :: [Item.t()]
  def offer(items, files, scope) do
    transaction_ids = for %{invoice_for: id} <- items, is_map_key(files, id), do: id

    if transaction_ids == [] do
      items
    else
      invoices =
        files |> Map.take(transaction_ids) |> Map.values() |> Enum.concat() |> invoices(scope)

      transactions =
        %{ids: transaction_ids}
        |> Finances.list_transactions!(scope: scope)
        |> Map.new(&{&1.id, &1})

      Enum.map(items, fn item ->
        with %{invoice_for: id} when is_map_key(transactions, id) <- item,
             %CostInvoice{} = invoice <- Enum.find_value(files[id], &invoices[&1]) do
          offer_invoice(item, invoice, transactions[id])
        else
          _nothing_read -> item
        end
      end)
    end
  end

  # The invoices by the file each was read from. A file of an invoice that KSeF brought before makes
  # no second one and names the first.
  defp invoices(file_ids, scope) do
    invoice_ids =
      for %{id: file_id, processing_metadata: %{"cost_invoice_id" => invoice_id}} <-
            read_files(file_ids, :failed, scope),
          into: %{},
          do: {invoice_id, file_id}

    read_ids = file_ids |> read_files(:succeeded, scope) |> Enum.map(& &1.id)

    %{}
    |> Invoicing.list_cost_invoices!(
      scope: scope,
      query: Ash.Query.filter(CostInvoice, blob_id in ^read_ids or id in ^Map.keys(invoice_ids)),
      load: [:reconciliation_status | Books.cost_loads()]
    )
    |> Map.new(&{Map.get(invoice_ids, &1.id, &1.blob_id), &1})
  end

  defp read_files(ids, state, scope) do
    Blob
    |> Ash.Query.filter(id in ^ids and processing_state == ^state)
    |> Ash.Query.select([:id, :processing_metadata])
    |> Ash.read!(scope: scope)
  end

  defp offer_invoice(item, %{reconciliation_status: :pending} = invoice, transaction) do
    # Not the main button: that one stays on the closed row, where the invoice cannot be seen.
    connect = %{
      action: :confirm_match,
      record_id: "cost:#{invoice.id}:#{transaction.id}",
      label: pgettext("inbox action", "Connect"),
      primary?: false
    }

    item
    |> show_invoice(invoice, transaction)
    |> Map.merge(%{
      context: gettext("We are not sure this invoice belongs to this transfer."),
      decisions: [connect | item.decisions]
    })
  end

  # Matched to another transfer, or skipped as paid outside of Firmowid.
  defp offer_invoice(item, invoice, transaction) do
    item
    |> show_invoice(invoice, transaction)
    |> Map.put(:context, gettext("This invoice is already settled."))
  end

  defp show_invoice(item, invoice, transaction), do: Map.put(item, :invoice, Books.invoice_sheet(invoice, transaction))
end
