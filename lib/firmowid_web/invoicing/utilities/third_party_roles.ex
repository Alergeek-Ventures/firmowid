defmodule FirmowidWeb.Invoicing.Utilities.ThirdPartyRoles do
  @moduledoc """
  The roles of an invoice's third parties (FA(3) `Podmiot3`) as the user chooses them.

  A choice is not always a role of its own: a recipient that is a branch of the buyer is the
  recipient role, and a recipient that is another company is the other role described as
  "Odbiorca" (`Firmowid.Invoicing.ThirdPartyRole`). `role` and `preset` say how a choice is
  stored; `preset` is the description it always has.
  """
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Invoicing.ThirdPartyRole

  # The description FA(3) expects of a recipient that is no unit of the buyer, in the
  # invoice's language.
  @recipient_description "Odbiorca"

  @choices [
    %{id: :branch, role: :recipient, preset: nil},
    %{id: :other_recipient, role: :other, preset: @recipient_description},
    %{id: :payer, role: :payer, preset: nil},
    %{id: :local_government_unit, role: :local_government_unit, preset: nil},
    %{id: :employee, role: :employee, preset: nil},
    %{id: :vat_group_member, role: :vat_group_member, preset: nil},
    %{id: :co_buyer, role: :co_buyer, preset: nil},
    %{id: :other, role: :other, preset: nil}
  ]

  @type choice :: %{id: atom(), role: atom(), preset: String.t() | nil}

  @doc "The choice with the id, given as an atom or as a form sends it; nil for an unknown one."
  @spec get(atom() | String.t() | nil) :: choice() | nil
  def get(id) when is_binary(id), do: Enum.find(@choices, &(Atom.to_string(&1.id) == id))
  def get(id), do: Enum.find(@choices, &(&1.id == id))

  @doc "Which choice a party or a remembered relation stands for."
  @spec of(%{role: atom(), role_description: String.t() | nil}) :: atom()
  def of(%{role: :recipient}), do: :branch
  def of(%{role: :other, role_description: @recipient_description}), do: :other_recipient
  def of(%{role: role}), do: role

  @doc "The name of a choice."
  @spec label(atom()) :: String.t()
  def label(:branch), do: gettext("Buyer's branch")
  def label(:other_recipient), do: gettext("Another recipient")
  def label(:payer), do: gettext("Payer")
  def label(:local_government_unit), do: gettext("Local government unit")
  def label(:employee), do: gettext("Employee")
  def label(:vat_group_member), do: gettext("VAT group member")
  def label(:co_buyer), do: gettext("Additional buyer")
  def label(:other), do: gettext("Someone else")
  # A role the wizard does not offer, which only an imported invoice has.
  def label(role), do: ThirdPartyRole.label(role)

  @doc "The role of a party in words: its own description for the other role."
  @spec party_label(%{role: atom(), role_description: String.t() | nil}) :: String.t()
  def party_label(party) do
    case __MODULE__.of(party) do
      :other -> party.role_description || label(:other)
      id -> label(id)
    end
  end

  @doc "The choices as the options of a select, all of them or the given ones."
  @spec options([atom()]) :: [{String.t(), String.t()}]
  def options(ids \\ Enum.map(@choices, & &1.id)), do: Enum.map(ids, &{label(&1), Atom.to_string(&1)})

  @doc "The role and its description as stored, for a choice and what the user described it with."
  @spec attributes(choice(), String.t() | nil) :: %{
          role: atom(),
          role_description: String.t() | nil
        }
  def attributes(choice, description) do
    description = if is_binary(description), do: String.trim(description)

    %{
      role: choice.role,
      role_description: choice.preset || if(choice.id == :other and description != "", do: description)
    }
  end
end
