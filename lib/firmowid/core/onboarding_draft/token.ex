defmodule Firmowid.Core.OnboardingDraft.Token do
  @moduledoc """
  The secret that gives an anonymous visitor access to their onboarding draft.

  The browser keeps the raw token, the database only its SHA-256 hash, so a leaked table
  opens no draft. The token is 32 random bytes, so its hash can be looked up directly.
  """

  @bytes 32

  @doc "Returns a new random token, URL-safe and without padding (43 characters)."
  @spec generate() :: String.t()
  def generate, do: @bytes |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

  @doc "Returns the hash the database stores for `token`."
  @spec hash(String.t()) :: binary()
  def hash(token) when is_binary(token), do: :crypto.hash(:sha256, token)
end
