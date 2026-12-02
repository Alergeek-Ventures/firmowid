defmodule FirmowidWeb.Auth.Utilities.Navigation do
  @moduledoc "Addresses and query vocabulary of the authentication pages."

  @google_auth_path "/auth/user/google"

  @doc "The Google OAuth start as linked from the sign-up or sign-in page."
  @spec google_auth_path(:registration | :login, boolean()) :: String.t()
  def google_auth_path(page, remember_me) do
    query = [strona: page_value(page)]
    query = if remember_me, do: query ++ [remember_me: true], else: query
    @google_auth_path <> "?" <> URI.encode_query(query)
  end

  defp page_value(:registration), do: "zarejestruj"
  defp page_value(:login), do: "zaloguj"
end
