defmodule Firmowid.Invoicing.Services.CostInvoicePdf do
  @moduledoc """
  Orchestrates cost-invoice PDF generation.

  The pipeline is:

    base PDF -> optional augmentations -> final PDF
  """

  alias Firmowid.ErrorKind
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Services.CostInvoiceBasePdf.Blob
  alias Firmowid.Invoicing.Services.CostInvoiceBasePdf.Ksef
  alias Firmowid.Invoicing.Services.PdfAugmentations.InternalNote

  require Logger

  @doc """
  Generates a cost-invoice PDF with optional augmentations.
  """
  @spec generate(CostInvoice.t(), keyword()) :: {:ok, binary()} | {:error, term()}
  def generate(%CostInvoice{} = invoice, opts) do
    invoice = Ash.load!(invoice, [:internal_note, :blob], scope: Keyword.fetch!(opts, :scope))
    include_internal_note = Keyword.get(opts, :include_internal_note, true)

    with {:ok, base_pdf} <- generate_base_pdf(invoice, opts),
         # The setting that hides Firmowid's branding covers the company's own invoices;
         # a cost invoice's note page is the company's working copy.
         {:ok, final_pdf} <-
           InternalNote.maybe_insert(base_pdf, invoice.internal_note, include_internal_note, true) do
      {:ok, final_pdf}
    else
      {:error, reason} = error ->
        Logger.error("Cost invoice PDF generation failed",
          invoice_id: invoice.id,
          error_kind: ErrorKind.classify(reason)
        )

        error
    end
  end

  @doc """
  Returns the kind of document an invoice with its `blob` loaded has: a PDF, also one generated
  from XML, a photo, which is served as it is, or none.
  """
  @spec format(CostInvoice.t()) :: :pdf | :image | :none
  def format(%CostInvoice{ksef_number: number}) when not is_nil(number), do: :pdf
  def format(%CostInvoice{blob: nil}), do: :none

  def format(%CostInvoice{blob: %{blob_path: path}}),
    do: if(String.ends_with?(path, [".pdf", ".xml"]), do: :pdf, else: :image)

  defp generate_base_pdf(%CostInvoice{ksef_number: ksef_number} = invoice, opts) when not is_nil(ksef_number),
    do: Ksef.generate(invoice, opts)

  # An FA(3) XML document without a KSeF number gets the same stylesheet, without the KSeF QR code.
  defp generate_base_pdf(%CostInvoice{blob: %{blob_path: path}} = invoice, opts) when is_binary(path) do
    if String.ends_with?(path, ".xml"),
      do: Ksef.generate(invoice, opts),
      else: Blob.generate(invoice, opts)
  end

  defp generate_base_pdf(%CostInvoice{} = invoice, opts), do: Blob.generate(invoice, opts)
end
