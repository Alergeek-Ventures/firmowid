defmodule FirmowidWeb.Auth.Utilities.SignInCodeLink do
  @moduledoc """
  The link in a sign-in code email. It carries the address and the code, signed, so the
  page it opens fills both in and the person only confirms. The code signs in by itself,
  so the link expires with it; the page's path is redacted from telemetry.
  """
  alias FirmowidWeb.Core.Endpoint

  @salt "sign-in code link"
  # The lifetime of the code (the User `:otp` strategy's `otp_lifetime`).
  @max_age 15 * 60

  @doc "The address of the page that signs in to `email` with `code`."
  @spec url(String.t(), String.t()) :: String.t()
  def url(email, code) do
    token = Phoenix.Token.sign(Endpoint, @salt, %{"email" => email, "code" => code})
    Endpoint.url() <> "/zaloguj-kodem/#{token}"
  end

  @doc "The address and the code of a link's token, while the code is valid."
  @spec verify(String.t()) :: {:ok, %{String.t() => String.t()}} | {:error, :expired | :invalid}
  def verify(token), do: Phoenix.Token.verify(Endpoint, @salt, token, max_age: @max_age)
end
