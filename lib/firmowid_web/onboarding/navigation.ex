defmodule FirmowidWeb.Onboarding.Navigation do
  @moduledoc """
  Canonical paths and order of the sign-up flow: the account first (`account_path/0` and the screens
  that lead from it), then the steps of the company card.

  `@flow` lists the draft's steps (`Firmowid.Core.OnboardingDraft.Steps`), which follow the welcome
  screen. The draft's `last_step` says how far a visitor got, and a step that the visitor has not
  reached sends them to the one they have.
  """
  use FirmowidWeb, :verified_routes

  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Core.OnboardingDraft.Steps

  @type step :: :company | :ksef | :bank | :plan

  @flow Steps.all()

  @doc "Returns the first screen of the flow, where a visitor makes an account or logs in."
  @spec account_path() :: String.t()
  def account_path, do: ~p"/rejestracja"

  @doc "Returns the screen where the visitor gives the address the sign-in code goes to."
  @spec email_path() :: String.t()
  def email_path, do: ~p"/rejestracja/e-mail"

  @doc "Returns the screen where the visitor logs in with a password, or sets one for a new account."
  @spec password_path() :: String.t()
  def password_path, do: ~p"/rejestracja/haslo"

  @doc "Returns the screen where the visitor types the code that is on its way; `error` is the reason the last code was not taken (`:wrong`, `:limit`)."
  @spec code_path(atom() | nil) :: String.t()
  def code_path(error \\ nil), do: with_query(~p"/rejestracja/kod", blad: error_param(error))

  @doc "Returns the welcome screen, where a person says whether they set up a company or join a team."
  @spec start_path() :: String.t()
  def start_path, do: ~p"/rejestracja/start"

  @doc "Returns the NIP step for an account that begins another company, which its address says."
  @spec new_company_path() :: String.t()
  def new_company_path, do: ~p"/rejestracja/nip?firma=nowa"

  @doc "Returns the path of a step."
  @spec path(step()) :: String.t()
  def path(:company), do: ~p"/rejestracja/nip"
  def path(:ksef), do: ~p"/rejestracja/ksef"
  def path(:bank), do: ~p"/rejestracja/bank"
  def path(:plan), do: ~p"/rejestracja/plan"

  @doc "Returns where the bank sends the visitor back to; the bank's own id says which bank it was."
  @spec bank_return_path(String.t()) :: String.t()
  def bank_return_path(institution_id), do: ~p"/rejestracja/bank/powrot/#{institution_id}"

  @doc "Returns the screen that says the bank was connected in another browser than the one the flow runs in."
  @spec bank_elsewhere_path(String.t()) :: String.t()
  def bank_elsewhere_path(state), do: ~p"/rejestracja/bank/polaczono?#{[stan: state]}"

  @doc "Returns the screen where a person joining a team writes the code of the invitation."
  @spec team_path() :: String.t()
  def team_path, do: ~p"/rejestracja/zespol"

  defp with_query(path, params) do
    case Enum.reject(params, fn {_key, value} -> is_nil(value) end) do
      [] -> path
      query -> path <> "?" <> URI.encode_query(query)
    end
  end

  defp error_param(nil), do: nil
  defp error_param(:wrong), do: "kod"
  defp error_param(:limit), do: "limit"

  @doc "The reason the query of a code screen names, or `nil`."
  @spec code_error(term()) :: :wrong | :limit | nil
  def code_error("kod"), do: :wrong
  def code_error("limit"), do: :limit
  def code_error(_param), do: nil

  @doc "Returns the final screen of the flow, for the company that was founded."
  @spec ready_path(String.t()) :: String.t()
  def ready_path(organization_id), do: ~p"/rejestracja/gotowe?#{[firma: organization_id]}"

  @doc "Returns the path of the step after `step`, or `nil` when it is the last one built."
  @spec next_path(step()) :: String.t() | nil
  def next_path(step) do
    case Enum.at(@flow, Enum.find_index(@flow, &(&1 == step)) + 1) do
      nil -> nil
      next -> path(next)
    end
  end

  @doc "Returns the path of the step before `step`; the first step goes back to the welcome screen."
  @spec previous_path(step()) :: String.t()
  def previous_path(step) do
    case Enum.find_index(@flow, &(&1 == step)) do
      0 -> start_path()
      index -> path(Enum.at(@flow, index - 1))
    end
  end

  @doc "The number of bars of the header: the steps of the company card, from the welcome screen to the plan."
  @spec step_count() :: pos_integer()
  def step_count, do: 4

  @doc "Returns how many of the header's bars are filled on `step`; `:start` is the welcome screen."
  @spec bars(:start | step()) :: pos_integer()
  def bars(:start), do: 1
  def bars(:company), do: 2
  def bars(:ksef), do: 3
  def bars(:bank), do: 4
  def bars(:plan), do: 4

  @doc """
  Lets a visitor into `step` when their draft has the step before it behind, otherwise returns
  the path of the step they have reached.
  """
  @spec guard(OnboardingDraft.t() | nil, step()) :: :ok | {:redirect, String.t()}
  def guard(draft, step) do
    case Enum.find_index(@flow, &(&1 == step)) do
      0 ->
        :ok

      index ->
        if Steps.reached?(draft, Enum.at(@flow, index - 1)),
          do: :ok,
          else: {:redirect, resume_path(draft)}
    end
  end

  @doc "Returns the first step the visitor has not been through, which is where they pick up again; the plan once all are behind."
  @spec resume_path(OnboardingDraft.t() | nil) :: String.t()
  def resume_path(draft) do
    Steps.all()
    |> Enum.find(:plan, &(not Steps.reached?(draft, &1)))
    |> path()
  end
end
