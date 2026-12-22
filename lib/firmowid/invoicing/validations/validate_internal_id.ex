defmodule Firmowid.Invoicing.Validations.ValidateInternalId do
  @moduledoc """
  Checks a counterparty's internal ID (FA(3) `IDWew`): a valid NIP, a dash and five digits.

  A Polish company needs it or its NIP, unless it is saved as a unit of another counterparty
  (`Changes.MakeUnitOf`): a school may have neither and still be named on its municipality's
  invoices (FA(3) `BrakID`). One saved without them can be updated without them.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Changeset
  alias Firmowid.Invoicing.TaxId

  @impl true
  def validate(changeset, _opts, _context) do
    internal_id = Changeset.get_attribute(changeset, :internal_id)

    cond do
      is_nil(internal_id) and is_nil(Changeset.get_attribute(changeset, :tax_id)) and
          polish_company?(changeset) ->
        identifier_error(changeset)

      is_nil(internal_id) or TaxId.valid_internal_id?(internal_id) ->
        :ok

      true ->
        {:error,
         field: :internal_id,
         message: gettext_noop("Enter the internal ID as the NIP, a dash and five digits, e.g. 1234563218-00001.")}
    end
  end

  defp identifier_error(%{action_type: :update, data: %{type: :company, country: "PL", tax_id: nil, internal_id: nil}}),
    do: :ok

  defp identifier_error(changeset) do
    case Changeset.fetch_argument(changeset, :unit_of_id) do
      {:ok, id} when is_binary(id) ->
        :ok

      # The form of a unit sends its owner's field even when it is empty.
      {:ok, nil} ->
        {:error, field: :unit_of_id, message: gettext_noop("Choose the counterparty it belongs to")}

      :error ->
        {:error, field: :tax_id, message: gettext_noop("Enter the NIP or the internal ID of a Polish company")}
    end
  end

  defp polish_company?(changeset),
    do: Changeset.get_attribute(changeset, :type) == :company and Changeset.get_attribute(changeset, :country) == "PL"
end
