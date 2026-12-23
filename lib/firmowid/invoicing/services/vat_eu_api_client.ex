defmodule Firmowid.Invoicing.Services.VatEuApiClient do
  @moduledoc """
  Client for the EU VIES VAT API; validates the answer with an Ecto embedded schema.
  """

  alias Firmowid.Invoicing.Services.VatEuResponse

  @endpoint "https://ec.europa.eu/taxation_customs/vies/rest-api//check-vat-number"

  @doc """
  Checks an EU VAT number for the provided country code.
  Returns {:ok, response} or {:error, reason}.
  """
  @spec check_vat_number(String.t(), String.t()) ::
          {:ok, VatEuResponse.t()}
          | {:error,
             :invalid_request
             | :invalid_response
             | {:vies_http_error, pos_integer()}
             | {:vies_user_error, String.t()}}
          | {:error, Exception.t()}
  def check_vat_number(country_code, vat_number) when is_binary(country_code) and is_binary(vat_number) do
    payload = %{
      "countryCode" => String.trim(country_code),
      "vatNumber" => String.trim(vat_number)
    }

    request_options =
      Keyword.merge(
        [json: payload],
        Application.get_env(:firmowid, :vies_api_request_options, [])
      )

    case Req.post(@endpoint, request_options) do
      {:ok, %Req.Response{status: 200, body: body}} ->
        normalize_response(body)

      {:ok, %Req.Response{status: 400}} ->
        {:error, :invalid_request}

      {:ok, %Req.Response{status: status}} ->
        {:error, {:vies_http_error, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # VIES answers 200 with only this when it could not check the number, for example
  # `MS_UNAVAILABLE` (the member state's register is down) or `MS_MAX_CONCURRENT_REQ`.
  defp normalize_response(%{"errorWrappers" => [%{"error" => code} | _rest]}) when is_binary(code),
    do: {:error, {:vies_user_error, code}}

  # Keys stay strings, so a response never creates atoms; the changeset casts the known ones.
  defp normalize_response(body) when is_map(body) do
    body
    |> Recase.Enumerable.convert_keys(&Recase.to_snake/1)
    |> validate_response()
  end

  defp validate_response(attrs) when is_map(attrs) do
    changeset = VatEuResponse.changeset(%VatEuResponse{}, attrs)

    if changeset.valid? do
      {:ok, Ecto.Changeset.apply_changes(changeset)}
    else
      {:error, :invalid_response}
    end
  end
end
