defmodule FirmowidWeb.Onboarding.Navigation do
  @moduledoc """
  Canonical paths and order of the sign-up flow that starts with the anonymous company card.

  `@flow` lists the steps that exist. The draft's `last_step` says how far a visitor got, and
  a step that the visitor has not reached sends them to the one they have.
  """
  use FirmowidWeb, :verified_routes

  alias Firmowid.Core.OnboardingDraft

  @type step :: :company | :industry | :ksef | :bank | :plan | :login

  # Every step of the draft, in the order of the design; the flow below is the part built so far.
  @order [:company, :industry, :ksef, :bank, :plan]

  # KSeF (06) and bank (07) go between the industry and the plan once they are designed: add
  # them here and in `path/1`, and nothing else has to change.
  @flow [:company, :industry, :ksef, :bank, :plan, :login]

  @doc "Returns the welcome screen, where a person says whether they set up a company or join a team."
  @spec start_path() :: String.t()
  def start_path, do: ~p"/rejestracja"

  @doc "Returns the NIP step, which finds the company in the register."
  @spec nip_path() :: String.t()
  def nip_path, do: path(:company)

  @doc "Returns the path of a step."
  @spec path(step()) :: String.t()
  def path(:company), do: ~p"/rejestracja/nip"
  def path(:industry), do: ~p"/rejestracja/branza"
  def path(:ksef), do: ~p"/rejestracja/ksef"
  def path(:bank), do: ~p"/rejestracja/bank"
  def path(:plan), do: ~p"/rejestracja/plan"
  def path(:login), do: ~p"/rejestracja/zaloguj"

  # The steps a visitor can log in from, as the `z` parameter of the login screens names them.
  @from %{
    "nip" => :company,
    "branza" => :industry,
    "ksef" => :ksef,
    "bank" => :bank,
    "plan" => :plan
  }

  @doc """
  Returns the screen where the visitor types the code that is on its way; `from` is the step a login in
  the middle of the steps began on, `error` the reason the last code was not taken (`:wrong`, `:limit`).
  """
  @spec sent_path(step() | nil, atom() | nil) :: String.t()
  def sent_path(from \\ nil, error \\ nil),
    do: with_query(~p"/rejestracja/sprawdz-skrzynke", z: from_param(from), blad: error_param(error))

  @doc "Returns the screen where the visitor writes another address."
  @spec change_email_path(step() | nil) :: String.t()
  def change_email_path(from \\ nil), do: with_from(~p"/rejestracja/zmien-email", from)

  @doc "Returns the login a visitor reaches from the header of `from`, a step before the last."
  @spec in_steps_path(step()) :: String.t()
  def in_steps_path(from), do: with_from(~p"/rejestracja/logowanie", from)

  @doc """
  Returns where the header's "Log in" leads on `from`: to the login that keeps the draft when
  there is one, otherwise to the ordinary login.
  """
  @spec header_login_path(OnboardingDraft.t() | nil, step()) :: String.t()
  def header_login_path(nil, _from), do: ~p"/zaloguj"
  def header_login_path(_draft, from), do: in_steps_path(from)

  @doc "Returns the path of the login by Google that begins in the middle of the steps."
  @spec google_path(step() | nil) :: String.t()
  def google_path(nil), do: ~p"/rejestracja/google"
  def google_path(from), do: with_from(~p"/rejestracja/logowanie/google", from)

  @doc "Returns the path that takes a visitor in the middle of the steps to the password sign-in."
  @spec password_sign_in_path(step() | nil) :: String.t()
  def password_sign_in_path(from), do: with_from(~p"/rejestracja/logowanie/haslem", from)

  @doc "Returns the screen where a visitor sets the password of the account."
  @spec password_path() :: String.t()
  def password_path, do: ~p"/rejestracja/haslo"

  @doc "Returns where the bank sends the visitor back to; the bank's own id says which bank it was."
  @spec bank_return_path(String.t()) :: String.t()
  def bank_return_path(institution_id), do: ~p"/rejestracja/bank/powrot/#{institution_id}"

  @doc "Returns the screen that says the bank was connected in another browser than the one the flow runs in."
  @spec bank_elsewhere_path(String.t()) :: String.t()
  def bank_elsewhere_path(state), do: ~p"/rejestracja/bank/polaczono?#{[stan: state]}"

  @doc "Returns the screen where a person joining a team writes the code of the invitation."
  @spec team_path(String.t() | nil) :: String.t()
  def team_path(code \\ nil), do: with_code(~p"/rejestracja/zespol", code)

  @doc "Returns the screen where the person joining a team gives the address the code goes to."
  @spec team_email_path(String.t()) :: String.t()
  def team_email_path(code), do: with_code(~p"/rejestracja/zespol/e-mail", code)

  @doc "Returns the login of a person joining a team with `code`."
  @spec team_login_path(String.t()) :: String.t()
  def team_login_path(code), do: with_code(~p"/rejestracja/zespol/logowanie", code)

  @doc "Returns the screen where a person joining a team types the code that is on its way; the signed `binding` for the address the code went to lets the screen survive a reload."
  @spec team_sent_path(String.t(), atom() | nil, String.t() | nil) :: String.t()
  def team_sent_path(code, error \\ nil, binding \\ nil),
    do: with_query(~p"/rejestracja/zespol/sprawdz-skrzynke", kod: code, blad: error_param(error), t: binding)

  @doc "Returns the path that takes a person joining a team to Google."
  @spec team_google_path(String.t()) :: String.t()
  def team_google_path(code), do: with_code(~p"/rejestracja/zespol/google", code)

  @doc "Returns the path that takes a person joining a team to the password sign-in."
  @spec team_password_path(String.t()) :: String.t()
  def team_password_path(code), do: with_code(~p"/rejestracja/zespol/haslem", code)

  defp with_code(path, nil), do: path
  defp with_code(path, code), do: path <> "?" <> URI.encode_query(kod: code)

  @doc "Returns the screen that tells the account of the address exists."
  @spec existing_account_path() :: String.t()
  def existing_account_path, do: ~p"/rejestracja/konto-istnieje"

  @doc "The step that the `z` parameter names, or `nil`."
  @spec from_step(term()) :: step() | nil
  def from_step(param), do: Map.get(@from, param)

  @doc "The value of `from` in a query."
  @spec from_param(step() | nil) :: String.t() | nil
  def from_param(nil), do: nil

  def from_param(step), do: Enum.find_value(@from, fn {param, value} -> if value == step, do: param end)

  defp with_from(path, nil), do: path
  defp with_from(path, from), do: path <> "?" <> URI.encode_query(z: from_param(from))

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

  @doc "Returns how many of the header's five bars are filled on `step`."
  @spec bars(step()) :: pos_integer()
  def bars(:company), do: 2
  def bars(:industry), do: 3
  def bars(:ksef), do: 4
  def bars(:bank), do: 5
  def bars(:plan), do: 5
  def bars(:login), do: 5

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
        if rank(draft) >= rank(Enum.at(@flow, index - 1)),
          do: :ok,
          else: {:redirect, resume_path(draft)}
    end
  end

  @doc "Returns `step` if it is further than the draft's last step, otherwise the last step, so going back never loses progress."
  @spec advance(OnboardingDraft.t() | nil, step()) :: step()
  def advance(draft, step), do: if(rank(step) > rank(draft), do: step, else: draft.last_step)

  @doc "Returns the first step the visitor has not been through, which is where they pick up again."
  @spec resume_path(OnboardingDraft.t() | nil) :: String.t()
  def resume_path(draft) do
    @flow |> Enum.find(&(rank(&1) > rank(draft))) |> Kernel.||(:plan) |> path()
  end

  defp rank(nil), do: -1
  defp rank(%{last_step: nil}), do: -1
  defp rank(%{last_step: step}), do: rank(step)
  defp rank(:login), do: length(@order)
  defp rank(step), do: Enum.find_index(@order, &(&1 == step))
end
