defmodule Firmowid.Invoicing.Validations.ValidateBuyerOtherTaxId do
  @moduledoc """
  Allows `buyer_other_tax_id` only on a company in another EU country with a tax ID and no PESEL.

  The mark says that such a company is identified by a tax ID other than its EU VAT number
  (FA(3) `KodKraju`+`NrID`), which its country alone would not tell. An imported document may leave
  out the country of such a number, and the mark then tells its buyer from one without a country,
  who is taken to be Polish. For every other buyer the kind of its tax ID follows from its country
  and type, and the mark would contradict it. The atomic rule and the constraint allow a missing
  country too, as SQL compares it with the list to NULL.
  `check_constraint/0` states the same rule for the resource's database check constraint.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidAttribute
  alias Firmowid.Invoicing.CountryCodes

  @countries CountryCodes.other_tax_id_countries()
  @fields [:buyer_other_tax_id, :buyer_type, :buyer_country, :buyer_id, :buyer_pesel]

  @impl true
  def validate(changeset, _opts, _context) do
    %{
      buyer_other_tax_id: other_tax_id?,
      buyer_type: type,
      buyer_country: country,
      buyer_id: id,
      buyer_pesel: pesel
    } =
      Map.new(@fields, &{&1, Ash.Changeset.get_attribute(changeset, &1)})

    if other_tax_id? != true or
         (type == :company and (is_nil(country) or country in @countries) and present?(id) and
            not present?(pesel)),
       do: :ok,
       else: {:error, field: :buyer_other_tax_id, message: message()}
  end

  @impl true
  def atomic(_changeset, _opts, _context) do
    {:atomic, @fields,
     expr(
       ^atomic_ref(:buyer_other_tax_id) == true and
         not (^atomic_ref(:buyer_type) == :company and ^atomic_ref(:buyer_country) in ^@countries and
                not is_nil(^atomic_ref(:buyer_id)) and ^atomic_ref(:buyer_id) != "" and
                (is_nil(^atomic_ref(:buyer_pesel)) or ^atomic_ref(:buyer_pesel) == ""))
     ),
     expr(
       error(^InvalidAttribute, %{
         field: :buyer_other_tax_id,
         value: ^atomic_ref(:buyer_other_tax_id),
         message: ^message()
       })
     )}
  end

  @doc "The same rule as the check constraint of a table with the buyer fields."
  @spec check_constraint() :: String.t()
  def check_constraint do
    """
    NOT buyer_other_tax_id
    OR (
      buyer_type = 'company'
      AND COALESCE(buyer_id, '') <> ''
      AND COALESCE(buyer_pesel, '') = ''
      AND buyer_country IN (#{Enum.map_join(@countries, ", ", &"'#{&1}'")})
    )
    """
  end

  defp present?(value), do: value not in [nil, ""]

  defp message,
    do:
      gettext_noop(
        "Only a company from another EU country, with its tax ID, can be identified by a tax ID other than its EU VAT number."
      )
end
