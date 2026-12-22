defmodule Firmowid.Core.Services.CeidgApiClient do
  @moduledoc "CEIDG register of sole proprietorships, shared by invoicing and company registration."

  alias Firmowid.Core.Services.RegisterAddress
  alias Firmowid.Core.Services.RegisterCache
  alias Firmowid.Core.Services.RegisterRateLimiter

  @doc """
  Returns the businesses CEIDG lists for a NIP, deregistered ones included, each
  with its `"status"` (`"AKTYWNY"`, `"ZAWIESZONY"`, `"WYKRESLONY"`, …); `[]` when
  CEIDG does not know the NIP. Waits for its turn in the limit shared by all
  processes (`RegisterRateLimiter`), or returns `{:error, :rate_limited}`.
  """
  @spec fetch_businesses(String.t()) ::
          {:ok, [map()]} | {:error, :not_configured | :rate_limited | term()}
  def fetch_businesses(nip) do
    case Application.get_env(:firmowid, :ceidg_api_token) do
      nil ->
        {:error, :not_configured}

      token ->
        RegisterCache.fetch({:ceidg, nip}, fn ->
          with :ok <- RegisterRateLimiter.acquire(:ceidg), do: request(nip, token)
        end)
    end
  end

  @doc """
  Returns the current one of a NIP's businesses, which may be several over the years:
  the active one, else the latest started.
  """
  @spec current([map(), ...]) :: map()
  def current(businesses) do
    Enum.find(businesses, &(&1["status"] == "AKTYWNY")) ||
      Enum.max_by(businesses, & &1["dataRozpoczecia"])
  end

  @doc """
  Writes a business's address on one line: its main place of business, else the address
  for letters, `nil` when CEIDG publishes neither.
  """
  @spec address(map()) :: String.t() | nil
  def address(business) do
    [business["adresDzialalnosci"], business["adresKorespondencyjny"]]
    |> Enum.find(&(&1["miasto"] not in [nil, ""]))
    |> case do
      nil ->
        nil

      address ->
        RegisterAddress.format(%{
          street: address["ulica"],
          building: address["budynek"],
          unit: address["lokal"],
          town: address["miasto"],
          postcode: address["kod"],
          post_town: nil
        })
    end
  end

  defp request(nip, token) do
    options =
      Keyword.merge(
        [
          url: "https://dane.biznes.gov.pl/api/ceidg/v3/firma",
          params: [nip: nip],
          auth: {:bearer, token},
          retry: false,
          # During maintenance CEIDG redirects to an HTML page served with 200;
          # following it would report the outage as `{:ceidg_http_error, 200}`.
          redirect: false
        ],
        Application.get_env(:firmowid, :ceidg_api_request_options, [])
      )

    case Req.get(options) do
      {:ok, %{status: 200, body: %{"firma" => businesses}}} -> {:ok, businesses}
      {:ok, %{status: 204}} -> {:ok, []}
      {:ok, %{status: status}} -> {:error, {:ceidg_http_error, status}}
      {:error, _reason} = error -> error
    end
  end
end
