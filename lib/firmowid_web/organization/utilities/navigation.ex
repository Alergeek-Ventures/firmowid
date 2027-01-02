defmodule FirmowidWeb.Organization.Utilities.Navigation do
  @moduledoc """
  Central navigation contract for organization onboarding routes.
  """
  use FirmowidWeb, :verified_routes

  @type onboarding_step :: :firma | :branza | :dolacz
  @type first_step :: :ksef | :bank | :plan | :gotowe

  @doc """
  Returns the canonical onboarding path, at its first step or at `step`.
  """
  @spec onboarding_path(onboarding_step() | nil) :: String.t()
  def onboarding_path(step \\ nil)
  def onboarding_path(nil), do: ~p"/organizacja"
  def onboarding_path(step), do: ~p"/organizacja?#{[krok: step]}"

  @doc "Returns the path of the setup steps that follow creating an organization."
  @spec first_steps_path(first_step() | nil) :: String.t()
  def first_steps_path(step \\ nil)
  def first_steps_path(nil), do: ~p"/pierwsze-kroki"
  def first_steps_path(step), do: ~p"/pierwsze-kroki?#{[krok: step]}"

  @doc "Returns where the bank sends the owner back to; the bank's own id says which bank it was."
  @spec bank_return_path(String.t()) :: String.t()
  def bank_return_path(institution_id), do: ~p"/pierwsze-kroki/bank/powrot/#{institution_id}"

  @doc """
  Where the admin of a company still before its first steps is led: they confirm
  the company's details and industry, then go on to the first steps.
  """
  @spec setup_path() :: String.t()
  def setup_path, do: onboarding_path(:firma)

  @doc "The `cel` value of the organization switch that continues with the first steps."
  @spec first_steps_target() :: String.t()
  def first_steps_target, do: "pierwsze-kroki"
end
