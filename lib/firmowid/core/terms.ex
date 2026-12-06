defmodule Firmowid.Core.Terms do
  @moduledoc """
  The version of the Terms of Service and the Privacy Policy that a new account
  accepts when it is created; the account stores it with the date of acceptance.

  One version covers both texts. Bump it to the day of the change whenever the
  Terms of Service or the Privacy Policy change.
  """

  @version "2026-12-03"

  @doc "The current version of the Terms of Service and the Privacy Policy."
  @spec version() :: String.t()
  def version, do: @version
end
