defmodule Firmowid.Invoicing.Validations.ValidateInternalId do
  @moduledoc """
  Checks a counterparty's internal ID (FA(3) `IDWew`): a valid NIP, a dash and five digits.
  A Polish company needs its NIP or, for a unit such as a school or a branch, this internal ID.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Changeset
  alias Firmowid.Invoicing.TaxId

  @impl true
  def validate(changeset, _opts, _context) do
    internal_id = Changeset.get_attribute(changeset, :internal_id)

    cond do
      polish_company?(changeset) and is_nil(internal_id) and
          is_nil(Changeset.get_attribute(changeset, :tax_id)) ->
        {:error, field: :tax_id, message: gettext_noop("Enter the NIP or the internal ID of a Polish company")}

      is_nil(internal_id) or TaxId.valid_internal_id?(internal_id) ->
        :ok

      true ->
        {:error,
         field: :internal_id,
         message: gettext_noop("Enter the internal ID as the NIP, a dash and five digits, e.g. 1234563218-00001.")}
    end
  end

  defp polish_company?(changeset),
    do: Changeset.get_attribute(changeset, :type) == :company and Changeset.get_attribute(changeset, :country) == "PL"
end
