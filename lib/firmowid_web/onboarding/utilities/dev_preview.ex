defmodule FirmowidWeb.Onboarding.Utilities.DevPreview do
  @moduledoc """
  Development-only way to see every state of the NIP step without the registers, which a
  development machine may not reach. Outside development `forced_state/1` answers an empty map.

  In development the `stan` query parameter forces a state
  (`/rejestracja/nip?stan=znaleziony`) with made-up data.
  """

  @acme %{
    nip: "9991792098",
    name: "Acme sp. z o.o.",
    address: "ul. Przykładowa 1, 00-001 Warszawa",
    vat_payer?: true,
    activity: "62.01.Z Programowanie"
  }

  @forced %{
    "ladowanie" => %{nip: "9991792098", lookup: :loading},
    "blad-cyfry" => %{nip: "9991792099", lookup: :idle},
    "znaleziony" => %{
      nip: "9991792098",
      lookup: :found,
      company: @acme,
      display_name: "Acme"
    },
    "poprawianie" => %{
      nip: "9991792098",
      lookup: :corrected,
      company: @acme,
      company_name: @acme.name,
      address: @acme.address
    },
    "nie-znaleziony" => %{
      nip: "9991792098",
      lookup: :not_found,
      company_name: "Acme Usługi",
      address: "ul. Przykładowa 2, 00-002 Warszawa"
    },
    "rejestr-niedostepny" => %{
      nip: "9991792098",
      lookup: :unavailable,
      company_name: "Acme",
      address: @acme.address
    },
    "pieczatki" => %{
      nip: "9991792098",
      lookup: :found,
      company: @acme,
      stamped: [:ksef, :bank]
    }
  }

  # The company of the KSeF step and of the last screen, with answers that carry the flow up to them.
  @sample_draft %{
    nip: "9991792098",
    name: "Acme sp. z o.o.",
    display_name: "Acme",
    address: "ul. Przykładowa 1, 00-001 Warszawa",
    legal_form: :limited_company,
    is_vat_payer: true,
    email: "biuro@acme.pl",
    industry: :services,
    last_step: :company,
    registry_snapshot: %{"activity" => "62.01.Z Programowanie"}
  }

  @ksef_states %{
    "pusty" => %{ksef_state: :none},
    "laczenie" => %{ksef_state: :connecting},
    "blad" => %{ksef_state: :failed, ksef_failure: :invalid_credentials},
    "wniosek-wygasl" => %{ksef_state: :failed, ksef_failure: :request_expired},
    "polaczono" => %{ksef_state: :connected}
  }

  @ready_states %{
    "gotowa" => %{ksef: :done, bank: :done},
    "bez-ksef" => %{ksef: :none, bank: :done},
    "bez-banku" => %{ksef: :done, bank: :none},
    "bez-obu" => %{ksef: :none, bank: :none},
    "ksef-laczy" => %{ksef: :connecting, bank: :done},
    "bank-laczy" => %{ksef: :done, bank: :connecting},
    "oba-lacza" => %{ksef: :connecting, bank: :connecting}
  }

  @doc """
  A draft of an example company in the KSeF state the `stan` parameter names (`pusty`, `laczenie`, `blad`, `wniosek-wygasl`, `polaczono`), made
  only in memory, or `nil`. Outside development it is always `nil`.
  """
  @spec ksef_draft(map()) :: struct() | nil
  def ksef_draft(params) do
    with true <- dev?(),
         %{} = state <- Map.get(@ksef_states, params["stan"]) do
      struct(
        Firmowid.Core.OnboardingDraft,
        @sample_draft |> Map.merge(state) |> Map.put(:id, Ash.UUID.generate())
      )
    else
      _no_preview -> nil
    end
  end

  @doc """
  The last screen for an example company with the connections the `stan` parameter names (`gotowa`, `bez-ksef`,
  `bez-banku`, `bez-obu`, `ksef-laczy`, `bank-laczy`, `oba-lacza`), or `nil`. Outside development it is always `nil`.
  """
  @spec ready(map()) :: %{connections: map(), organization: map(), card: map()} | nil
  def ready(params) do
    with true <- dev?(),
         %{} = connections <- Map.get(@ready_states, params["stan"]) do
      %{
        connections: connections,
        organization: %{id: "podglad"},
        card: %{
          name: "Acme",
          legal_form: "sp. z o.o.",
          ksef_state: if(connections.ksef == :connecting, do: :connecting),
          bank_state: if(connections.bank == :connecting, do: :connecting),
          rows:
            FirmowidWeb.Onboarding.Utilities.CardData.rows(
              NIP: "999 179 20 98",
              Address: @sample_draft.address,
              VAT: "Czynny podatnik VAT"
            )
        }
      }
    else
      _no_preview -> nil
    end
  end

  defp dev?, do: Application.get_env(:firmowid, :environment) == :dev

  @doc "Returns the assigns of the state the `stan` parameter asks for, or an empty map."
  @spec forced_state(map()) :: map()
  def forced_state(params) do
    if dev?(),
      do: Map.get(@forced, params["stan"], %{}),
      else: %{}
  end
end
