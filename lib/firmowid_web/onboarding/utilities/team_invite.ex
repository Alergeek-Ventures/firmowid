defmodule FirmowidWeb.Onboarding.Utilities.TeamInvite do
  @moduledoc """
  The invitation a person joins a team with, in the sign-up flow. The code is the one the app
  already issues (`Firmowid.Core.OrganizationInvite`: 20 random bytes, valid for a week, used once,
  with the role of the invitation). Looking a code up only reads it; it is used up when the person
  has logged in and joins (`join/2`), never before.

  An invitation names no address: whoever holds the code can join, with whichever account they log
  in to, exactly as in the app's own joining.
  """
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias Firmowid.Core
  alias Firmowid.Core.RegisteredCompany
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias FirmowidWeb.Onboarding.Utilities.CardData

  @doc "The active invitation of `code`, with its company's name, or `nil`."
  @spec find(String.t() | nil) :: struct() | nil
  def find(code) do
    case String.trim(code || "") do
      "" ->
        nil

      code ->
        %{invite_code: code}
        |> Core.query_to_read_invite_by_code()
        |> Ash.read_one!(load: [:organization_name])
    end
  end

  @doc """
  The card of an invitation (blank while there is none): the company as the card of the sign-up shows
  it, from the company's own data. The data of a company is public (the registers' own), and the
  holder of a valid code is the company's invited employee.
  """
  @spec card(struct() | nil) :: map()
  def card(nil), do: %{name: nil, legal_form: nil, bills_hourly: nil, rows: []}

  def card(invite) do
    # The company's data is public (the registers' own) and shown to the holder of a valid code, who has no
    # account yet to authorize as.
    organization =
      invite
      # credo:disable-for-next-line
      |> Ash.load!(:organization, tenant: invite.organization_id, authorize?: false)
      |> Map.fetch!(:organization)

    {name, legal_form} = CardData.split_name(organization.name)

    %{
      name: name,
      legal_form: legal_form,
      bills_hourly: nil,
      rows:
        CardData.rows(
          NIP: CardData.format_nip(organization.nip),
          Address: organization.address,
          PKD: activity(organization.nip),
          VAT: CardData.vat_label(organization.is_vat_payer)
        )
    }
  end

  # The registers' answer the lookup kept for this NIP.
  defp activity(nip) do
    scope = %Scope{actor: %SystemActor{org_id: nil, role: :onboarding_link}, tenant: nil}

    case Core.list_registered_companies!([nip], scope: scope) do
      [company | _others] -> RegisteredCompany.activity(company)
      [] -> nil
    end
  end

  @doc "Joins `user` to the company of `code` with the role of the invitation, and uses the code up."
  @spec join(String.t(), struct()) :: {:ok, String.t()} | {:error, String.t()}
  def join(code, user) do
    case find(code) do
      nil ->
        {:error, invalid_message()}

      invite ->
        name = user.email |> to_string() |> String.split("@") |> hd()

        case Core.consume_invite(invite, %{name: name},
               tenant: invite.organization_id,
               actor: user
             ) do
          {:ok, invite} ->
            {:ok, invite.organization_id}

          {:error,
           %Invalid{
             errors: [
               %Ash.Error.Changes.InvalidChanges{fields: [:organization_id], message: message}
             ]
           }} ->
            {:error, message}

          {:error, %Forbidden{}} ->
            {:error, gettext("Not available while you are using the app as a customer.")}

          {:error, _other} ->
            {:error, invalid_message()}
        end
    end
  end

  @doc "What is said of a code that is wrong, used or past its week."
  @spec invalid_message() :: String.t()
  def invalid_message,
    do: pgettext("registration", "This code is invalid or has expired. Ask your employer for a new invitation.")
end
