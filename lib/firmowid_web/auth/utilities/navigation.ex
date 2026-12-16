defmodule FirmowidWeb.Auth.Utilities.Navigation do
  @moduledoc "Addresses and query vocabulary of the authentication pages."

  @google_auth_path "/auth/user/google"

  @doc """
  Where the Google button on the sign-up or sign-in page submits its form, naming its page
  (see `FirmowidWeb.Auth.Controllers.AuthController.start_google/2`).
  """
  @spec google_auth_path(:registration | :login) :: String.t()
  def google_auth_path(page) do
    @google_auth_path <> "?" <> URI.encode_query(strona: page_value(page))
  end

  @doc "The page named by the `strona` value of `google_auth_path/1`."
  @spec google_auth_page(String.t()) :: :registration | :login
  def google_auth_page("zarejestruj"), do: :registration
  def google_auth_page("zaloguj"), do: :login

  defp page_value(:registration), do: "zarejestruj"
  defp page_value(:login), do: "zaloguj"
end
