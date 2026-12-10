defmodule Firmowid.Blobs.Utils.ProcessCostInvoiceBlob do
  @moduledoc """
  Processes a pending blob into a cost invoice by extracting metadata.
  """
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Services.OpenAIDocumentExtraction

  require Logger

  @cost_invoice_system_prompt """
  Extract data from this cost invoice, receipt, or bill document.

  Guidelines:
  - Dates should be in YYYY-MM-DD format
  - A receipt may print only the date it was paid ("Date paid", "Data zapłaty") instead of an issue date; use that date as the issue date
  - If the payment term is given as a number of days (e.g., "Termin płatności: 14 dni", "30 days net"), set due_date to the issue date plus that number of days
  - Currency should be a 3-letter ISO 4217 code (e.g., PLN, USD, EUR)
  - For Polish invoices: "Sprzedawca" = seller, "Data wystawienia" = issue date, "Data sprzedaży/dostawy" = sale date
  - If the invoice includes a KSeF number, extract it exactly as printed
  - If present, extract the seller tax identifier (for Polish invoices usually NIP)
  - Total amount should be the amount due ("Do zapłaty"): the gross/brutto amount (including VAT/tax)
    plus charges outside it, such as a bottle deposit ("kaucja"), minus deductions
  - VAT amount should be the document's total Polish VAT in PLN ("Kwota VAT", "Podatek VAT"); a foreign-currency
    invoice states it converted to PLN. Use 0 when the document charges no Polish VAT (exempt, reverse charge,
    a foreign seller) and leave it out when the VAT cannot be read
  - If the document is not an invoice, receipt, or bill (e.g., it's a contract, report, or unrelated document), set document_type to "invalid"
  """

  @cost_invoice_schema %{
    type: "object",
    properties: %{
      document_type: %{type: "string", enum: ["cost_invoice", "invalid"]},
      sale_date: %{type: ["string", "null"], format: "date"},
      issue_date: %{type: ["string", "null"], format: "date"},
      due_date: %{type: ["string", "null"], format: "date"},
      seller: %{type: ["string", "null"]},
      seller_nip: %{type: ["string", "null"]},
      seller_address: %{type: ["string", "null"]},
      ksef_number: %{type: ["string", "null"]},
      total_amount: %{type: ["number", "null"]},
      vat_amount: %{type: ["number", "null"]},
      currency: %{type: ["string", "null"]},
      invoice_identifier: %{type: ["string", "null"]},
      account_number: %{type: ["string", "null"]},
      items_list: %{
        type: ["array", "null"],
        items: %{
          type: "object",
          properties: %{
            name: %{type: "string"},
            quantity: %{type: "number"},
            price: %{type: "number"}
          },
          required: ["name", "quantity", "price"],
          additionalProperties: false
        }
      }
    },
    required: ~w(
      document_type sale_date issue_date due_date seller seller_nip seller_address ksef_number
      total_amount vat_amount currency invoice_identifier account_number items_list
    ),
    additionalProperties: false
  }

  @required_cost_invoice_fields ~w(
    seller
    invoice_identifier
    issue_date
    sale_date
    due_date
    total_amount
    currency
    items_list
  )

  def run_processing(document, blob, opts) do
    with {:ok, extracted_metadata} <- extract_metadata(document),
         extracted_metadata = maybe_fallback(extracted_metadata),
         :ok <- ensure_cost_invoice_document(extracted_metadata) do
      create_invoice(extracted_metadata, blob, opts)
    end
  rescue
    error ->
      {:error, error}
  end

  defp extract_metadata(document) do
    OpenAIDocumentExtraction.extract(document, @cost_invoice_schema, @cost_invoice_system_prompt)
  end

  defp ensure_cost_invoice_document(%{"document_type" => "cost_invoice"} = extracted_metadata) do
    case unreadable_fields(extracted_metadata) do
      [] ->
        :ok

      unreadable_fields ->
        Logger.warning(
          "Cost invoice extraction has missing fields or invalid dates: missing_fields=#{inspect(unreadable_fields)} document_type=cost_invoice"
        )

        {:error, {:invalid_document, unreadable_fields}}
    end
  end

  defp ensure_cost_invoice_document(_), do: {:error, :invalid_document}

  # The required fields the model left out, and the dates it gave in a shape that does not parse.
  defp unreadable_fields(metadata) do
    Enum.filter(@required_cost_invoice_fields, fn
      key when key in ~w(sale_date issue_date due_date) -> not valid_date?(metadata[key])
      key -> is_nil(metadata[key])
    end)
  end

  defp valid_date?(value) when is_binary(value), do: match?({:ok, _date}, Date.from_iso8601(value))

  defp valid_date?(_value), do: false

  defp create_invoice(extracted_metadata, blob, _opts) do
    attrs =
      extracted_metadata
      |> Map.delete("document_type")
      |> Map.delete("total_amount")
      |> Map.delete("currency")
      |> Map.put("amount", extracted_amount(extracted_metadata))
      |> Map.put("organization_id", blob.organization_id)
      |> Map.put("blob_id", blob.id)

    with {:ok, cost_invoice} <- Invoicing.create_cost_invoice_from_document(attrs) do
      link_uploaded_transaction(cost_invoice, blob)
    end
  end

  # A file uploaded on a transaction's page names that transaction, which takes
  # the invoice at a lower score than the general matching the creation signal
  # starts in the background.
  defp link_uploaded_transaction(cost_invoice, %{processing_metadata: %{"transaction_id" => transaction_id}}) do
    InvoiceMatching.match_cost_invoice_to_transaction(
      cost_invoice.id,
      transaction_id,
      InvoiceMatching.matcher_scope(cost_invoice.organization_id)
    )
  end

  defp link_uploaded_transaction(_cost_invoice, _blob), do: :ok

  defp maybe_fallback(extracted_metadata) do
    issue_date = extracted_metadata["issue_date"]

    extracted_metadata
    |> maybe_update("sale_date", issue_date)
    |> maybe_update("due_date", issue_date)
  end

  defp maybe_update(metadata, key, fallback_value) do
    Map.update(metadata, key, fallback_value, fn
      nil -> fallback_value
      value -> value
    end)
  end

  defp extracted_amount(%{"currency" => currency, "total_amount" => total_amount}) do
    Money.new!(currency, total_amount |> decimal_amount() |> Decimal.negate())
  end

  defp decimal_amount(%Decimal{} = amount), do: amount
  defp decimal_amount(amount) when is_float(amount), do: Decimal.from_float(amount)
  defp decimal_amount(amount), do: Decimal.new(amount)
end
