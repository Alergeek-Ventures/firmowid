defmodule Firmowid.Invoicing.Changes.BindInvoiceCounterparty do
  @moduledoc """
  Binds a same-organization counterparty without altering the invoice's buyer or seller data.

  An explicit counterparty is checked to belong to the organization. Without one, the
  invoice is bound to the counterparty its identifiers name without doubt: the same
  PESEL, or the same tax ID and country, and the same type when the invoice states one.
  A cost invoice read from a document has no seller country, so there a valid Polish
  NIP counts as Polish.

  The other direction, a counterparty saved for existing invoices, is
  `Firmowid.Invoicing.Changes.LinkMatchingInvoices`.

  ## Options

    * `:tax_id` — the tax ID attribute (`:buyer_id` or `:seller_nip`)
    * `:country` — the country attribute (`:buyer_country` or `:seller_country_code`)
    * `:type` — the counterparty type attribute, optional (`:buyer_type`)
    * `:pesel` — the PESEL attribute, optional (`:buyer_pesel`)
    * `:nip_country?` — whether a valid Polish NIP without a country counts as Polish
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core.Nip
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.IdentifierNormalization

  require Ash.Query

  @doc "Validates an explicit counterparty or attaches a matching tenant-scoped record."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, opts, context) do
    ash_opts = Ash.Context.to_opts(context)

    case Ash.Changeset.get_attribute(changeset, :counterparty_id) do
      nil -> bind_matching_counterparty(changeset, opts, ash_opts)
      id -> validate_explicit_counterparty(changeset, id, ash_opts)
    end
  end

  defp validate_explicit_counterparty(changeset, id, opts) do
    case Counterparty.get(id, opts) do
      {:ok, %Counterparty{} = counterparty} -> link_current(changeset, counterparty)
      {:ok, nil} -> invalid_counterparty(changeset)
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  defp link_current(changeset, %{merged_into_id: nil}), do: changeset

  defp link_current(changeset, counterparty),
    do: Ash.Changeset.force_change_attribute(changeset, :counterparty_id, Counterparty.current_id(counterparty))

  defp invalid_counterparty(changeset) do
    Ash.Changeset.add_error(changeset,
      field: :counterparty_id,
      message: gettext_noop("Counterparty must belong to the current organization.")
    )
  end

  defp bind_matching_counterparty(changeset, opts, ash_opts) do
    case matching_query(changeset, opts) do
      nil ->
        changeset

      query ->
        case Counterparty.list(%{status: :all}, Keyword.put(ash_opts, :query, query)) do
          {:ok, [counterparty]} ->
            Ash.Changeset.force_change_attribute(changeset, :counterparty_id, counterparty.id)

          {:ok, _empty_or_ambiguous} ->
            changeset

          {:error, error} ->
            Ash.Changeset.add_error(changeset, error)
        end
    end
  end

  defp matching_query(changeset, opts) do
    case identifier_query(changeset, opts) do
      nil -> nil
      query -> with_type(query, changeset, opts[:type])
    end
  end

  defp identifier_query(changeset, opts) do
    case opts[:pesel] &&
           IdentifierNormalization.normalize_pesel(attribute(changeset, opts[:pesel])) do
      nil -> tax_id_query(changeset, opts)
      pesel -> Ash.Query.filter(Counterparty, pesel == ^pesel)
    end
  end

  defp tax_id_query(changeset, opts) do
    tax_id = attribute(changeset, opts[:tax_id])

    country =
      attribute(changeset, opts[:country]) || (opts[:nip_country?] && polish_if_nip(tax_id))

    case {IdentifierNormalization.normalize_tax_id(tax_id, country), country} do
      {normalized_tax_id, country} when is_binary(normalized_tax_id) and is_binary(country) ->
        Ash.Query.filter(
          Counterparty,
          normalized_tax_id == ^normalized_tax_id and country == ^country
        )

      _missing ->
        nil
    end
  end

  defp with_type(query, _changeset, nil), do: query

  defp with_type(query, changeset, type_field), do: Ash.Query.filter(query, type == ^attribute(changeset, type_field))

  defp polish_if_nip(tax_id) when is_binary(tax_id), do: if(Nip.valid?(tax_id), do: "PL")
  defp polish_if_nip(_tax_id), do: nil

  defp attribute(changeset, field), do: Ash.Changeset.get_attribute(changeset, field)
end
