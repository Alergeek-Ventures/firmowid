defmodule Firmowid.Invoicing.SalesInvoice.Preview do
  @moduledoc "Assembles an unsaved document from its validated invoice changeset using resource calculations."

  import Firmowid.Invoicing.SalesInvoice, only: [is_correction_kind: 1]

  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.SalesInvoiceSettlementEntry
  alias Firmowid.Invoicing.SalesInvoiceThirdParty
  alias Firmowid.Invoicing.Types.ThirdPartyInput

  @totals [:net_value, :vat_value, :gross_value]

  # What the correction's preview needs of the invoice it corrects: the amounts of the items it
  # replaces and the buyer whose details changed (the rule is the KSeF one, Podmiot2K).
  @reference_fields [
    :id,
    :invoice_number,
    :ksef_number,
    :amount,
    :buyer_type,
    :buyer_id,
    :buyer_pesel,
    :buyer_full_name,
    :buyer_given_name,
    :buyer_surname,
    :buyer_display_name,
    :buyer_address,
    :buyer_country,
    :buyer_address_country,
    :buyer_other_tax_id
  ]
  @invoice_calculations [
    :amount,
    :amount_due,
    :buyer_id_type,
    :buyer_display_name_label,
    :is_draft,
    :is_confirmed,
    :is_paid_on_issue,
    :payment_date
  ]
  @review_fields [
    :invoice_type,
    :ksef_invoice_kind,
    :invoice_number,
    :issue_date,
    :sale_date,
    :due_date,
    :paid_on,
    :currency,
    :payment_method,
    :payment_description,
    :split_payment,
    :should_send_emails,
    :counterparty_id,
    :seller_nip,
    :seller_vat_prefix,
    :seller_display_name,
    :seller_address,
    :seller_account_number,
    :seller_account_swift,
    :seller_account_own_bank,
    :seller_account_bank_name,
    :seller_account_description,
    :buyer_type,
    :buyer_id,
    :buyer_full_name,
    :buyer_given_name,
    :buyer_surname,
    :buyer_pesel,
    :buyer_display_name,
    :buyer_address,
    :buyer_country,
    :buyer_address_country,
    :buyer_other_tax_id,
    :is_reverse_charge,
    :is_cash_account,
    :vat_exemption_type,
    :vat_exemption_basis,
    :invoice_note,
    :internal_note,
    :correction_reason
  ]

  @doc "Projects the reviewed document and delivery choice for confirmation and finalization."
  @spec review_snapshot(struct()) :: map()
  def review_snapshot(invoice) do
    invoice
    |> Map.take(@review_fields)
    |> Map.put(:items, items_snapshot(invoice))
    |> Map.put(:settlement_entries, settlement_snapshot(invoice))
    |> Map.put(:third_parties, third_parties_snapshot(invoice))
    |> Map.put(:reference_invoice, reference_snapshot(invoice.reference_invoice))
  end

  @doc "Materializes prepared attributes and items without executing persistence or submission hooks."
  @spec from_changeset(Ash.Changeset.t(), keyword()) :: {:ok, struct()} | {:error, term()}
  def from_changeset(changeset, opts) do
    with {:ok, invoice} <- apply_attributes(changeset),
         {:ok, reference} <- reference(changeset, invoice, opts),
         {:ok, items} <- items(changeset, invoice, opts) do
      totals =
        Map.new(@totals, fn field ->
          {field, Enum.reduce(items, Decimal.new(0), &Decimal.add(Map.fetch!(&1, field), &2))}
        end)

      entries = settlement_entries(changeset, invoice)

      invoice =
        invoice
        |> Map.merge(totals)
        |> Map.put(:settlement_entries, entries)
        |> Map.put(:third_parties, third_parties(changeset, invoice))
        |> Map.put(:settlement_charges, settlement_sum(entries, :charge))
        |> Map.put(:settlement_deductions, settlement_sum(entries, :deduction))
        |> Map.put(:organization_id, opts[:tenant])
        |> Map.put(:sales_invoice_items, items)
        |> Map.put(:reference_invoice, reference)
        |> Map.put(:corrected_invoice, corrected_invoice(changeset, invoice))

      # Edited records can carry stale calculations. Keep the assembled relation
      # totals, but let Ash recalculate document fields from the prepared values.
      @invoice_calculations
      |> Enum.reduce(invoice, &Ash.Resource.unload(&2, &1))
      |> Ash.load(@invoice_calculations, Keyword.put(opts, :reuse_values?, true))
    end
  end

  defp reference_snapshot(nil), do: nil
  defp reference_snapshot(%Ash.NotLoaded{}), do: nil

  defp reference_snapshot(invoice) when is_map(invoice) do
    invoice
    |> Map.take(@reference_fields)
    |> Map.put(:sales_invoice_items, items_snapshot(invoice))
  end

  defp items_snapshot(invoice) do
    Enum.map(
      invoice.sales_invoice_items,
      &Map.take(&1, [
        :index,
        :name,
        :quantity,
        :unit,
        :unit_price,
        :discount,
        :vat_rate,
        :gtu,
        :annex_15
      ])
    )
  end

  # Decimals compare by value: a saved 50.00 is the reviewed 50.
  defp settlement_snapshot(invoice) do
    Enum.map(invoice.settlement_entries, fn entry ->
      entry
      |> Map.take([:index, :kind, :amount, :reason])
      |> Map.update!(:amount, &Decimal.normalize/1)
    end)
  end

  defp third_parties_snapshot(invoice) do
    Enum.map(invoice.third_parties, fn party ->
      party
      |> Map.take([:index | ThirdPartyInput.fields()])
      |> Map.update!(:share, &(&1 && Decimal.normalize(&1)))
    end)
  end

  # Given parties are already prepared by `Changes.PrepareThirdParties`. Without them a draft keeps
  # its saved parties, and a new invoice has none.
  defp third_parties(changeset, invoice) do
    case Ash.Changeset.fetch_argument(changeset, :third_parties) do
      {:ok, parties} when is_list(parties) ->
        Enum.map(parties, &struct(SalesInvoiceThirdParty, Map.delete(&1, :id)))

      _unchanged ->
        case invoice.third_parties do
          parties when is_list(parties) -> parties
          %Ash.NotLoaded{} -> []
        end
    end
  end

  # Given entries are already prepared by `Changes.PrepareSettlementEntries`. Without them a
  # draft keeps its saved entries, and a new invoice or a correction has none.
  defp settlement_entries(changeset, invoice) do
    case Ash.Changeset.fetch_argument(changeset, :settlement_entries) do
      {:ok, entries} when is_list(entries) ->
        Enum.map(entries, fn entry ->
          struct(SalesInvoiceSettlementEntry,
            index: entry.index,
            kind: entry.kind |> to_string() |> String.to_existing_atom(),
            amount: Decimal.new(to_string(entry.amount)),
            reason: entry.reason |> to_string() |> String.trim()
          )
        end)

      _unchanged ->
        case invoice.settlement_entries do
          entries when is_list(entries) -> entries
          %Ash.NotLoaded{} -> []
        end
    end
  end

  defp settlement_sum(entries, kind) do
    entries
    |> Enum.filter(&(&1.kind == kind))
    |> Enum.reduce(Decimal.new(0), &Decimal.add(&1.amount, &2))
  end

  defp items(changeset, invoice, opts) do
    items =
      Ash.Changeset.get_argument(changeset, :sales_invoice_items) || invoice.sales_invoice_items

    items
    |> Enum.reduce_while({:ok, []}, fn attrs, {:ok, items} ->
      attrs =
        Map.take(attrs, [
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
        ])

      changeset =
        attrs
        |> SalesInvoiceItem.changeset_to_create(opts)
        |> Ash.Changeset.force_change_attribute(:organization_id, opts[:tenant])
        |> Ash.Changeset.force_change_attribute(:sales_invoice_id, invoice.id)

      with {:ok, item} <- apply_attributes(changeset),
           {:ok, item} <- item_totals(item, opts) do
        {:cont, {:ok, [item | items]}}
      else
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
    |> case do
      {:ok, items} -> {:ok, Enum.reverse(items)}
      {:error, error} -> {:error, error}
    end
  end

  defp item_totals(item, opts) do
    refs =
      Map.take(item, [
        :quantity,
        :unit_price,
        :discount,
        :vat_rate,
        :stated_net_value,
        :stated_vat_value,
        :stated_gross_value
      ])

    Enum.reduce_while(@totals, {:ok, item}, fn field, {:ok, item} ->
      case Ash.calculate(SalesInvoiceItem, field, Keyword.put(opts, :refs, refs)) do
        {:ok, value} -> {:cont, {:ok, Map.put(item, field, value)}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp reference(changeset, %{ksef_invoice_kind: kind} = invoice, opts) when is_correction_kind(kind) do
    reference = Map.get(changeset.context, :invoice_reference, invoice.reference_invoice)

    Ash.load(reference, [:amount | @totals] ++ [sales_invoice_items: @totals], opts)
  end

  defp reference(_changeset, _invoice, _opts), do: {:ok, nil}

  defp corrected_invoice(changeset, %{ksef_invoice_kind: kind} = invoice) when is_correction_kind(kind),
    do: Map.get(changeset.context, :corrected_invoice, invoice.corrected_invoice)

  defp corrected_invoice(_changeset, _invoice), do: nil

  defp apply_attributes(changeset) do
    case Ash.Changeset.apply_attributes(changeset) do
      {:ok, record} -> {:ok, record}
      {:error, changeset} -> {:error, Ash.Error.to_error_class(changeset.errors)}
    end
  end
end
