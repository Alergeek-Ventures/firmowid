defmodule FirmowidWeb.Terms.Utilities.Navigation do
  @moduledoc """
  URLs of an amendment of the legal texts (`Firmowid.Core.Terms`): its page, where
  the owner's decision is sent, and the texts themselves.
  """

  use FirmowidWeb, :verified_routes

  alias FirmowidWeb.Landing.Utilities.DataProcessingTerms
  alias FirmowidWeb.Landing.Utilities.PrivacyPolicy
  alias FirmowidWeb.Landing.Utilities.TermsOfService

  @doc """
  The amendment's page: the owner decides there, and every member of a suspended
  organization is held there.
  """
  @spec amendment_path() :: String.t()
  def amendment_path, do: ~p"/zmiana-regulaminu"

  @doc "Where the owner's decision is posted (see `FirmowidWeb.Terms.Controllers.Decision`)."
  @spec decision_path() :: String.t()
  def decision_path, do: ~p"/zmiana-regulaminu/decyzja"

  @doc "The value of the posted `decyzja` param for a decision."
  @spec decision_param(:accepted | :rejected) :: String.t()
  def decision_param(:accepted), do: "akceptuje"
  def decision_param(:rejected), do: "nie-akceptuje"

  @doc "Parses the posted `decyzja` param."
  @spec parse_decision(String.t() | nil) :: {:ok, :accepted | :rejected} | :error
  def parse_decision("akceptuje"), do: {:ok, :accepted}
  def parse_decision("nie-akceptuje"), do: {:ok, :rejected}
  def parse_decision(_value), do: :error

  @doc "The texts the amendment changes, each with its title, to read in full."
  @spec documents() :: [{String.t(), String.t()}]
  def documents do
    [
      {TermsOfService.title(), ~p"/regulamin"},
      {DataProcessingTerms.title(), ~p"/zasady-powierzenia"},
      {PrivacyPolicy.title(), ~p"/polityka-prywatnosci"}
    ]
  end
end
