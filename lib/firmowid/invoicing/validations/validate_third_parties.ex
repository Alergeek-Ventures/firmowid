defmodule Firmowid.Invoicing.Validations.ValidateThirdParties do
  @moduledoc """
  Checks the third parties given to an invoice (FA(3) `Podmiot3`) against the schema's limits and
  what a party needs to receive the invoice.

  At most 100 parties, each with a role the invoice may name and a name. The other role needs a
  description of at most 256 characters. An additional buyer's share is a percentage above 0 with
  at most 6 decimal places, and the shares add up to less than 100, the rest being the buyer's. A
  local government unit or a VAT group member needs its NIP or internal ID (IDWew), without which
  KSeF would not give it the invoice. A tax ID must fit its country like the buyer's, an internal
  ID is a valid NIP, a dash and five digits, a party e-mailed the invoice needs an address, and the
  contact data fits FA(3): a valid e-mail address and a phone of at most 16 characters.

  An invoice names only the roles on the buyer's side (`ThirdPartyRole.issuable/0`), so never a
  factor. A correction (`correction?: true`) may also state the parties of the invoice it corrects
  unchanged without these checks, such as the factor or a seller-side role of an imported invoice,
  which it cannot change.

  Runs after `Changes.PrepareThirdParties`, on its attribute maps.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias Ash.Error.Changes.InvalidAttribute
  alias Firmowid.Core.Nip
  alias Firmowid.Invoicing.Changes.PrepareThirdParties
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.EuVatNumber
  alias Firmowid.Invoicing.TaxId
  alias Firmowid.Invoicing.ThirdPartyRole
  alias Firmowid.Invoicing.Types.ThirdPartyInput
  alias Firmowid.Invoicing.Validations.ValidateEuVatNumber
  alias Firmowid.Invoicing.Validations.ValidateSellerAccountForTransfer

  @max_parties 100
  @email_regex ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/

  @doc "Returns an error on each invalid party field and on the list as a whole."
  @spec validate(Ash.Changeset.t(), keyword(), Ash.Resource.Validation.Context.t()) ::
          :ok | {:error, [Exception.t()]}
  @impl true
  def validate(changeset, opts, _context) do
    case Ash.Changeset.fetch_argument(changeset, :third_parties) do
      {:ok, parties} when is_list(parties) ->
        kept = kept_parties(changeset, opts)

        party_errors =
          parties
          |> Enum.reject(&(kept_form(&1) in kept))
          |> Enum.flat_map(&party_errors/1)

        case party_errors ++ list_errors(parties) do
          [] -> :ok
          errors -> {:error, errors}
        end

      _unchanged ->
        :ok
    end
  end

  @doc """
  What is wrong with the parties as entered, before an invoice is made of them: each party's
  position in the list (nil for the list as a whole), the field, the untranslated message and
  the vars it names.
  The wizard shows them next to the party while it is still a draft.
  """
  @spec errors([struct() | map()]) :: [
          %{index: non_neg_integer() | nil, field: atom(), message: String.t(), vars: keyword()}
        ]
  def errors(parties) do
    prepared =
      parties
      |> Enum.with_index()
      |> Enum.map(fn {party, index} ->
        party |> PrepareThirdParties.attributes() |> Map.put(:index, index)
      end)

    for error <- Enum.flat_map(prepared, &party_errors/1) ++ list_errors(prepared) do
      %{
        index: List.last(Map.get(error, :path) || []),
        field: error.field,
        message: error.message,
        vars: error.vars
      }
    end
  end

  # A correction may state a party of the invoice it corrects unchanged, also one an imported
  # invoice states in a way Firmowid would not issue.
  defp kept_parties(changeset, opts) do
    case {opts[:correction?], changeset.context[:invoice_reference]} do
      {true, %{third_parties: parties}} when is_list(parties) ->
        Enum.map(parties, &(&1 |> PrepareThirdParties.attributes() |> kept_form()))

      _no_correction ->
        []
    end
  end

  # Everything the party states; the counterparty it is bound to may differ.
  defp kept_form(party) do
    party
    |> Map.drop([:id, :index, :counterparty_id])
    |> Map.update(:share, nil, fn
      %Decimal{} = share -> Decimal.normalize(share)
      share -> share
    end)
  end

  defp party_errors(party) do
    Enum.reject(
      [
        role_error(party),
        description_error(party),
        share_error(party),
        name_error(party),
        tax_id_error(party),
        internal_id_error(party),
        identifier_error(party),
        country_error(party, :country),
        country_error(party, :mail_country),
        email_error(party),
        email_format_error(party),
        phone_error(party),
        account_error(party)
      ],
      &is_nil/1
    )
  end

  defp role_error(%{role: role} = party) do
    if role not in ThirdPartyRole.issuable() do
      error(party, :role, gettext_noop("Choose one of the roles the invoice offers."))
    end
  end

  defp description_error(%{role: :other, role_description: description} = party) do
    if is_nil(description) or String.length(description) > 256,
      do:
        error(
          party,
          :role_description,
          gettext_noop("Describe the role in at most 256 characters.")
        )
  end

  defp description_error(_party), do: nil

  defp share_error(%{share: nil}), do: nil

  defp share_error(%{share: share} = party) do
    if !valid_share?(share) do
      error(
        party,
        :share,
        gettext_noop("Enter a share above 0 and below 100 percent with at most 6 decimal places.")
      )
    end
  end

  defp valid_share?(share) do
    case Decimal.cast(share) do
      {:ok, share} ->
        Decimal.gt?(share, 0) and Decimal.lt?(share, 100) and
          Decimal.scale(Decimal.normalize(share)) <= 6

      :error ->
        false
    end
  end

  defp name_error(%{type: :company, full_name: name}) when is_binary(name), do: nil

  defp name_error(%{type: :individual, given_name: given, surname: surname}) when is_binary(given) and is_binary(surname),
    do: nil

  defp name_error(party), do: error(party, :full_name, gettext_noop("Enter the party's name."))

  defp tax_id_error(%{tax_id: nil}), do: nil

  defp tax_id_error(%{tax_id: tax_id, country: country, type: type} = party) do
    case CountryCodes.tax_id_type(country, nil, type) do
      # KSeF names a person in Poland without a tax ID; a sole trader with a NIP is a company.
      :no_id ->
        error(
          party,
          :tax_id,
          gettext_noop("Enter a Polish sole trader as a company to state the NIP.")
        )

      :nip ->
        if !Nip.valid?(tax_id),
          do: error(party, :tax_id, gettext_noop("must be a valid NIP number"))

      :eu_vat ->
        eu_vat_error(party)

      _other ->
        if String.length(tax_id) > 50,
          do: error(party, :tax_id, gettext_noop("must be at most 50 characters"))
    end
  end

  # The number in its country's structure, as the buyer's is checked: every EU country but
  # Poland has one in `EuVatNumber`.
  defp eu_vat_error(%{tax_id: tax_id, country: country} = party) do
    case EuVatNumber.check(country, tax_id) do
      {:error, rule, _suggestions} ->
        {message, vars} = ValidateEuVatNumber.rejection(rule, country)
        error(party, :tax_id, message, vars)

      _valid ->
        nil
    end
  end

  defp internal_id_error(%{internal_id: nil}), do: nil

  defp internal_id_error(%{internal_id: internal_id} = party) do
    if !TaxId.valid_internal_id?(internal_id) do
      error(
        party,
        :internal_id,
        gettext_noop("Enter the internal ID as the NIP, a dash and five digits, e.g. 1234563218-00001.")
      )
    end
  end

  defp identifier_error(%{role: role} = party) do
    if ThirdPartyRole.requires_identifier?(role) and not ThirdPartyInput.ksef_access?(party) do
      error(
        party,
        :tax_id,
        gettext_noop(
          "A local government unit or a VAT group member needs its NIP or internal ID to receive the invoice in KSeF. If it has neither, choose the role \"Buyer's branch\"."
        )
      )
    end
  end

  defp country_error(party, field) do
    case Map.fetch!(party, field) do
      nil ->
        nil

      country ->
        if !CountryCodes.valid_country?(country),
          do: error(party, field, gettext_noop("must be a valid ISO country code"))
    end
  end

  defp email_error(%{send_email: true, email: email} = party) do
    if !(is_binary(email) and Regex.match?(@email_regex, email)) do
      error(
        party,
        :email,
        gettext_noop("Enter an e-mail address to send the invoice to this party.")
      )
    end
  end

  defp email_error(_party), do: nil

  # The limits of FA(3) `DaneKontaktowe`, which states the address and phone of every party.
  defp email_format_error(%{email: email} = party) when is_binary(email) do
    if !Regex.match?(@email_regex, email) or String.length(email) > 255,
      do: error(party, :email, gettext_noop("Enter a valid e-mail address."))
  end

  defp email_format_error(_party), do: nil

  defp phone_error(%{phone: phone} = party) when is_binary(phone) do
    if String.length(phone) > 16,
      do: error(party, :phone, gettext_noop("Enter a phone number of at most 16 characters."))
  end

  defp phone_error(_party), do: nil

  defp account_error(%{account_number: nil}), do: nil

  defp account_error(%{account_number: account_number} = party) do
    if String.length(ValidateSellerAccountForTransfer.compact(account_number)) not in 10..34,
      do:
        error(
          party,
          :account_number,
          gettext_noop("The account number must be between 10 and 34 characters")
        )
  end

  defp list_errors(parties) do
    shares =
      for %{role: :co_buyer, share: share} <- parties,
          {:ok, share} <- [Decimal.cast(share)],
          do: share

    Enum.reject(
      [
        if(length(parties) > @max_parties,
          do: list_error(gettext_noop("An invoice can have at most 100 third parties."))
        ),
        if(shares |> Enum.reduce(Decimal.new(0), &Decimal.add/2) |> Decimal.compare(100) != :lt,
          do: list_error(gettext_noop("The additional buyers' shares must add up to less than 100 percent."))
        )
      ],
      &is_nil/1
    )
  end

  defp error(party, field, message, vars \\ []) do
    InvalidAttribute.exception(
      field: field,
      path: [:third_parties, party.index],
      message: message,
      vars: vars
    )
  end

  defp list_error(message), do: InvalidArgument.exception(field: :third_parties, message: message)
end
