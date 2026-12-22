defmodule Firmowid.Core.Services.GusApiClient do
  @moduledoc """
  GUS BIR, the REGON register of every Polish business: companies, foundations
  and associations outside VAT and KRS included. One of the registers the company
  lookups ask; the others are the VAT white list, KRS and CEIDG.
  """

  alias Firmowid.Core.Services.RegisterAddress
  alias Firmowid.Core.Services.RegisterCache
  alias Firmowid.Core.Services.RegisterRateLimiter
  alias Gusex.Types.OsFizycznaPkd
  alias Gusex.Types.OsPrawna
  alias Gusex.Types.OsPrawnaPkd
  alias Gusex.Types.Podmiot

  @doc """
  Returns the business GUS registers under a NIP, an operating one before a
  closed one, `nil` when it knows none. A NIP found only as a local unit has no
  business of its own to return. Waits for its turn in the limit shared by all
  processes (`RegisterRateLimiter`).
  """
  @spec find_by_nip(String.t()) ::
          {:ok, Podmiot.t() | nil} | {:error, :not_configured | :rate_limited | term()}
  def find_by_nip(nip), do: RegisterCache.fetch({:gus, nip}, fn -> request_by_nip(nip) end)

  defp request_by_nip(nip) do
    # Without a key the library would ask GUS's test environment, which knows no real NIP.
    with :ok <- configured(),
         :ok <- RegisterRateLimiter.acquire(:gus) do
      case Gusex.find_by_nip(nip) do
        {:ok, entities} -> {:ok, business(entities)}
        {:error, %{ErrorCode: "4"}} -> {:ok, nil}
        {:error, _reason} = error -> error
      end
    end
  end

  @doc """
  Returns the business's predominant activity as `%{pkd: "69.20.Z", pkd_name: name}`,
  or `%{}` when GUS lists none (error 4, e.g. a company registered without any),
  or no longer publishes the activities of a business deregistered before
  2014-11-08 (error 11).
  """
  @spec predominant_activity(Podmiot.t()) ::
          {:ok, %{optional(:pkd) => String.t(), optional(:pkd_name) => String.t()}}
          | {:error, :rate_limited | term()}
  def predominant_activity(%Podmiot{Regon: regon, SilosID: silo} = entity),
    do: RegisterCache.fetch({:gus_activity, regon, silo}, fn -> request_activity(entity) end)

  defp request_activity(%Podmiot{Typ: type, Regon: regon, SilosID: silo}) do
    with :ok <- RegisterRateLimiter.acquire(:gus) do
      case Gusex.SessionCache.run_with_session(&Gusex.dane_pobierz_pelny_raport(regon, report(type), &1)) do
        {:ok, activities} -> {:ok, predominant(activities, silo)}
        {:error, %{ErrorCode: code}} when code in ["4", "11"] -> {:ok, %{}}
        {:error, _reason} = error -> error
      end
    end
  end

  @doc """
  Returns the KRS number GUS keeps for a legal entity, `nil` when it has none. An entity
  of another register can have a number that looks the same, so check it with KRS.
  """
  @spec krs_number(Podmiot.t()) :: {:ok, String.t() | nil} | {:error, :rate_limited | term()}
  def krs_number(%Podmiot{Typ: "P", Regon: regon}),
    do: RegisterCache.fetch({:gus_krs, regon}, fn -> request_krs_number(regon) end)

  # A natural person is not in KRS.
  def krs_number(%Podmiot{Typ: "F"}), do: {:ok, nil}

  defp request_krs_number(regon) do
    with :ok <- RegisterRateLimiter.acquire(:gus) do
      case Gusex.SessionCache.run_with_session(&Gusex.dane_pobierz_pelny_raport(regon, "BIR12OsPrawna", &1)) do
        {:ok, [%OsPrawna{praw_numerWRejestrzeEwidencji: number} | _]} -> {:ok, krs_format(number)}
        {:error, _reason} = error -> error
      end
    end
  end

  @doc "Writes the business's address on one line, e.g. `ul. Prosta 1/2, 00-001 Warszawa`."
  @spec address(Podmiot.t()) :: String.t()
  def address(%Podmiot{} = entity) do
    RegisterAddress.format(%{
      street: entity."Ulica",
      building: entity."NrNieruchomosci",
      unit: entity."NrLokalu",
      town: entity."Miejscowosc",
      postcode: entity."KodPocztowy",
      post_town: entity."MiejscowoscPoczty"
    })
  end

  @doc "Whether GUS shows the business as closed: it has an end date."
  @spec closed?(Podmiot.t()) :: boolean()
  def closed?(%Podmiot{DataZakonczeniaDzialalnosci: end_date}), do: not is_nil(end_date)

  defp krs_format(number), do: if(is_binary(number) and number =~ ~r/^\d{10}$/, do: number)

  # A person who closed one business and runs another has both under the same NIP.
  defp business(entities) do
    businesses = Enum.filter(entities, &(&1."Typ" in ["P", "F"]))
    Enum.find(businesses, &(not closed?(&1))) || List.first(businesses)
  end

  defp configured do
    if Application.get_env(:gusex, :api_key), do: :ok, else: {:error, :not_configured}
  end

  # Legal entities and natural persons keep their activities in different reports.
  defp report("P"), do: "BIR12OsPrawnaPkd"
  defp report("F"), do: "BIR12OsFizycznaPkd"

  # A natural person's report lists the activities of all their silos (CEIDG,
  # farming, other); the predominant one belongs to the business found.
  defp predominant(activities, silo) do
    case Enum.find(activities, &predominant?(&1, silo)) do
      nil -> %{}
      activity -> %{pkd: format_code(code(activity)), pkd_name: name(activity)}
    end
  end

  defp predominant?(%OsPrawnaPkd{praw_pkdPrzewazajace: flag}, _silo), do: flag == "1"

  defp predominant?(%OsFizycznaPkd{fiz_pkdPrzewazajace: flag, fiz_SilosID: silo}, silo), do: flag == "1"

  defp predominant?(%OsFizycznaPkd{}, _silo), do: false

  defp code(%OsPrawnaPkd{praw_pkdKod: code}), do: code
  defp code(%OsFizycznaPkd{fiz_pkdKod: code}), do: code

  defp name(%OsPrawnaPkd{praw_pkdNazwa: name}), do: name
  defp name(%OsFizycznaPkd{fiz_pkdNazwa: name}), do: name

  # GUS gives "6920Z"; the classification writes "69.20.Z".
  defp format_code(<<division::binary-size(2), group::binary-size(2), class::binary>>),
    do: "#{division}.#{group}.#{class}"
end
