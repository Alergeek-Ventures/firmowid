defmodule Firmowid.Invoicing.Actions.WaitForCostInvoiceFiles do
  @moduledoc """
  Waits until the given cost invoice files are read, or until the wait limit runs out, and returns
  the invoice each became or why it did not.
  """

  use Ash.Resource.Actions.Implementation

  alias Firmowid.Blobs
  alias Firmowid.Blobs.Blob
  alias Firmowid.Invoicing
  alias Phoenix.Socket.Broadcast

  require Ash.Query

  # Reading a file usually takes less than a minute; the assistant's whole turn may last 10.
  @max_wait to_timeout(minute: 3)

  @impl true
  def run(input, _opts, context) do
    opts = Ash.Context.to_opts(context)
    deadline = System.monotonic_time(:millisecond) + @max_wait
    # Subscribed before the first read, so no change is missed.
    topics = for event <- ["updated", "destroyed"], do: "blob:#{event}:#{context.tenant}"
    Enum.each(topics, &(:ok = Phoenix.PubSub.subscribe(Firmowid.PubSub, &1)))

    try do
      wait(input.arguments.file_ids, opts, deadline)
    after
      Enum.each(topics, &Phoenix.PubSub.unsubscribe(Firmowid.PubSub, &1))
      flush_blob_messages()
    end
  end

  defp wait(file_ids, opts, deadline) do
    with {:ok, files} <- read_files(file_ids, opts) do
      remaining = deadline - System.monotonic_time(:millisecond)

      if remaining > 0 and Enum.any?(files, &(&1.status == :reading)) do
        receive do
          %Broadcast{topic: "blob:" <> _rest} -> :ok
        after
          remaining -> :ok
        end

        wait(file_ids, opts, deadline)
      else
        {:ok, files}
      end
    end
  end

  defp read_files(file_ids, opts) do
    query = Ash.Query.filter(Blob, id in ^file_ids and processing_target == :cost_invoice)

    with {:ok, blobs} <- Ash.read(query, [domain: Blobs] ++ opts) do
      blobs = Map.new(blobs, &{&1.id, &1})

      Enum.reduce_while(file_ids, {:ok, []}, fn id, {:ok, files} ->
        case file(blobs[id], opts) do
          {:ok, file} -> {:cont, {:ok, files ++ [Map.put(file, :file_id, id)]}}
          {:error, error} -> {:halt, {:error, error}}
        end
      end)
    end
  end

  # A failed file is deleted after 14 days, or once a better one replaces it.
  defp file(nil, _opts), do: {:ok, %{status: :failed, error: "There is no such file any more."}}

  defp file(%{processing_state: state} = blob, _opts) when state in [:pending, :processing],
    do: {:ok, %{status: :reading, file_name: blob.original_filename}}

  # The metadata of a failed file carries an English sentence for the user and, for a duplicate,
  # the invoice from KSeF.
  defp file(%{processing_state: :failed, processing_metadata: metadata} = blob, _opts) do
    {:ok,
     %{
       status: :failed,
       file_name: blob.original_filename,
       error: metadata["error_message"],
       cost_invoice_id: metadata["cost_invoice_id"]
     }}
  end

  defp file(%{processing_state: :succeeded} = blob, opts) do
    loads = [:effective_seller_display_name, :transactions]

    case Invoicing.get_cost_invoice_by_blob_id(
           blob.id,
           [load: loads, not_found_error?: false] ++ opts
         ) do
      {:ok, nil} ->
        {:ok, %{status: :failed, file_name: blob.original_filename, error: "Its invoice was deleted."}}

      {:ok, invoice} ->
        {:ok,
         %{
           status: :added,
           file_name: blob.original_filename,
           cost_invoice_id: invoice.id,
           invoice_identifier: invoice.invoice_identifier,
           seller: invoice.effective_seller_display_name,
           amount: invoice.amount,
           issue_date: invoice.issue_date,
           due_date: invoice.due_date,
           transaction_ids: Enum.map(invoice.transactions, & &1.id)
         }}

      {:error, error} ->
        {:error, error}
    end
  end

  defp flush_blob_messages do
    receive do
      %Broadcast{topic: "blob:" <> _rest} -> flush_blob_messages()
    after
      0 -> :ok
    end
  end
end
