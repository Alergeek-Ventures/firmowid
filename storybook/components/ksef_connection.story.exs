defmodule Storybook.Components.KsefConnection do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  # Not connected yet: the methods and the chosen method's steps. KsefConnectionConnected shows
  # a connected account. The page's LiveView owns the uploads; these are empty ones.
  @fixed %{
    ksef_credential: nil,
    uploads:
      {:eval,
       ~s|%{signed_auth_token_request: %Phoenix.LiveView.UploadConfig{name: :signed_auth_token_request, ref: \"ksef-podpisany-wniosek\", accept: \".xml\", max_entries: 1}, ksef_credentials: %Phoenix.LiveView.UploadConfig{name: :ksef_credentials, ref: \"ksef-certyfikat\", accept: \".crt,.key\", max_entries: 2}}|}
  }

  def function, do: &FirmowidUI.Components.KsefConnection.ksef_connection/1

  def attributes do
    [
      %Attr{id: :ksef_auth_method, type: :atom, values: [:trusted_profile, :certificate, :token]},
      %Attr{id: :ksef_auth_status, type: :atom, values: [:idle, :authenticating, :failed]},
      %Attr{id: :intro?, type: :boolean},
      %Attr{id: :details, type: :atom}
    ]
  end

  def variations do
    [
      %Variation{
        id: :default,
        attributes: Map.merge(@fixed, %{ksef_auth_method: :trusted_profile, ksef_auth_status: :idle})
      },
      %Variation{
        id: :certificate_failed,
        description: "Certyfikat, błąd połączenia",
        attributes: Map.merge(@fixed, %{ksef_auth_method: :certificate, ksef_auth_status: :failed})
      },
      %Variation{
        id: :token,
        description: "Token",
        attributes: Map.merge(@fixed, %{ksef_auth_method: :token, ksef_auth_status: :idle})
      }
    ]
  end
end
