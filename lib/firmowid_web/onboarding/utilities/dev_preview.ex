defmodule FirmowidWeb.Onboarding.Utilities.DevPreview do
  @moduledoc """
  Development-only way to see every state of the NIP step without the registers, which a
  development machine may not reach. Outside development `forced_state/1` answers an empty map.

  In development the `stan` query parameter forces a state
  (`/rejestracja/nip?stan=znaleziony`) with made-up data.
  """

  @acme %{
    nip: "9991792098",
    name: "Acme Sp. z o.o.",
    address: "ul. Przykładowa 1, 00-001 Warszawa",
    vat_payer?: true,
    activity: "62.01.Z Programowanie"
  }

  @forced %{
    "ladowanie" => %{nip: "9991792098", lookup: :loading},
    "blad-cyfry" => %{nip: "9991792099", lookup: :idle},
    "znaleziony" => %{nip: "9991792098", email: "biuro@acme.pl", lookup: :found, company: @acme},
    "poprawianie" => %{
      nip: "9991792098",
      email: "biuro@acme.pl",
      lookup: :corrected,
      company: @acme,
      company_name: @acme.name,
      address: @acme.address
    },
    "nie-znaleziony" => %{
      nip: "9991792098",
      email: "jan@example.com",
      lookup: :not_found,
      company_name: "Acme Usługi",
      address: "ul. Przykładowa 2, 00-002 Warszawa"
    },
    "rejestr-niedostepny" => %{
      nip: "9991792098",
      email: "biuro@acme.pl",
      lookup: :unavailable,
      company_name: "Acme",
      address: @acme.address
    },
    "pieczatki" => %{
      nip: "9991792098",
      email: "biuro@acme.pl",
      lookup: :found,
      company: @acme,
      stamped: [:industry, :ksef, :bank]
    }
  }

  @doc "Returns the assigns of the state the `stan` parameter asks for, or an empty map."
  @spec forced_state(map()) :: map()
  def forced_state(params) do
    if Application.get_env(:firmowid, :environment) == :dev,
      do: Map.get(@forced, params["stan"], %{}),
      else: %{}
  end
end
