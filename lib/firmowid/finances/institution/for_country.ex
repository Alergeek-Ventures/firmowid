defmodule Firmowid.Finances.Institution.ForCountry do
  @moduledoc """
  ManualRead implementation that fetches banking institutions from the
  GoCardless API for a given country code. The list is kept for six hours in the
  `:institutions` cache, which also holds the logo colours; the logo bytes the
  pickers serve are cached there too, next to the list.
  """

  use Ash.Resource.ManualRead

  alias Firmowid.Finances.GoCardless.ApiClient
  alias Firmowid.Finances.Institution
  alias Firmowid.Finances.Institution.ColorCache

  # GoCardless's mock bank, which no country list contains; it is requested by its id.
  # https://developer.gocardless.com/bank-account-data/sandbox
  @sandbox_institution_id "SANDBOXFINANCE_SFIN0000"

  @cache :institutions

  # GoCardless is asked for Poland only: every picker lists Polish banks.
  @pickers_country "pl"

  # Banks join the list rarely, and every page showing it waited for GoCardless.
  @list_expire to_timeout(hour: 6)

  @impl true
  def read(query, _data_layer_query, _opts, _context) do
    country = Ash.Query.get_argument(query, :country)

    with {:ok, institutions} <- institutions(country) do
      ColorCache.warm_dominant_color_rgbs(Enum.map(institutions, & &1["logo"]))

      results =
        Enum.map(institutions, fn inst ->
          struct!(Institution, %{
            id: inst["id"],
            name: inst["name"],
            logo: inst["logo"],
            dominant_color_rgb: ColorCache.get_dominant_color_rgb(inst["logo"]),
            bic: inst["bic"],
            countries: inst["countries"] || [],
            transaction_total_days: inst["transaction_total_days"]
          })
        end)

      {:ok, results}
    end
  end

  @doc """
  Returns the logo address GoCardless gave the listed institution `id`, if any.

  The bank pickers serve logos from our own endpoint, which finds their address
  here rather than accepting one from the browser, so it can fetch only the logos
  of banks GoCardless listed. The pickers list Polish banks only, so the cached
  Polish list answers this; a node that has not fetched it yet fetches it first,
  which lets a picker already open in a browser survive a restart.
  """
  @spec logo_url(String.t()) :: String.t() | nil
  def logo_url(institution_id) do
    with {:ok, institutions} <- institutions(@pickers_country),
         %{"logo" => logo_url} <- Enum.find(institutions, &(&1["id"] == institution_id)) do
      logo_url
    else
      _unknown -> nil
    end
  end

  # A failed request is not kept, so the next read asks again. The courier behind
  # `fetch/3` runs one download for callers that ask while it is in flight.
  defp institutions(country) do
    case Cachex.fetch(@cache, {:country, country}, fn _key -> fetch_institutions(country) end) do
      {:ok, institutions} -> {:ok, institutions}
      {:commit, institutions} -> {:ok, institutions}
      {:error, _reason} = error -> error
    end
  end

  defp fetch_institutions(country) do
    case request_institutions(country) do
      {:ok, institutions} -> {:commit, institutions, expire: @list_expire}
      {:error, _reason} = error -> error
    end
  end

  defp request_institutions(country) do
    with {:ok, institutions} <- ApiClient.get_available_institutions_for_country(country) do
      with_sandbox(institutions, Application.get_env(:firmowid, :environment))
    end
  end

  # In development the mock bank leads the list, so a bank can be connected end to end.
  defp with_sandbox(institutions, :dev) do
    with {:ok, sandbox} <- ApiClient.get_institution(@sandbox_institution_id) do
      {:ok, [sandbox | institutions]}
    end
  end

  defp with_sandbox(institutions, _environment), do: {:ok, institutions}
end
