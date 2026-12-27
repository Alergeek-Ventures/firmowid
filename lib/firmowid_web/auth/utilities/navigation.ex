defmodule FirmowidWeb.Auth.Utilities.Navigation do
  @moduledoc "Addresses and query vocabulary of the authentication pages."

  alias Firmowid.Core.IdentityProvider

  @doc """
  Where a provider's button submits its form, naming its page (see
  `FirmowidWeb.Auth.Controllers.AuthController.start_provider/2`). The sign-up flow's account
  screen has its own address, which also marks the login as begun there (see
  `FirmowidWeb.Onboarding.Controllers.LoginController`).
  """
  @spec provider_auth_path(IdentityProvider.t(), :registration | :login | :onboarding | :settings) ::
          String.t()
  def provider_auth_path(provider, :onboarding), do: "/rejestracja/#{provider}"

  def provider_auth_path(provider, page),
    do: provider_start_path(provider) <> "?" <> URI.encode_query(strona: page_value(page))

  @doc "Where the strategy sends the visitor to the provider."
  @spec provider_start_path(IdentityProvider.t()) :: String.t()
  def provider_start_path(provider), do: "/auth/user/#{provider}"

  @doc "The page named by the `strona` value of `provider_auth_path/2`."
  @spec provider_auth_page(String.t()) :: :registration | :login
  def provider_auth_page("zarejestruj"), do: :registration
  def provider_auth_page("zaloguj"), do: :login

  defp page_value(:registration), do: "zarejestruj"
  defp page_value(:login), do: "zaloguj"
  defp page_value(:settings), do: "ustawienia"
end
