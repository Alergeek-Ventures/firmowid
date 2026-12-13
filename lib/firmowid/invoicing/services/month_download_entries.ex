defmodule Firmowid.Invoicing.Services.MonthDownloadEntries do
  @moduledoc """
  Builds deterministic batch-download ZIP entries for a selected month.

  This module encapsulates invoice selection rules for the monthly ZIP export,
  while keeping HTTP streaming concerns in the web controller.
  """

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Scope

  require Ash.Query

  @type include_options :: %{
          required(:include_digital) => boolean(),
          required(:include_ksef) => boolean(),
          required(:include_photos) => boolean(),
          required(:include_sales) => boolean()
        }
  @type download_source :: {:generated_pdf, :cost | :sales, binary()} | {:remote_url, String.t()}
  @type download_descriptor :: %{
          required(:source) => download_source(),
          required(:path) => String.t()
        }

  @doc """
  Builds Packmatic entry descriptors for the provided month and include options.

  Returns a list of entries in the format expected by `Packmatic.build_stream/2`.
  """
  @spec build(Date.t(), include_options(), Scope.t()) :: [download_descriptor()]
  def build(month, include_opts, %Scope{} = scope) do
    date_range_from = Date.beginning_of_month(month)
    date_range_to = Date.end_of_month(month)
    ash_opts = [scope: scope]

    # Cost invoices are read only when a cost file type is asked for: someone who may not read
    # them can still download the sales invoices.
    cost_invoices =
      if include_opts.include_digital or include_opts.include_ksef or include_opts.include_photos do
        %{
          date_from: date_range_from,
          date_to: date_range_to,
          date_field: :any
        }
        |> Invoicing.query_to_list_cost_invoices(ash_opts)
        |> Ash.Query.filter(not is_nil(blob_id))
        |> Ash.Query.load([:effective_seller_display_name, blob: [:url]])
        |> then(&Invoicing.list_cost_invoices!(Keyword.put(ash_opts, :query, &1)))
        |> Enum.filter(&include_cost_invoice?(&1, include_opts))
        |> Enum.map(fn document ->
          file_name =
            clean_filename(
              "#{document.issue_date}_#{document.effective_seller_display_name}_#{String.slice(document.blob.blob_checksum, 0, 8)}"
            )

          cost_download_entry(document, file_name)
        end)
      else
        []
      end

    sales_invoices =
      if include_opts.include_sales do
        %{date_from: date_range_from, date_to: date_range_to, date_field: :any, documents: true}
        |> SalesInvoice.list!(Keyword.put(ash_opts, :load, [:buyer_display_name_label, :given_correction_shares]))
        # A collective correction has no single invoice to render against; its amounts are
        # already in the invoices it corrects. A standalone one is a document of its own.
        |> Enum.reject(&(&1.ksef_invoice_kind == :kor and &1.given_correction_shares != []))
        |> Enum.map(fn invoice ->
          file_name =
            clean_filename("#{invoice.invoice_number}_#{invoice.buyer_display_name_label}")

          %{source: {:generated_pdf, :sales, invoice.id}, path: "sprzedazowe/#{file_name}.pdf"}
        end)
      else
        []
      end

    cost_invoices ++ sales_invoices
  end

  @doc """
  Sanitizes a name for use in a downloaded file or zip path.
  """
  @spec clean_filename(binary()) :: binary()
  def clean_filename(filename) do
    filename
    |> AnyAscii.transliterate()
    |> IO.iodata_to_binary()
    |> String.downcase()
    |> String.trim()
    |> String.replace(" ", "_")
    |> String.replace(".", "_")
    |> String.replace("/", "_")
  end

  @spec include_cost_invoice?(map(), include_options()) :: boolean()
  defp include_cost_invoice?(invoice, include_opts) do
    case String.downcase(blob_extension(invoice)) do
      ".pdf" -> include_opts.include_digital
      ".xml" -> include_opts.include_ksef
      _image -> include_opts.include_photos
    end
  end

  defp cost_download_entry(document, file_name) do
    if pdf_downloadable?(document) do
      %{source: {:generated_pdf, :cost, document.id}, path: "kosztowe/#{file_name}.pdf"}
    else
      %{
        source: {:remote_url, document.blob.url},
        path: "kosztowe/#{file_name}#{blob_extension(document)}"
      }
    end
  end

  defp pdf_downloadable?(%{ksef_number: ksef_number}) when not is_nil(ksef_number), do: true

  defp pdf_downloadable?(document), do: String.downcase(blob_extension(document)) == ".pdf"

  # The blob URL is presigned, so the query string is dropped before reading the extension.
  defp blob_extension(document), do: document.blob.url |> String.split("?") |> hd() |> Path.extname()
end
