defmodule Firmowid.Invoicing.Types.GuestProForma do
  @moduledoc """
  A pro forma of someone without an account: what they state about the seller, the buyer and the
  sale, checked but saved nowhere.

  Only sales between Polish companies: a private buyer's data stays out of AI assistants
  (`FirmowidMcp.Invoicing.Privacy`). `pro_forma/1` turns it into the `ProFormaInvoice` that
  `Firmowid.Invoicing.ProFormaInvoice.Document` renders and an account can save later.
  """
  use Ash.Resource, data_layer: :embedded

  alias Firmowid.Core.Nip
  alias Firmowid.Core.Validations.ValidateIban
  alias Firmowid.Core.Validations.ValidateNip
  alias Firmowid.Currencies.NbpApiClient
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.Types.GuestProFormaItem
  alias Firmowid.LocalDate

  @currencies ["PLN" | NbpApiClient.supported_currencies()]

  # The document reads no organization, but its calculations run in a tenant.
  @no_organization "00000000-0000-0000-0000-000000000000"

  @fields [
    :number,
    :issue_date,
    :due_date,
    :currency,
    :seller_name,
    :seller_nip,
    :seller_address,
    :seller_account_number,
    :seller_is_vat_payer,
    :buyer_name,
    :buyer_nip,
    :buyer_address,
    :note,
    :items
  ]

  actions do
    defaults [:read, :destroy, update: @fields]

    create :create do
      description "Check what the seller stated and normalize the tax IDs and the account number."
      primary? true
      accept @fields

      change fn changeset, _context ->
        changeset
        |> update_text(:seller_nip, &Nip.normalize_digits/1)
        |> update_text(:buyer_nip, &Nip.normalize_digits/1)
        |> update_text(:seller_account_number, &account_number/1)
      end
    end
  end

  validations do
    validate {ValidateNip, field: :seller_nip}
    validate {ValidateNip, field: :buyer_nip}
    validate {ValidateIban, field: :seller_account_number}
    validate attribute_in(:currency, @currencies)
    validate compare(:due_date, greater_than_or_equal_to: :issue_date)

    validate fn changeset, _context ->
      taxed? =
        Enum.any?(Ash.Changeset.get_attribute(changeset, :items) || [], &(&1.vat_rate != "zw"))

      if taxed? and Ash.Changeset.get_attribute(changeset, :seller_is_vat_payer) == false,
        do: {:error, field: :items, message: "must all have the VAT rate zw when the seller is not a VAT payer"},
        else: :ok
    end
  end

  attributes do
    attribute :number, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 64],
      description: "The seller's own number of the pro forma, such as PF 1/12/2026. Suggest one when the user has none."

    attribute :issue_date, :date, allow_nil?: false, public?: true, default: &LocalDate.today/0

    attribute :due_date, :date,
      allow_nil?: false,
      public?: true,
      description: "The payment due date."

    attribute :currency, :string,
      allow_nil?: false,
      public?: true,
      default: "PLN",
      description: "One of: #{Enum.join(@currencies, ", ")}."

    attribute :seller_name, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 256]

    attribute :seller_nip, :string,
      allow_nil?: false,
      public?: true,
      description: "Polish tax ID, 10 digits."

    attribute :seller_address, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 256]

    attribute :seller_account_number, :string,
      allow_nil?: false,
      public?: true,
      description: "The seller's bank account the buyer pays to, as 26 digits or an IBAN."

    attribute :seller_is_vat_payer, :boolean,
      allow_nil?: false,
      public?: true,
      default: true,
      description:
        "False when the seller is exempt from VAT: the document then shows no VAT and every item has the rate zw."

    attribute :buyer_name, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 256]

    attribute :buyer_nip, :string,
      allow_nil?: false,
      public?: true,
      description: "Polish tax ID, 10 digits."

    attribute :buyer_address, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 256]

    attribute :note, :string, public?: true, constraints: [max_length: 500]

    attribute :items, {:array, GuestProFormaItem},
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 20]
  end

  @doc "The unsaved pro forma these data make."
  @spec pro_forma(t()) :: ProFormaInvoice.t()
  def pro_forma(%__MODULE__{} = guest) do
    %ProFormaInvoice{
      organization_id: @no_organization,
      number: guest.number,
      invoice_type: :poland,
      issue_date: guest.issue_date,
      due_date: guest.due_date,
      payment_method: :transfer,
      currency: guest.currency,
      is_reverse_charge: false,
      is_cash_account: false,
      invoice_note: guest.note,
      seller_nip: guest.seller_nip,
      seller_vat_prefix: "PL",
      seller_display_name: guest.seller_name,
      seller_address: guest.seller_address,
      seller_account_number: guest.seller_account_number,
      buyer_type: :company,
      buyer_id: guest.buyer_nip,
      buyer_full_name: guest.buyer_name,
      buyer_address: guest.buyer_address,
      buyer_country: "PL",
      buyer_other_tax_id: false,
      items:
        guest.items
        |> Enum.with_index()
        |> Enum.map(fn {item, index} ->
          item
          |> Map.take([:name, :quantity, :unit, :unit_price, :vat_rate])
          |> Map.put(:index, index)
        end),
      settlement_entries: [],
      third_parties: []
    }
  end

  @doc "The fields the seller states, for keeping them outside the database."
  @spec fields() :: [atom()]
  def fields, do: @fields

  defp update_text(changeset, field, fun) do
    case Ash.Changeset.get_attribute(changeset, field) do
      value when is_binary(value) ->
        Ash.Changeset.force_change_attribute(changeset, field, fun.(value))

      nil ->
        changeset
    end
  end

  defp account_number(value),
    do: value |> String.replace(~r/\s/u, "") |> String.upcase() |> ValidateIban.with_polish_prefix()
end
