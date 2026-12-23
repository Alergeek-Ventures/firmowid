defmodule Firmowid.Invoicing.Services.NipApiClient do
  @moduledoc """
  Looks up a business by NIP in KRS, CEIDG and GUS and joins their answers into one set
  of details for a counterparty.

  KRS cannot be searched by NIP, so it is asked with the number GUS keeps for the company.
  The VAT white list, with only 100 searches a day, is asked when GUS does not know the
  NIP or does not answer. A register that fails is reported (`Degradation`) and leaves
  the others' answers in place.
  """

  alias Firmowid.Core.Nip
  alias Firmowid.Core.Services.CeidgApiClient
  alias Firmowid.Core.Services.GusApiClient
  alias Firmowid.Core.Services.KrsApiClient
  alias Firmowid.Core.Services.RegisterCache
  alias Firmowid.Core.Services.VatApiClient
  alias Firmowid.Degradation

  @type answer :: :found | :absent | :unavailable

  @type organization :: %{
          name: String.t(),
          nip: String.t(),
          address: String.t() | nil,
          krs: String.t() | nil,
          regon: String.t() | nil,
          registers: %{krs: answer(), ceidg: answer(), gus: answer()},
          entries: [
            %{
              register: atom(),
              name: String.t() | nil,
              address: String.t() | nil,
              regon: String.t() | nil
            }
          ]
        }

  @doc """
  Fetches a business's details by NIP, with what each register answered.

  Takes a few seconds and up to half a minute when the registers' queues are long
  (`RegisterRateLimiter`), so call it in the background.
  """
  @spec fetch_org_data_by_nip(String.t(), keyword()) ::
          {:ok, organization()} | {:error, :not_found | :invalid_nip | term()}
  def fetch_org_data_by_nip(nip, request_options \\ []) when is_binary(nip) do
    if Nip.valid?(nip) do
      fetch_valid_nip(Nip.normalize_digits(nip), request_options)
    else
      {:error, :invalid_nip}
    end
  end

  defp fetch_valid_nip(nip, request_options) do
    # Each client limits its own waiting.
    [ceidg, gus] =
      Task.await_many(
        [Task.async(fn -> ceidg(nip) end), Task.async(fn -> gus(nip) end)],
        :infinity
      )

    white_list = if found?(gus), do: {:ok, nil}, else: white_list(nip, request_options)
    krs = krs(details(gus)[:krs] || details(white_list)[:krs], nip)

    answers = [krs: krs, ceidg: ceidg, gus: gus, white_list: white_list]
    failures = for {_register, {:error, reason}} <- answers, do: reason
    Enum.each(failures, &Degradation.report(&1, :counterparty_nip_lookup))

    cond do
      Enum.any?(answers, fn {_register, answer} -> found?(answer) end) ->
        {:ok, organization(nip, krs, ceidg, gus, white_list)}

      failures != [] ->
        {:error, hd(failures)}

      true ->
        {:error, :not_found}
    end
  end

  # KRS and CEIDG are where a business itself registers its name and address; GUS copies them.
  defp organization(nip, krs, ceidg, gus, white_list) do
    %{
      nip: nip,
      name: first([krs, ceidg, gus, white_list], :name),
      address: first([krs, ceidg, gus, white_list], :address),
      krs: first([krs, white_list], :krs),
      # KRS writes the 14-digit REGON, the others the usual one of 9 digits.
      regon: first([gus, white_list, ceidg, krs], :regon),
      registers: %{krs: answer(krs), ceidg: answer(ceidg), gus: answer(gus)},
      # What each register states itself, so that a caller can tell when they disagree.
      entries:
        for {register, {:ok, %{} = entry}} <- [
              krs: krs,
              ceidg: ceidg,
              gus: gus,
              white_list: white_list
            ] do
          entry |> Map.take([:name, :address, :regon]) |> Map.put(:register, register)
        end
    }
  end

  defp first(answers, field) do
    Enum.find_value(answers, fn answer ->
      value = details(answer)[field]
      if value not in [nil, ""], do: value
    end)
  end

  defp found?(answer), do: match?({:ok, %{}}, answer)

  defp details({:ok, %{} = details}), do: details
  defp details(_absent_or_failed), do: %{}

  defp answer({:ok, %{}}), do: :found
  defp answer({:ok, nil}), do: :absent
  defp answer({:error, _reason}), do: :unavailable

  defp krs(nil, _nip), do: {:ok, nil}

  defp krs(number, nip) do
    case KrsApiClient.fetch_current(number) do
      {:ok, %{"dzial1" => %{"danePodmiotu" => %{"identyfikatory" => %{"nip" => ^nip}}} = section}} ->
        {:ok,
         %{
           name: section["danePodmiotu"]["nazwa"],
           address: KrsApiClient.address(section),
           krs: number,
           regon: section["danePodmiotu"]["identyfikatory"]["regon"]
         }}

      # Struck off, not in KRS, or the number of another register than KRS.
      {:ok, _no_current_entry} ->
        {:ok, nil}

      {:error, _reason} = error ->
        error
    end
  end

  defp ceidg(nip) do
    case CeidgApiClient.fetch_businesses(nip) do
      {:ok, [_ | _] = businesses} ->
        business = CeidgApiClient.current(businesses)

        {:ok,
         %{
           name: business["nazwa"],
           address: CeidgApiClient.address(business),
           regon: business["wlasciciel"]["regon"]
         }}

      {:ok, []} ->
        {:ok, nil}

      {:error, _reason} = error ->
        error
    end
  end

  defp gus(nip) do
    with {:ok, %{} = entity} <- GusApiClient.find_by_nip(nip),
         {:ok, krs} <- GusApiClient.krs_number(entity) do
      {:ok,
       %{
         name: entity."Nazwa",
         address: GusApiClient.address(entity),
         krs: krs,
         regon: entity."Regon"
       }}
    end
  end

  # Kept here and not in the client, whose other callers need the current VAT status.
  defp white_list(nip, request_options),
    do: RegisterCache.fetch({:white_list, nip}, fn -> request_white_list(nip, request_options) end)

  defp request_white_list(nip, request_options) do
    case VatApiClient.fetch_by_nip(nip, request_options) do
      {:ok, %{"result" => %{"subject" => nil}}} ->
        {:ok, nil}

      {:ok, %{"result" => %{"subject" => %{} = subject}}} ->
        {:ok,
         %{
           name: subject["name"],
           address: subject["workingAddress"] || subject["residenceAddress"],
           krs: subject["krs"],
           regon: subject["regon"]
         }}

      {:error, _reason} = error ->
        error
    end
  end
end
