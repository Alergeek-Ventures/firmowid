defmodule Firmowid.Invoicing.Changes.SaveTypedBuyer do
  @moduledoc """
  Saves a buyer typed by hand in the wizard as a counterparty and links the draft to it, in
  the action's transaction. A buyer already saved is only linked: its card keeps its data
  and the draft keeps what was typed. Does nothing when the draft names a counterparty.

  A saved buyer is recognised by its tax ID and country or PESEL, which are unique in the
  organization, and one without either by the same name and address.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.IdentifierNormalization

  require Ash.Query

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      # A counterparty cannot hold an EU company's number that is not a VAT one.
      if Ash.Changeset.get_attribute(changeset, :counterparty_id) ||
           Ash.Changeset.get_attribute(changeset, :buyer_other_tax_id),
         do: changeset,
         else: link(changeset, Ash.Context.to_opts(context))
    end)
  end

  defp link(changeset, opts) do
    buyer = buyer(changeset)

    with {:ok, saved} <-
           Invoicing.list_counterparties(
             %{status: :all},
             Keyword.put(opts, :query, same_buyer(buyer))
           ),
         {:ok, counterparty} <- first_or_create(saved, buyer, opts) do
      Ash.Changeset.force_change_attribute(
        changeset,
        :counterparty_id,
        Counterparty.current_id(counterparty)
      )
    else
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  defp first_or_create([counterparty | _], _buyer, _opts), do: {:ok, counterparty}

  defp first_or_create([], buyer, opts) do
    Invoicing.create_counterparty(
      buyer,
      Keyword.put(opts, :context, %{analytics_source: :invoice_creator})
    )
  end

  defp buyer(changeset) do
    value = &Ash.Changeset.get_attribute(changeset, &1)
    address = value.(:buyer_address)
    named_country = CountryCodes.other_address_country(address, value.(:buyer_country))

    %{
      type: value.(:buyer_type),
      tax_id: value.(:buyer_id),
      full_name: value.(:buyer_full_name),
      given_name: value.(:buyer_given_name),
      surname: value.(:buyer_surname),
      pesel: value.(:buyer_pesel),
      # A counterparty has one country, so an address in another one is saved only when it
      # names that country itself; else it stays on the invoice.
      address: if(value.(:buyer_address_country) == named_country, do: address),
      country: value.(:buyer_country),
      email: value.(:buyer_email),
      phone: value.(:buyer_phone),
      description: value.(:buyer_description),
      krs: Ash.Changeset.get_argument(changeset, :buyer_krs),
      regon: Ash.Changeset.get_argument(changeset, :buyer_regon)
    }
  end

  defp same_buyer(%{country: country} = buyer) do
    tax_id = IdentifierNormalization.normalize_tax_id(buyer.tax_id, country)
    pesel = IdentifierNormalization.normalize_pesel(buyer.pesel)

    cond do
      tax_id ->
        Ash.Query.filter(Counterparty, normalized_tax_id == ^tax_id and country == ^country)

      pesel ->
        Ash.Query.filter(Counterparty, pesel == ^pesel)

      buyer.type == :company ->
        Counterparty
        |> same_address(buyer)
        |> Ash.Query.filter(type == :company and full_name == ^buyer.full_name)

      true ->
        Counterparty
        |> same_address(buyer)
        |> Ash.Query.filter(type == :individual and given_name == ^buyer.given_name and surname == ^buyer.surname)
    end
  end

  # Only a counterparty without identifiers: the same name with one can be somebody else.
  defp same_address(query, buyer) do
    Ash.Query.filter(
      query,
      is_nil(normalized_tax_id) and is_nil(pesel) and country == ^buyer.country and
        address == ^buyer.address
    )
  end
end
