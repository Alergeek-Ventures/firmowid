defmodule Firmowid.Blobs.Utils.ExtractedDocumentValidationTest do
  @moduledoc false
  use ExUnit.Case, async: false

  import Firmowid.Test.Support.OpenAIEnrichmentTestHelpers

  alias Firmowid.Blobs.Utils.ProcessCostInvoiceBlob
  alias Firmowid.Blobs.Utils.ProcessEmploymentContractBlob

  @document %{data: "document", content_type: "application/pdf"}

  setup do
    stub_openai_document_extraction(nil)
    :ok
  end

  test "rejects incomplete contracts and invalid dates despite the document discriminator" do
    complete = %{
      "document_type" => "employment_contract",
      "starts_at" => "2026-08-10",
      "salary_amount" => 100,
      "salary_currency" => "PLN",
      "signed_at" => nil
    }

    for metadata <- [
          Map.put(complete, "starts_at", nil),
          Map.put(complete, "starts_at", "2026-02-30"),
          Map.put(complete, "signed_at", "not-a-date")
        ] do
      stub_extract(metadata)

      assert {:error, :invalid_document} =
               ProcessEmploymentContractBlob.run_processing(@document, nil, [])
    end

    for field <- ~w(salary_amount salary_currency) do
      stub_extract(Map.put(complete, field, nil))

      assert {:error, :missing_salary_metadata} =
               ProcessEmploymentContractBlob.run_processing(@document, nil, [])
    end
  end

  test "rejects missing invoice values and impossible calendar dates before persistence" do
    complete = %{
      "document_type" => "cost_invoice",
      "seller" => "Seller",
      "invoice_identifier" => "INV/1",
      "sale_date" => nil,
      "issue_date" => "2026-08-10",
      "due_date" => nil,
      "total_amount" => 100,
      "currency" => "PLN",
      "items_list" => []
    }

    for metadata <- [
          Map.put(complete, "issue_date", "2026-02-30"),
          Map.put(complete, "issue_date", nil),
          Map.put(complete, "seller", nil),
          Map.put(complete, "total_amount", nil)
        ] do
      stub_extract(metadata)

      assert {:error, :invalid_document} =
               ProcessCostInvoiceBlob.run_processing(@document, nil, [])
    end
  end

  defp stub_extract(metadata) do
    Application.put_env(:firmowid, :openai_document_result, fn request ->
      schema = get_in(request, ["text", "format", "schema"])
      refute Map.has_key?(schema, "if")
      refute Map.has_key?(schema, "then")
      {:ok, metadata}
    end)
  end
end
