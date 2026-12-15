defmodule Firmowid.Core.Terms do
  @moduledoc """
  The version of the Terms of Service and the Privacy Policy: the day the current
  texts take effect. A new account accepts it when it is created and stores it with
  the date of acceptance.

  One version covers both texts. Bump it to the day the change takes effect,
  announced at least 14 days ahead (§24 of the Terms of Service), whenever the
  Terms of Service or the Privacy Policy change. Until that day the owner of each
  existing organization accepts or refuses the new version on its behalf
  (`Firmowid.Core.TermsDecision`); from that day an organization whose owner has
  not accepted it is suspended (see `suspended?/1`).
  """

  alias Firmowid.LocalDate

  @version "2026-12-29"

  @doc "The current version of the Terms of Service and the Privacy Policy."
  @spec version() :: String.t()
  def version, do: @version

  @doc "The day the current version takes effect."
  @spec effective_on() :: Date.t()
  def effective_on, do: Date.from_iso8601!(@version)

  @doc """
  Today, a day in Poland; the `:terms_today` application env overrides it, as tests
  do to stand before or after the effective day without moving the version.
  """
  @spec today() :: Date.t()
  def today, do: Application.get_env(:firmowid, :terms_today) || LocalDate.today()

  @doc "Whether the current version is in effect on `today`, a day in Poland."
  @spec in_effect?(Date.t()) :: boolean()
  def in_effect?(today \\ today()), do: Date.compare(today, effective_on()) != :lt

  @doc """
  Whether the organization's access is suspended: the current version is in effect
  and its owner has not accepted it (the Organization `:terms_accepted?`
  calculation, which must be loaded).
  """
  @spec suspended?(%{:terms_accepted? => boolean(), optional(atom()) => any()}, Date.t()) ::
          boolean()
  def suspended?(%{terms_accepted?: accepted?}, on \\ today()) when is_boolean(accepted?),
    do: not accepted? and in_effect?(on)
end
