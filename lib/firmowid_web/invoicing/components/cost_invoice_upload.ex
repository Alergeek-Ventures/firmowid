defmodule FirmowidWeb.Invoicing.Components.CostInvoiceUpload do
  @moduledoc """
  Turns files uploaded in a LiveView into cost invoices: each becomes a blob
  that is read in the background. Tells the user about a file that is already
  in the system, already being read, or that could not be read, and counts
  the files still on their way for the upload badge.
  """

  use FirmowidWeb, :html

  alias Ash.Notifier.Notification
  alias Firmowid.Blobs
  alias Firmowid.Blobs.Blob
  alias Firmowid.Invoicing.InvoiceMatching
  alias FirmowidWeb.Billing.Utilities.OcrLimit
  alias FirmowidWeb.Infrastructure.Components.BlobProcessingToasts
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias Phoenix.LiveView
  alias Phoenix.LiveView.Rendered
  alias Phoenix.LiveView.UploadEntry

  @doc """
  What `Phoenix.LiveView.allow_upload/3` accepts as a cost invoice: a PDF or an
  image of a type OpenAI reads.
  """
  @spec upload_options() :: keyword()
  def upload_options, do: [max_entries: 50, accept: ~w(.pdf .png .jpg .jpeg .webp .gif), auto_upload: true]

  attr :upload, Phoenix.LiveView.UploadConfig, required: true
  attr :class, :any, default: nil, doc: "where the overlay sits over its positioned parent"

  @doc """
  Renders the overlay that takes cost invoice files dropped anywhere on the page:
  it covers its positioned parent while a file is dragged over the page.
  """
  @spec drop_overlay(map()) :: Rendered.t()
  def drop_overlay(assigns) do
    [drop_before, drop_after] =
      "Drag invoices here to%{line_break}upload them to Firmowid."
      |> gettext(line_break: "__BREAK__")
      |> String.split("__BREAK__", parts: 2)

    assigns = assign(assigns, drop_before: drop_before, drop_after: drop_after)

    ~H"""
    <div
      id="file-drop-overlay"
      class={[
        "absolute z-20 hidden rounded-lg border-2 border-teal-200 bg-[#EDF5F599] opacity-60 transition-opacity",
        @class
      ]}
      phx-hook="FileUploadDragNDrop"
      phx-drop-target={@upload.ref}
    >
      <div class="sticky top-0 flex size-full max-h-dvh items-center justify-center">
        <div class="flex w-fit flex-col items-center gap-6 rounded-sm bg-teal-200 px-10 pt-6 pb-8 text-teal-700">
          <.icon name="hero-cloud-arrow-up" class="size-16" />
          <p class="text-center text-xl font-medium">
            {@drop_before}<br />{@drop_after}
          </p>
          <p class="max-w-sm text-center text-sm text-teal-600">
            {gettext("(max 50 files, PDF, JPG and PNG)")}
          </p>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  Assigns how many files of the `:file` upload are still being sent
  (`currently_uploading_count`) and how many cost invoice files the
  organization is still reading (`processing_blobs_count`), or, with a `transaction_id`,
  how many of those an upload on that transaction's page sent.
  """
  @spec assign_counts(LiveView.Socket.t(), keyword()) :: LiveView.Socket.t()
  def assign_counts(socket, opts \\ []) do
    currently_uploading_count =
      case socket.assigns do
        %{uploads: %{file: upload}} -> Enum.count(upload.entries, &(!&1.done?))
        _no_upload -> 0
      end

    assign(socket,
      currently_uploading_count: currently_uploading_count,
      processing_blobs_count:
        Blobs.get_processing_blobs_count(
          :cost_invoice,
          socket.assigns.ash_scope,
          opts[:transaction_id]
        )
    )
  end

  @doc """
  Drops each file of the upload that was rejected (too large or of a
  wrong type) with a toast: left in place, it would hold back the files chosen
  after it.
  """
  @spec cancel_rejected(LiveView.Socket.t(), atom()) :: LiveView.Socket.t()
  def cancel_rejected(socket, name \\ :file) do
    Enum.reduce(socket.assigns.uploads[name].entries, socket, fn
      %{valid?: false} = entry, socket ->
        LiveToast.send_toast(:error, entry.client_name, title: gettext("Could not upload the file"))

        LiveView.cancel_upload(socket, name, entry.ref)

      _entry, socket ->
        socket
    end)
  end

  @doc """
  Consumes the uploaded entries and returns what became of each, as
  `Firmowid.Blobs.create_or_retry_cost_invoice_blob/4` reports it. That
  function describes `opts`: `:processing_metadata` and `:replaces`.
  """
  @spec consume(LiveView.Socket.t(), [UploadEntry.t()], keyword()) :: [term()]
  def consume(socket, entries, opts \\ []) do
    scope = socket.assigns.ash_scope

    for entry <- entries do
      LiveView.consume_uploaded_entry(socket, entry, fn %{path: path} ->
        result =
          Blobs.create_or_retry_cost_invoice_blob(
            path,
            entry.client_type,
            entry.client_name,
            [scope: scope] ++ opts
          )

        toast(result)
        with {:error, error} <- result, do: OcrLimit.toast_refusal(error, entry.client_name)
        {:ok, result}
      end)
    end
  end

  @doc """
  The same as `consume/3` for files added to a transaction, which takes the invoice when they match.
  A file already read into a pending invoice gets the same chance to join it as a new one.
  """
  @spec consume_for_transaction(
          LiveView.Socket.t(),
          [UploadEntry.t()],
          Ash.UUID.t()
        ) :: [term()]
  def consume_for_transaction(socket, entries, transaction_id) do
    results = consume(socket, entries, processing_metadata: %{"transaction_id" => transaction_id})

    for {:ok, {:existing_cost_invoice, cost_invoice}} <- results do
      InvoiceMatching.match_cost_invoice_to_transaction(
        cost_invoice.id,
        transaction_id,
        InvoiceMatching.matcher_scope(cost_invoice.organization_id)
      )
    end

    results
  end

  @doc """
  Tells the user when a blob notification says a cost invoice file could not
  be read. Views subscribed to the organization's `blob:updated` and
  `blob:destroyed` topics pass their notifications here.
  """
  @spec toast_failure(Notification.t()) :: :ok
  def toast_failure(%Notification{resource: Blob, data: %{processing_target: :cost_invoice} = blob} = notification) do
    case notification do
      %{action: %{type: :update}} when blob.processing_state == :failed ->
        BlobProcessingToasts.show_failure_toast(blob)

      %{action: %{type: :destroy}, metadata: %{reason: :processing_failed}} ->
        LiveToast.send_toast(:error, blob.original_filename, title: gettext("Could not upload the file"))

      %{action: %{type: :destroy}, metadata: %{reason: :invalid_document}} ->
        LiveToast.send_toast(
          :error,
          gettext(
            "The file %{filename} does not contain the required data. Make sure you are uploading an invoice, receipt or bill.",
            filename: blob.original_filename
          ),
          title: gettext("Invalid document")
        )

      _other ->
        nil
    end

    :ok
  end

  def toast_failure(%Notification{}), do: :ok

  defp toast({:ok, {:existing_cost_invoice, cost_invoice}}) do
    LiveToast.send_toast(
      :info,
      gettext("This invoice is already in the system."),
      title: gettext("Duplicate file"),
      action: fn assigns ->
        assigns = assign(assigns, :cost_invoice_id, cost_invoice.id)

        ~H"""
        <FirmowidWeb.Core.Toast.view_action navigate={Navigation.cost_invoice_show_path(@cost_invoice_id)} />
        """
      end
    )
  end

  defp toast({:ok, :blob_already_processing}) do
    LiveToast.send_toast(:info, gettext("This file is already being processed."))
  end

  defp toast({:ok, :blob_reprocessing_started}) do
    LiveToast.send_toast(:info, gettext("The file was added to the processing queue again."))
  end

  defp toast({:error, :blob_already_exists}) do
    LiveToast.send_toast(:info, gettext("This invoice is already in the system."))
  end

  defp toast(_created_or_failed), do: nil
end
