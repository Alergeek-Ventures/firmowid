defmodule Firmowid.Core.Terms do
  @moduledoc """
  The version of the Terms of Service and the Privacy Policy that a new account
  accepts when it is created; the account stores it with the date of acceptance.

  One version covers both texts. Bump it to the day of the change whenever the
  Terms of Service or the Privacy Policy change.
  """

  @version "2026-12-10"
  @existing_users_from ~D[2026-12-11]

  @doc "The current version of the Terms of Service and the Privacy Policy."
  @spec version() :: String.t()
  def version, do: @version

  @doc """
  The day from which the current Terms of Service bind accounts created before
  `version/0`; new accounts are bound from the day of the version. Set both together.
  """
  @spec existing_users_from() :: Date.t()
  def existing_users_from, do: @existing_users_from
end
