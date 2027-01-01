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
    * `:net_value` — the stated net, else the stated gross less its VAT, else quantity × unit_price − discount rounded to the grosz
    * `:vat_value` — the stated VAT, else the gross less the net, else the VAT of that net
    * `:gross_value` — the stated gross, else net_value + vat_value

  A line imported from KSeF carries the amounts its document states (`:stated_net_value`,
  `:stated_vat_value`, `:stated_gross_value`, FA(3) P_11, P_11Vat and P_11A), and the three
  amount calculations show those instead of the ones they compute, so the invoice shows what a
  person downloading it from KSeF sees. A stated amount always wins: a line that states only its
  net keeps the VAT of that net at its rate (art. 106e ust. 1 pkt 14), and one that states only
  its gross takes r/(100+r) of it (art. 106e ust. 7–8).

  A computed line's net is in grosz and its VAT is not rounded, so a rate group's VAT is its rate
  times the sum of the line nets, rounded once (art. 106e ust. 1 pkt 14). The invoice's totals
  are the sums of those rounded groups, not of the lines (`totals/1`).

  All are expression-based, SQL-pushable, and work on plain structs via `Ash.load!/3`.
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Validations.ValidateLineDiscount
  alias Firmowid.Invoicing.Validations.ValidateVatRate
  alias Firmowid.Ksef.VatRate
  alias Firmowid.Resource

  require Resource

  @numeric_rates List.flatten(VatRate.taxed_groups())

  postgres do
    table "sales_invoice_items"
    repo Firmowid.Repo

    references do
      reference :sales_invoice, match_tenant?: true, on_delete: :delete
    end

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
        :currency_rate,
        :stated_net_value,
        :stated_vat_value,
        :stated_gross_value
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

      # An edited line computes its amounts again: the ones the imported document stated no
      # longer hold.
      change set_attribute(:stated_net_value, nil)
      change set_attribute(:stated_vat_value, nil)
      change set_attribute(:stated_gross_value, nil)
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

  @doc """
  The net, VAT and gross each line shows, from the amounts its document states or, failing those,
  from its price.

  They are the resource's own calculations, so a reader that groups lines by them, such as the
  KSeF import, agrees with the totals the invoice stores. Takes the attributes of unsaved lines.
  """
  @spec amounts([map()]) :: [
          %{net_value: Decimal.t(), vat_value: Decimal.t(), gross_value: Decimal.t()}
        ]
  def amounts(lines) do
    lines
    |> Enum.map(&struct(__MODULE__, &1))
    |> Ash.load!([:net_value, :vat_value, :gross_value],
      actor: %Firmowid.SystemActor{org_id: nil, role: :sales_invoice_processor}
    )
    |> Enum.map(&Map.take(&1, [:net_value, :vat_value, :gross_value]))
  end

  @doc """
  The net, VAT and gross totals of a document with these lines, whose amounts are loaded.

  The same rule as `SalesInvoice`'s `:net_value`, `:vat_value` and `:gross_value`, for a document
  that is not saved: each taxed rate group's VAT and gross are rounded to the grosz, as the
  document states the groups (FA(3) P_13_x and P_14_x), the totals are the sums of the groups
  (P_15), and the net is what the gross leaves after the VAT.
  """
  @spec totals([map()]) :: %{
          net_value: Decimal.t(),
          vat_value: Decimal.t(),
          gross_value: Decimal.t()
        }
  def totals(items) do
    taxed = List.flatten(VatRate.taxed_groups())
    untaxed = Enum.reject(items, &(&1.vat_rate in taxed))

    groups =
      Enum.map(VatRate.taxed_groups(), fn rates -> Enum.filter(items, &(&1.vat_rate in rates)) end)

    vat = Decimal.add(sum(untaxed, :vat_value), rounded(groups, :vat_value))
    gross = Decimal.add(sum(untaxed, :gross_value), rounded(groups, :gross_value))

    %{net_value: Decimal.sub(gross, vat), vat_value: vat, gross_value: gross}
  end

  # The sum of the groups' amounts, each group's rounded to the grosz.
  defp rounded(groups, field) do
    groups
    |> Enum.map(&Decimal.round(sum(&1, field), 2))
    |> Enum.reduce(Decimal.new(0), &Decimal.add/2)
  end

  defp sum(items, field), do: Enum.reduce(items, Decimal.new(0), &Decimal.add(Map.fetch!(&1, field), &2))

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

    # The amounts the document states for the line (FA(3) P_11, P_11Vat and P_11A). An imported
    # invoice sets them; the calculations below show them instead of the ones they compute.
    attribute :stated_net_value, :decimal, public?: true
    attribute :stated_vat_value, :decimal, public?: true
    attribute :stated_gross_value, :decimal, public?: true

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
    # A numeric rate's KSeF code is its percentage; every other one (zw, oo, np I, np II, 0 KR,
    # 0 WDT, 0 EX) carries no VAT.
    # NOTE: kept as inline expr (not a shared module) because dependent calculations
    # (vat_value, gross_value) require it to be inlined for in-memory Ash.load!/3
    # on plain structs. A module-based expression/2 callback resolves correctly in SQL
    # but breaks the single-pass dependency chain for in-memory evaluation.
    # This mapping is duplicated in WizardState.Item — keep both in sync.
    calculate :vat_rate_numeric,
              :decimal,
              expr(if vat_rate in ^@numeric_rates, do: type(vat_rate, :decimal) * 0.01, else: 0)

    # The net of a line that states no gross.
    calculate :stated_or_priced_net_value,
              :decimal,
              expr(
                if is_nil(stated_net_value) do
                  round(quantity * unit_price - if(is_nil(discount), do: 0, else: discount), 2)
                else
                  stated_net_value
                end
              )

    calculate :net_value,
              :decimal,
              expr(
                if is_nil(stated_net_value) and not is_nil(stated_gross_value) do
                  stated_gross_value - vat_value
                else
                  stated_or_priced_net_value
                end
              )

    calculate :vat_value,
              :decimal,
              expr(
                cond do
                  not is_nil(stated_vat_value) ->
                    stated_vat_value

                  is_nil(stated_gross_value) ->
                    stated_or_priced_net_value * vat_rate_numeric

                  not is_nil(stated_net_value) ->
                    stated_gross_value - stated_net_value

                  true ->
                    stated_gross_value * vat_rate_numeric / (1 + vat_rate_numeric)
                end
              )

    # Every invoice total sums this for each VAT rate, so it repeats of the rules above only what a
    # line without a stated gross needs instead of adding `net_value` and `vat_value`.
    calculate :gross_value,
              :decimal,
              expr(
                if is_nil(stated_gross_value) do
                  stated_or_priced_net_value +
                    if(is_nil(stated_vat_value),
                      do: stated_or_priced_net_value * vat_rate_numeric,
                      else: stated_vat_value
                    )
                else
                  stated_gross_value
                end
              )
  end
end
