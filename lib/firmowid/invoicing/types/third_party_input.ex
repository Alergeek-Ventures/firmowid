defmodule Firmowid.Invoicing.Types.ThirdPartyInput do
  @moduledoc """
  One third party entered for an invoice (FA(3) `Podmiot3`), before the invoice saves it as a
  `Firmowid.Invoicing.SalesInvoiceThirdParty`.

  Embedded, so the browser wizard keeps the parties on its state and nested forms validate each row.
  The invoice validates them together (`Firmowid.Invoicing.Validations.ValidateThirdParties`).
  """
  use Ash.Resource, data_layer: :embedded

  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.ThirdPartyRole

  @fields [
    :role,
    :role_description,
    :share,
    :counterparty_id,
    :type,
    :tax_id,
    :internal_id,
    :country,
    :full_name,
    :given_name,
    :surname,
    :address,
    :mail_address,
    :mail_country,
    :email,
    :phone,
    :customer_number,
    :send_email,
    :account_number,
    :account_swift,
    :bank_name
  ]

  @emailed_roles [:recipient, :payer, :local_government_unit, :vat_group_member]

  @doc "The fields a party is entered with."
  @spec fields() :: [atom()]
  def fields, do: @fields

  @doc """
  Whether a party is e-mailed the invoice when nobody chose: a recipient, payer, local government
  unit or VAT group member with an address.
  """
  @spec send_email_by_default?(atom(), String.t() | nil) :: boolean()
  def send_email_by_default?(role, email), do: role in @emailed_roles and is_binary(email) and email != ""

  @doc """
  Whether KSeF gives the party the invoice: it has an internal ID (IDWew) or a Polish NIP. A party
  without either is only named on the invoice.
  """
  @spec ksef_access?(map()) :: boolean()
  def ksef_access?(%{internal_id: internal_id}) when is_binary(internal_id) and internal_id != "", do: true

  def ksef_access?(%{tax_id: tax_id, country: country, type: type}) when is_binary(tax_id) and tax_id != "",
    do: CountryCodes.tax_id_type(country, nil, type) == :nip

  def ksef_access?(_party), do: false

  @doc "A party with a counterparty's data, in the role and with the other fields given."
  @spec from_counterparty(Firmowid.Invoicing.Counterparty.t(), map()) :: t()
  def from_counterparty(counterparty, attrs) do
    struct(
      __MODULE__,
      Map.merge(
        %{
          counterparty_id: counterparty.id,
          type: counterparty.type,
          tax_id: counterparty.tax_id,
          internal_id: counterparty.internal_id,
          country: counterparty.country,
          full_name: counterparty.full_name,
          given_name: counterparty.given_name,
          surname: counterparty.surname,
          address: counterparty.address,
          mail_address: if(counterparty.is_different_mail_address, do: counterparty.mail_address),
          mail_country: if(counterparty.is_different_mail_address, do: counterparty.mail_country),
          email: counterparty.email,
          phone: counterparty.phone,
          send_email: send_email_by_default?(attrs.role, counterparty.email)
        },
        attrs
      )
    )
  end

  actions do
    defaults [:read, :destroy, create: @fields, update: @fields]
  end

  attributes do
    attribute :role, ThirdPartyRole, allow_nil?: false, public?: true

    attribute :role_description, :string,
      public?: true,
      constraints: [max_length: 256],
      description: "What the party does, for the other role only (FA(3) OpisRoli)."

    attribute :share, :decimal,
      public?: true,
      description:
        "An additional buyer's share in percent (FA(3) Udzial), for the additional buyer role only. The rest " <>
          "belongs to the buyer; without shares all buyers have equal parts."

    attribute :counterparty_id, :uuid_v7,
      public?: true,
      description: "The organization's counterparty the party is, when it is one."

    attribute :type, :atom,
      public?: true,
      constraints: [one_of: [:company, :individual]],
      default: :company

    attribute :tax_id, :string,
      public?: true,
      description: "NIP for a Polish party, EU VAT number or another country's tax ID."

    attribute :internal_id, :string,
      public?: true,
      description:
        "Internal ID of a unit within a Polish company or municipality (FA(3) IDWew): its NIP, a dash and " <>
          "five digits, e.g. 1234563218-00001. Sent instead of the NIP when given."

    attribute :country, :string,
      public?: true,
      description: "ISO 3166-1 alpha-2 code of the tax ID and address."

    attribute :full_name, :string, public?: true, description: "A company's name."
    attribute :given_name, :string, public?: true, description: "An individual's given name."
    attribute :surname, :string, public?: true, description: "An individual's surname."
    attribute :address, :string, public?: true

    attribute :mail_address, :string,
      public?: true,
      description: "Correspondence address, when it differs."

    attribute :mail_country, :string, public?: true
    attribute :email, :string, public?: true
    attribute :phone, :string, public?: true

    attribute :customer_number, :string,
      public?: true,
      constraints: [max_length: 256],
      description: "The party's customer number at the seller (FA(3) NrKlienta)."

    attribute :send_email, :boolean,
      public?: true,
      description:
        "E-mail the invoice and its reminders to the party too. Null means yes for a recipient, payer, local " <>
          "government unit or VAT group member with an e-mail address."

    attribute :account_number, :string,
      public?: true,
      description:
        "The factor's bank account (FA(3) RachunekBankowyFaktora), for the factor only, so only on an imported " <>
          "invoice and its corrections."

    attribute :account_swift, :string, public?: true
    attribute :bank_name, :string, public?: true, constraints: [max_length: 256]
  end
end
