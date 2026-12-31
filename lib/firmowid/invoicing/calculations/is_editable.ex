defmodule Firmowid.Invoicing.Calculations.IsEditable do
  @moduledoc """
  Determines whether a sales invoice can be edited.

  Module calc because the KOR case requires self-referential relationship
  traversal: checking if this correction is the latest among its parent's
  corrections. Cannot be expressed in pure `expr()`.

  Rules:
  1. Draft (no invoice_number) → true
  2. On its way to KSeF, or a correction from before KSeF was mandatory → false
     (`SubmissionInfo.edit_unavailable?/2`)
  3. KOR → true only if this is the latest correction of the corrected invoice
  4. Correctable (an issued VAT invoice) → true only without corrections
  5. Otherwise → false, e.g. an advance invoice

  A document under the margin scheme, or a correction of one, is never editable: Firmowid issues
  no corrections of it.
  """
  use Ash.Resource.Calculation

  alias Firmowid.Ksef.SubmissionInfo

  @impl true
  def load(_query, _opts, _context) do
    [
      :invoice_number,
      :ksef_invoice_kind,
      :ksef_number,
      :ksef_exemption,
      :ksef_offline_xml,
      :locked_at,
      :corrected_invoice_id,
      :ksef_submission_status,
      :corrections,
      :is_correctable,
      :margin_scheme,
      corrected_invoice: [:margin_scheme, :corrections]
    ]
  end

  @impl true
  def calculate(records, _opts, _context) do
    Enum.map(records, fn invoice ->
      is_nil(invoice.invoice_number) or
        (not SubmissionInfo.edit_unavailable?(invoice, %SubmissionInfo{
           status: invoice.ksef_submission_status
         }) and
           latest_document?(invoice))
    end)
  end

  defp latest_document?(%{margin_scheme: scheme}) when not is_nil(scheme), do: false

  defp latest_document?(%{corrected_invoice: %{margin_scheme: scheme}}) when not is_nil(scheme), do: false

  defp latest_document?(%{ksef_invoice_kind: :kor, corrected_invoice: %{corrections: corrections}} = invoice)
       when is_list(corrections) do
    case List.last(corrections) do
      nil -> false
      latest -> latest.id == invoice.id
    end
  end

  defp latest_document?(%{is_correctable: true, corrections: corrections}) when is_list(corrections) do
    Enum.empty?(corrections)
  end

  defp latest_document?(%{}), do: false
end
