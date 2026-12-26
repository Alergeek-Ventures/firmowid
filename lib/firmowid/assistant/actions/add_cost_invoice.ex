defmodule Firmowid.Assistant.Actions.AddCostInvoice do
  @moduledoc "Sends a file attached in the conversation to be read as a cost invoice."
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Assistant
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Services.CostInvoiceFile
  alias Firmowid.Scope

  @impl true
  def run(input, _opts, context) do
    scope = Scope.new!(context.actor, context.tenant)
    %{attachment_id: id} = input.arguments

    with {:ok, attachment} <-
           Assistant.get_attachment(id,
             scope: scope,
             query: [select: [:file_name, :content_type, :data]]
           ),
         {:ok, content_type} <-
           CostInvoiceFile.content_type(attachment.content_type, attachment.file_name),
         {:ok, outcome} <-
           CostInvoiceFile.add(attachment.data, content_type, attachment.file_name,
             scope: scope,
             transaction_id: input.arguments[:transaction_id],
             replaces: input.arguments[:replaces_file_id]
           ) do
      case outcome do
        {:reading, blob_id} ->
          {:ok, %{status: :reading, file_id: blob_id, cost_invoice_id: nil, transaction_ids: []}}

        {:already_added, cost_invoice_id} ->
          already_added(cost_invoice_id, scope)
      end
    end
  end

  # Read after the match, so the assistant knows whether the named transaction took the invoice.
  defp already_added(cost_invoice_id, scope) do
    with {:ok, invoice} <-
           Invoicing.get_cost_invoice(cost_invoice_id, scope: scope, load: [:transactions]) do
      {:ok,
       %{
         status: :already_added,
         file_id: nil,
         cost_invoice_id: invoice.id,
         transaction_ids: Enum.map(invoice.transactions, & &1.id)
       }}
    end
  end
end
