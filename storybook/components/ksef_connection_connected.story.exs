defmodule Storybook.Components.KsefConnectionConnected do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  # Connected: the account's details. KsefConnection shows the methods before connecting.
  # The Offline24 mode is off. The date is far ahead, as a past one shows the expired state.
  @fixed %{
    ksef_credential: {:eval, ~s|%{auth_type: :generated_certificate, expires_on: ~D[2036-03-31]}|},
    ksef_auth_method: :certificate,
    uploads: %{},
    allow_fetch?: true,
    offline?: true
  }

  # Relative to now, so that the shown time does not change with the day.
  @recent_fetch %{
    ksef_credential:
      {:eval,
       ~s|%{auth_type: :generated_certificate, expires_on: ~D[2036-03-31], cost_fetch: %{at: DateTime.add(DateTime.utc_now(), -2, :hour), overdue?: false}}|}
  }
  @overdue_fetch %{
    ksef_credential:
      {:eval,
       ~s|%{auth_type: :generated_certificate, expires_on: ~D[2036-03-31], cost_fetch: %{at: DateTime.add(DateTime.utc_now(), -3, :day), overdue?: true}}|}
  }

  def function, do: &FirmowidUI.Components.KsefConnection.ksef_connection/1

  def attributes do
    [
      %Attr{id: :ksef_auth_status, type: :atom, values: [:idle, :refreshing]},
      %Attr{id: :allow_fetch?, type: :boolean},
      %Attr{id: :offline?, type: :boolean},
      %Attr{id: :details, type: :atom}
    ]
  end

  def variations do
    [
      %Variation{id: :default, attributes: Map.put(@fixed, :ksef_auth_status, :idle)},
      %Variation{
        id: :refreshing,
        description: "Odnawianie certyfikatu",
        attributes: Map.put(@fixed, :ksef_auth_status, :refreshing)
      },
      %Variation{
        id: :inline,
        description: "Etykiety przy wartościach",
        attributes: Map.merge(@fixed, %{ksef_auth_status: :idle, details: :inline})
      },
      %Variation{
        id: :expired,
        description: "Dostęp wygasł",
        attributes:
          Map.merge(@fixed, %{
            ksef_auth_status: :idle,
            details: :inline,
            ksef_credential: {:eval, ~s|%{auth_type: :token, expires_on: ~D[2026-01-01]}|}
          })
      },
      %Variation{
        id: :recent_cost_fetch,
        description: "Koszty pobrane niedawno",
        attributes: @fixed |> Map.put(:ksef_auth_status, :idle) |> Map.merge(@recent_fetch)
      },
      %Variation{
        id: :overdue_cost_fetch,
        description: "Kosztów nie udało się pobrać od ponad doby",
        attributes: @fixed |> Map.put(:ksef_auth_status, :idle) |> Map.merge(@overdue_fetch)
      }
    ]
  end
end
