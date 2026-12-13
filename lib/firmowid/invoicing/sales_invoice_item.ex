# credo:disable-for-this-file ExDNA.Credo
# VAT mapping/calculation duplication is intentional to keep Ash expression behavior aligned
# between SQL and in-memory loading; removing it needs shared-calculation architecture changes.
defmodule Firmowid.Invoicing.SalesInvoiceItem do
  @moduledoc """
  Ash resource for sales invoice line items.

  ## Actions

    * `:read` — default read
    * `:create` — create a new item (used by `manage_relationship` on SalesInvoice)
    * `:update` — update an existing item
    * `:destroy` — delete an item

  ## Calculations

    * `:vat_rate_numeric` — converts KSeF string VAT rate to decimal (e.g. "23" → 0.23)
    * `:net_value` — quantity × unit_price − discount
    * `:vat_value` — net_value × vat_rate_numeric
    * `:gross_value` — net_value + vat_value

  All are expression-based, SQL-pushable, and work on plain structs via `Ash.load!/3`.
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Validations.ValidateLineDiscount
  alias Firmowid.Invoicing.Validations.ValidateVatRate
  alias Firmowid.Resource

  require Resource

  postgres do
    table "sales_invoice_items"
    repo Firmowid.Repo

    custom_statements do
      statement :remove_redundant_item_names_trigger do
        up "DROP TRIGGER IF EXISTS sales_invoice_items_update_names ON sales_invoice_items;"

        down "CREATE TRIGGER sales_invoice_items_update_names AFTER INSERT OR DELETE OR UPDATE ON sales_invoice_items FOR EACH ROW EXECUTE FUNCTION update_sales_invoice_item_names();"
      end
    end
  end

  code_interface do
    define :read, action: :read
    define :create, action: :create
    define :update, action: :update
    define :destroy, action: :destroy
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      description "Create a sales invoice line item."
      primary? true

      accept [
        :index,
        :name,
        :quantity,
        :unit,
        :unit_price,
        :discount,
        :vat_rate,
        :gtu,
        :annex_15,
        :currency_rate
      ]

      validate {ValidateLineDiscount, []}
      validate {ValidateVatRate, []}
    end

    update :update do
      description "Update a sales invoice line item."
      primary? true
      require_atomic? false

      accept [
        :index,
        :name,
        :quantity,
        :unit,
        :unit_price,
        :discount,
        :vat_rate,
        :gtu,
        :annex_15,
        :currency_rate
      ]

      validate {ValidateLineDiscount, []}
      validate {ValidateVatRate, []}
    end
  end

  policies do
    policy accessing_from(SalesInvoice, :sales_invoice_items) do
      authorize_if always()
    end
  end

  @doc "Units the invoice form offers; items imported from KSeF may have others."
  @spec units() :: [String.t()]
  def units, do: ["szt.", "godz."]

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :index, :integer, allow_nil?: false, public?: true
    attribute :name, :string, allow_nil?: false, public?: true
    attribute :quantity, :decimal, allow_nil?: false, public?: true
    attribute :unit, :string, allow_nil?: false, public?: true
    attribute :unit_price, :decimal, allow_nil?: false, public?: true
    # Net discount for the whole line (FA(3) P_10), not included in the unit price.
    attribute :discount, :decimal, public?: true
    attribute :vat_rate, :string, public?: true

    # Goods and services group (GTU_01…GTU_13) of the line in KSeF.
    attribute :gtu, :string,
      public?: true,
      constraints: [match: ~r/^GTU_(0[1-9]|1[0-3])$/]

    # Goods or services of annex 15 to the VAT act (KSeF's P_12_Zal_15 marker).
    attribute :annex_15, :boolean, allow_nil?: false, default: false, public?: true

    # PLN for one unit of a foreign-currency invoice's currency, at which the line's VAT converts
    # (FA(3) KursWaluty); `Changes.SetCurrencyRates` sets it. Nil on a PLN invoice.
    attribute :currency_rate, :decimal, public?: true

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :sales_invoice, SalesInvoice do
      allow_nil? false
    end
  end

  calculations do
    # Converts KSeF string VAT rate code to numeric decimal.
    # All non-numeric rates (zw, oo, np I, np II, 0 KR, 0 WDT, 0 EX) → 0.
    # NOTE: kept as inline expr (not a shared module) because dependent calculations
    # (vat_value, gross_value) require it to be inlined for in-memory Ash.load!/3
    # on plain structs. A module-based expression/2 callback resolves correctly in SQL
    # but breaks the single-pass dependency chain for in-memory evaluation.
    # This mapping is duplicated in WizardState.Item — keep both in sync.
    calculate :vat_rate_numeric,
              :decimal,
              expr(
                cond do
                  vat_rate == "23" -> 0.23
                  vat_rate == "22" -> 0.22
                  vat_rate == "8" -> 0.08
                  vat_rate == "7" -> 0.07
                  vat_rate == "5" -> 0.05
                  vat_rate == "4" -> 0.04
                  vat_rate == "3" -> 0.03
                  true -> 0
                end
              )

    calculate :net_value,
              :decimal,
              expr(quantity * unit_price - if(is_nil(discount), do: 0, else: discount))

    calculate :vat_value, :decimal, expr(net_value * vat_rate_numeric)
    calculate :gross_value, :decimal, expr(net_value + vat_value)
  end
end
