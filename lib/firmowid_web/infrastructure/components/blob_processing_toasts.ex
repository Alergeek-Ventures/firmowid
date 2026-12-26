defmodule FirmowidWeb.Infrastructure.Components.BlobProcessingToasts do
  @moduledoc """
  Shared LiveToast helpers for blob AI/processing failures.
  """

  use FirmowidWeb, :html

  alias Firmowid.Blobs.Blob
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  @doc """
  Shows an error toast for a failed blob processing result.
  """
  @spec show_failure_toast(Blob.t()) :: any()
  def show_failure_toast(%Blob{original_filename: filename, processing_metadata: metadata}) do
    case processing_failure_reason(metadata) do
      :duplicate_ksef_invoice ->
        LiveToast.send_toast(
          :info,
          processing_failure_message(metadata, filename),
          title: gettext("Duplicate invoice"),
          action: fn assigns ->
            assigns = assign(assigns, :cost_invoice_id, duplicate_cost_invoice_id(metadata))

            ~H"""
            <FirmowidWeb.Core.Toast.view_action navigate={Navigation.cost_invoice_show_path(@cost_invoice_id)} />
            """
          end
        )

      :invalid_document ->
        LiveToast.send_toast(
          :error,
          processing_failure_message(metadata, filename),
          title: gettext("Invalid document")
        )

      :missing_salary_metadata ->
        LiveToast.send_toast(
          :error,
          processing_failure_message(metadata, filename),
          title: gettext("Missing salary data")
        )

      _ ->
        LiveToast.send_toast(
          :error,
          processing_failure_message(metadata, filename),
          title: gettext("Could not upload the file")
        )
    end
  end

  @doc """
  Shows a success toast for a successfully processed blob.
  """
  @spec show_success_toast(Blob.t(), atom() | nil) :: any()
  def show_success_toast(blob, type \\ nil)

  def show_success_toast(%Blob{}, :employment_contract) do
    LiveToast.send_toast(
      :success,
      gettext("Employee document added.")
    )
  end

  def show_success_toast(%Blob{}, _) do
    LiveToast.send_toast(:success, gettext("The file has been uploaded."))
  end

  @doc "Why the file could not be read, in the user's language."
  @spec failure_message(Blob.t()) :: String.t()
  def failure_message(%Blob{original_filename: filename, processing_metadata: metadata}),
    do: processing_failure_message(metadata, filename)

  defp processing_failure_reason(%{"error_code" => "invalid_document"}), do: :invalid_document
  defp processing_failure_reason(%{error_code: "invalid_document"}), do: :invalid_document
  defp processing_failure_reason(%{"error" => ":invalid_document"}), do: :invalid_document
  defp processing_failure_reason(%{error: ":invalid_document"}), do: :invalid_document

  defp processing_failure_reason(%{"error_code" => "duplicate_ksef_invoice"}), do: :duplicate_ksef_invoice

  defp processing_failure_reason(%{error_code: "duplicate_ksef_invoice"}), do: :duplicate_ksef_invoice

  defp processing_failure_reason(%{"error_code" => "missing_salary_metadata"}), do: :missing_salary_metadata

  defp processing_failure_reason(%{error_code: "missing_salary_metadata"}), do: :missing_salary_metadata

  defp processing_failure_reason(%{"error" => ":missing_salary_metadata"}), do: :missing_salary_metadata

  defp processing_failure_reason(%{error: ":missing_salary_metadata"}), do: :missing_salary_metadata

  defp processing_failure_reason(_), do: :processing_failed

  defp duplicate_cost_invoice_id(%{"cost_invoice_id" => id}), do: id
  defp duplicate_cost_invoice_id(%{cost_invoice_id: id}), do: id

  defp processing_failure_message(%{"unreadable_fields" => [_ | _] = fields}, _filename),
    do: unreadable_fields_message(fields)

  defp processing_failure_message(%{unreadable_fields: [_ | _] = fields}, _filename),
    do: unreadable_fields_message(fields)

  # The message is a msgid stored by the processing job; older blobs hold Polish text.
  defp processing_failure_message(%{"error_message" => message}, _filename) when is_binary(message),
    do: Gettext.gettext(Firmowid.Gettext, message)

  defp processing_failure_message(%{error_message: message}, _filename) when is_binary(message),
    do: Gettext.gettext(Firmowid.Gettext, message)

  defp processing_failure_message(_metadata, filename), do: filename

  defp unreadable_fields_message(fields) do
    labels = Enum.map_join(fields, ", ", &(&1 |> unreadable_field_label() |> String.downcase()))
    gettext("Could not read from the file: %{fields}.", fields: labels)
  end

  # The required fields of Firmowid.Blobs.Utils.ProcessCostInvoiceBlob.
  defp unreadable_field_label("seller"), do: gettext("Seller")
  defp unreadable_field_label("invoice_identifier"), do: gettext("Invoice number")
  defp unreadable_field_label("sale_date"), do: gettext("Sale date")
  defp unreadable_field_label("issue_date"), do: gettext("Issue date")
  defp unreadable_field_label("due_date"), do: gettext("Due date")
  defp unreadable_field_label("total_amount"), do: gettext("Amount")
  defp unreadable_field_label("currency"), do: gettext("Currency")
  defp unreadable_field_label("items_list"), do: gettext("Items")
end
