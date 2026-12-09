defmodule Firmowid.Invoicing.Changes.ClearIrrelevantBuyerFields do
  @moduledoc """
  Ash change that clears fields irrelevant to the selected buyer type.

  When switching from company to individual, clears company-specific fields.
  When switching from individual to company, clears individual-specific fields.
  These act only on actual type transitions, not on every update.

  A private individual is identified by PESEL in Poland and by their own country's number
  (in the tax ID field) abroad, so on every update an individual keeps only the one that
  fits their country (`CountryCodes.pesel_country?/1`).

  ## Options

    * `:type_field` — atom (`:buyer_type` or `:type`)
    * `:company_fields` — list of atoms to clear when switching to individual
      (e.g. `[:buyer_full_name]` or `[:full_name]`)
    * `:individual_fields` — list of atoms to clear when switching to company
      (e.g. `[:buyer_pesel, :buyer_given_name, :buyer_surname]` or `[:pesel, :given_name, :surname]`)
    * `:country_field`, `:id_field`, `:pesel_field` — atoms naming the individual's country,
      tax ID and PESEL fields
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.CountryCodes

  @impl true
  def change(changeset, opts, _context) do
    changeset =
      if Ash.Changeset.changing_attribute?(changeset, opts[:type_field]) do
        clear_fields_for_type(changeset, opts)
      else
        changeset
      end

    clear_individual_identifier(changeset, opts)
  end

  defp clear_fields_for_type(changeset, opts) do
    case Ash.Changeset.get_attribute(changeset, opts[:type_field]) do
      :individual -> clear_attributes(changeset, opts[:company_fields] || [])
      :company -> clear_attributes(changeset, opts[:individual_fields] || [])
      _ -> changeset
    end
  end

  defp clear_individual_identifier(changeset, opts) do
    type = Ash.Changeset.get_attribute(changeset, opts[:type_field])
    country = Ash.Changeset.get_attribute(changeset, opts[:country_field])

    cond do
      type != :individual -> changeset
      CountryCodes.pesel_country?(country) -> clear_attributes(changeset, [opts[:id_field]])
      true -> clear_attributes(changeset, [opts[:pesel_field]])
    end
  end

  defp clear_attributes(changeset, fields) do
    Enum.reduce(fields, changeset, fn field, cs ->
      Ash.Changeset.force_change_attribute(cs, field, nil)
    end)
  end
end
