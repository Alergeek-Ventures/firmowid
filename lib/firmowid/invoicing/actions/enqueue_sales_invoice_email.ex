defmodule Firmowid.Invoicing.Actions.EnqueueSalesInvoiceEmail do
  @moduledoc """
  Enqueues a sales invoice email delivery job, to the buyer or to one of the invoice's third parties.
  """

  use Ash.Resource.Actions.Implementation

  alias Firmowid.Invoicing.Workers.SalesInvoiceEmailWorker

  require Logger

  @impl true
  def run(input, _opts, context) do
    sales_invoice_id = input.arguments.sales_invoice_id
    delivery_type = input.arguments.delivery_type

    # The buyer's job states a null third party too: Oban's uniqueness compares the jobs' arguments
    # by containment, so without the key it would match a third party's job of the invoice.
    %{
      "organization_id" => context.tenant,
      "sales_invoice_id" => sales_invoice_id,
      "delivery_type" => Atom.to_string(delivery_type),
      "third_party_id" => input.arguments[:third_party_id]
    }
    |> SalesInvoiceEmailWorker.new()
    |> Firmowid.Oban.insert(skip_organization_id: true)
    |> case do
      {:ok, _job} ->
        Logger.info(
          "Enqueued sales invoice email invoice_id=#{sales_invoice_id} delivery_type=#{delivery_type} org=#{context.tenant}"
        )

        {:ok, :enqueued}

      {:error, reason} ->
        {:error, reason}
    end
  end
end
