defmodule Firmowid.Ksef.SubmissionFailure do
  @moduledoc """
  Reads why an attempt to send an invoice to KSeF failed from the submission worker's error,
  into the fields `Firmowid.Invoicing.SalesInvoiceKsefSubmission` keeps, and words them for the
  user. KSeF's code, description and details are kept; the rest of its response is not.
  """

  use Gettext, backend: Firmowid.Gettext

  @duplicate 440
  @cancelled_by_ksef 550

  # KSeF refuses a technical correction for good: the invoice already has one (21166), or its
  # original was accepted after all (21167).
  @technical_correction_refusals [21_166, 21_167]

  @type t :: %{
          outcome: :rejected | :failed,
          error_code: integer() | nil,
          error_description: String.t() | nil,
          error_details: [String.t()],
          duplicate_of_ksef_number: String.t() | nil
        }

  @doc "Reads the failure from the error that ended the attempt."
  @spec from_reason(term()) :: t()
  def from_reason({:invoice_processing_failed, code, status}),
    do: failure(:rejected, code, status["description"], status["details"])

  def from_reason({:invoice_duplicate, ksef_number, _session_reference}),
    do: %{failure(:rejected, @duplicate, nil, nil) | duplicate_of_ksef_number: ksef_number}

  def from_reason(:retry), do: failure(:failed, @cancelled_by_ksef, nil, nil)

  def from_reason({:unexpected_response, _status, %{"exception" => %{"exceptionDetailList" => [detail | _]}}} = reason) do
    outcome = if technical_correction_refused?(reason), do: :rejected, else: :failed
    failure(outcome, detail["exceptionCode"], detail["exceptionDescription"], detail["details"])
  end

  def from_reason(_reason), do: failure(:failed, nil, nil, nil)

  @doc "Returns whether KSeF refused a technical correction for good, so sending it again is pointless."
  @spec technical_correction_refused?(term()) :: boolean()
  def technical_correction_refused?({:unexpected_response, 400, %{"exception" => %{"exceptionDetailList" => details}}}),
    do: Enum.any?(details, &(&1["exceptionCode"] in @technical_correction_refusals))

  def technical_correction_refused?(_reason), do: false

  @doc "Tells the user why the recorded attempt failed."
  @spec message(map()) :: String.t()
  def message(%{error_code: @duplicate}),
    do: gettext("KSeF rejected the submission as a duplicate. Change the invoice data and send it again.")

  def message(%{error_code: @cancelled_by_ksef}), do: gettext("Submission finished without confirmation from KSeF")

  def message(%{error_details: [_ | _] = details}),
    do: gettext("KSeF validation error: %{details}", details: Enum.join(details, "; "))

  def message(%{error_description: description}) when is_binary(description),
    do: gettext("KSeF error: %{description}", description: description)

  def message(%{outcome: :rejected}), do: gettext("KSeF document validation error")
  def message(_failure), do: gettext("An unexpected error occurred while sending to KSeF")

  defp failure(outcome, code, description, details) do
    %{
      outcome: outcome,
      error_code: if(is_integer(code), do: code),
      error_description: if(is_binary(description), do: description),
      error_details: details |> List.wrap() |> Enum.filter(&is_binary/1),
      duplicate_of_ksef_number: nil
    }
  end
end
