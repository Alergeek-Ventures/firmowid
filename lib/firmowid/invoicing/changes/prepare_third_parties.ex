defmodule Firmowid.Invoicing.Changes.PrepareThirdParties do
  @moduledoc """
  Prepares the `third_parties` argument for relationship management: numbers the parties in the
  order given, turns typed inputs and form params into plain attribute maps and binds each party
  to its counterparty.

  Blank texts become nil, fields of other roles are cleared (a description belongs to the other
  role, a share to an additional buyer, an account to the factor), so are the names of the other
  type (a company's name, a person's given name and surname), and a party without a
  `send_email` choice is e-mailed when it is a recipient, payer, local government unit or VAT
  group member with an address. A party is bound like the buyer
  (`Firmowid.Invoicing.Changes.BindInvoiceCounterparty`): an explicit counterparty must belong to
  the organization, otherwise the counterparty with the same internal ID, or the same tax ID and
  country, is linked.

  A null list means "unchanged", so the argument is dropped and the saved parties stay.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidAttribute
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.IdentifierNormalization
  alias Firmowid.Invoicing.ThirdPartyRole
  alias Firmowid.Invoicing.Types.ThirdPartyInput

  require Ash.Query

  @role_fields %{
    role_description: [:other],
    share: [:co_buyer],
    account_number: [:factor],
    account_swift: [:factor],
    bank_name: [:factor]
  }

  @doc "Numbers and binds the given parties, or drops a null list."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    case Ash.Changeset.fetch_argument(changeset, :third_parties) do
      {:ok, nil} ->
        Ash.Changeset.delete_argument(changeset, :third_parties)

      {:ok, parties} ->
        opts = Ash.Context.to_opts(context)

        parties
        |> Enum.with_index()
        |> Enum.reduce_while({:ok, []}, fn {party, index}, {:ok, prepared} ->
          with {:ok, party} <- cast(party, index),
               {:ok, party} <-
                 party |> attributes() |> Map.put(:index, index) |> bind_counterparty(opts) do
            {:cont, {:ok, [party | prepared]}}
          else
            {:error, error} -> {:halt, {:error, error}}
          end
        end)
        |> case do
          {:ok, prepared} ->
            Ash.Changeset.set_argument(changeset, :third_parties, Enum.reverse(prepared))

          # The later changes and validations read prepared parties only.
          {:error, error} ->
            changeset
            |> Ash.Changeset.delete_argument(:third_parties)
            |> Ash.Changeset.add_error(error)
        end

      :error ->
        changeset
    end
  end

  @doc """
  Turns a party given as a `ThirdPartyInput`, a saved `SalesInvoiceThirdParty` or a map with atom
  or string keys into the attribute map an invoice saves.
  """
  @spec attributes(struct() | map()) :: map()
  def attributes(party) when is_struct(party), do: party |> Map.from_struct() |> attributes()

  def attributes(party) do
    party =
      for field <- [:id | ThirdPartyInput.fields()], into: %{} do
        {field, party |> Map.get(field, Map.get(party, to_string(field))) |> blank_to_nil()}
      end

    role = cast_role(party.role)
    country = party.country && CountryCodes.normalize(party.country)

    party
    |> Map.merge(%{
      role: role,
      type: cast_type(party.type),
      share: cast_share(party.share),
      country: country,
      mail_country: party.mail_country && CountryCodes.normalize(party.mail_country),
      tax_id: tax_id(party.tax_id, country),
      internal_id: party.internal_id && String.replace(party.internal_id, ~r/\s/u, ""),
      send_email: send_email(party.send_email, role, party.email)
    })
    |> clear_fields_of_other_roles(role)
    |> clear_names_of_other_type()
    |> Map.reject(fn {field, value} -> field == :id and is_nil(value) end)
  end

  # A party a client or form sends as a map is cast like the wizard's, so a value of the wrong type
  # is an error on its field.
  defp cast(party, _index) when is_struct(party), do: {:ok, party}

  defp cast(party, index) do
    case Ash.Type.cast_input(ThirdPartyInput, party, skip_unknown_inputs: [:*]) do
      {:ok, party} ->
        {:ok, party}

      {:error, errors} ->
        {:error, Enum.map(errors, &cast_error(&1, [:third_parties, index]))}
    end
  end

  defp cast_error(error, path) when is_exception(error), do: Ash.Error.set_path(error, path)

  defp cast_error(error, path),
    do: InvalidAttribute.exception(field: error[:field], message: error[:message], vars: error, path: path)

  # FA(3) takes a NIP as ten digits, while one is often written with dashes or a PL prefix.
  defp tax_id(tax_id, "PL") when is_binary(tax_id), do: IdentifierNormalization.normalize_tax_id(tax_id, "PL") || tax_id

  defp tax_id(tax_id, _country), do: tax_id

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(value), do: value

  # A role the form or a client gives as text; an unknown one stays for the validation to name.
  defp cast_role(role) do
    case ThirdPartyRole.match(role) do
      {:ok, role} -> role
      :error -> role
    end
  end

  defp cast_type(type) when type in [:company, :individual], do: type
  defp cast_type("individual"), do: :individual
  defp cast_type(_type), do: :company

  # A share the form or a client gives as text or a number; an invalid one stays for the validation.
  defp cast_share(nil), do: nil

  defp cast_share(share) do
    case Decimal.cast(share) do
      {:ok, share} -> share
      :error -> share
    end
  end

  defp send_email(nil, role, email), do: ThirdPartyInput.send_email_by_default?(role, email)
  defp send_email(value, _role, _email) when value in [true, "true"], do: true
  defp send_email(_value, _role, _email), do: false

  # Like a counterparty's: a company is named by its name, a person by the given name and surname.
  defp clear_names_of_other_type(%{type: :individual} = party), do: %{party | full_name: nil}
  defp clear_names_of_other_type(party), do: %{party | given_name: nil, surname: nil}

  defp clear_fields_of_other_roles(party, role) do
    Enum.reduce(@role_fields, party, fn {field, roles}, party ->
      if role in roles, do: party, else: Map.put(party, field, nil)
    end)
  end

  defp bind_counterparty(%{counterparty_id: nil} = party, opts) do
    case matching_query(party) do
      nil ->
        {:ok, party}

      query ->
        case Counterparty.list(%{status: :all}, Keyword.put(opts, :query, query)) do
          {:ok, [counterparty]} -> {:ok, %{party | counterparty_id: counterparty.id}}
          {:ok, _none_or_ambiguous} -> {:ok, party}
          {:error, error} -> {:error, error}
        end
    end
  end

  defp bind_counterparty(%{counterparty_id: id, index: index} = party, opts) do
    case Counterparty.get(id, Keyword.put(opts, :not_found_error?, false)) do
      {:ok, %Counterparty{} = counterparty} ->
        {:ok, %{party | counterparty_id: Counterparty.current_id(counterparty)}}

      {:ok, nil} ->
        {:error,
         InvalidAttribute.exception(
           field: :counterparty_id,
           path: [:third_parties, index],
           message: gettext_noop("Counterparty must belong to the current organization.")
         )}

      {:error, error} ->
        {:error, error}
    end
  end

  defp matching_query(%{internal_id: internal_id}) when is_binary(internal_id),
    do: Ash.Query.filter(Counterparty, internal_id == ^internal_id)

  defp matching_query(%{tax_id: tax_id, country: country, type: type}) when is_binary(tax_id) and is_binary(country) do
    case IdentifierNormalization.normalize_tax_id(tax_id, country) do
      nil ->
        nil

      normalized ->
        Ash.Query.filter(
          Counterparty,
          normalized_tax_id == ^normalized and country == ^country and type == ^type
        )
    end
  end

  defp matching_query(_party), do: nil
end
