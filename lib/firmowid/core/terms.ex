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

  The version it replaces moves to `previous_version/0`: until the new one takes
  effect, the previous one still binds, so an organization that accepted it keeps
  what it allows, and one that did not stays suspended. Bump the version only once
  the previous one is in effect, since only two are kept.
  """

  alias Firmowid.LocalDate

  @version "2027-01-14"
  @previous_version "2026-12-29"

  @doc "The current version of the Terms of Service and the Privacy Policy."
  @spec version() :: String.t()
  def version, do: @version

  @doc "The version in effect until the current one takes effect."
  @spec previous_version() :: String.t()
  def previous_version, do: @previous_version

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

  @doc "The day the version in effect on `today` took effect; the previous one's before the current one's."
  @spec binding_since(Date.t()) :: Date.t()
  def binding_since(today \\ today()),
    do: if(in_effect?(today), do: effective_on(), else: Date.from_iso8601!(@previous_version))

  @doc """
  Whether the organization's owner has accepted the texts that bind it: the current
  version, or until it takes effect the previous one (the Organization
  `:terms_accepted?` and `:previous_terms_accepted?` calculations, which must be loaded).
  A filter uses the Organization `:binding_terms_accepted?` calculation, the same rule.
  """
  @spec accepted?(
          %{
            :terms_accepted? => boolean(),
            :previous_terms_accepted? => boolean(),
            optional(atom()) => any()
          },
          Date.t()
        ) :: boolean()
  def accepted?(%{terms_accepted?: current?, previous_terms_accepted?: previous?}, on \\ today())
      when is_boolean(current?) and is_boolean(previous?), do: current? or (previous? and not in_effect?(on))

  @doc "Whether the organization's access is suspended: texts are in effect that its owner has not accepted."
  @spec suspended?(
          %{
            :terms_accepted? => boolean(),
            :previous_terms_accepted? => boolean(),
            optional(atom()) => any()
          },
          Date.t()
        ) :: boolean()
  def suspended?(organization, on \\ today()),
    do: not accepted?(organization, on) and Date.compare(on, binding_since(on)) != :lt
end
