defmodule Firmowid.Invoicing.Services.SalesInvoiceCopy do
  @moduledoc """
  The data a new invoice takes from an existing one, the same for the browser wizard ("issue a
  similar one") and for a draft copied by the assistant.

  Dates, the number and the payment are never copied.
  """
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias Firmowid.Core
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.MarginScheme
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.ThirdPartyRole
  alias Firmowid.Invoicing.Types.ThirdPartyInput
  alias Firmowid.Invoicing.VatExemption
  alias Firmowid.Ksef.VatRate
  alias Firmowid.Scope

  @load [
    :corrected_invoice,
    :counterparty,
    :sales_invoice_items,
    :settlement_entries,
    :third_parties
  ]

  @buyer_fields [
    :counterparty_id,
    :buyer_type,
    :buyer_id,
    :buyer_full_name,
    :buyer_given_name,
    :buyer_surname,
    :buyer_pesel,
    :buyer_display_name,
    :buyer_country,
    :buyer_other_tax_id,
    :buyer_email,
    :buyer_phone,
    :buyer_description
  ]

  @document_fields [
    :invoice_type,
    :is_reverse_charge,
    :currency,
    :payment_method,
    :internal_note
  ]

  @item_fields [:index, :name, :quantity, :unit, :unit_price, :discount, :vat_rate]

  @type address_choice :: %{
          counterparty: String.t(),
          counterparty_country: String.t() | nil,
          invoice: String.t(),
          invoice_country: String.t() | nil
        }

  @doc """
  The state of the invoice a copy starts from, loaded for `fields/2` and `buyer_address_choice/1`:
  the current one, so after its corrections. A cancelled invoice is copied as it was before the
  cancellation. An invoice under the margin scheme has no copy: Firmowid issues none, and a copy would
  charge VAT on its gross prices.
  """
  @spec source(String.t(), Scope.t()) :: {:ok, SalesInvoice.t()} | {:error, term()}
  def source(invoice_id, scope) do
    with {:ok, invoice} <-
           SalesInvoice.by_id(invoice_id,
             load: [:effective_snapshot],
             scope: scope,
             not_found_error?: true
           ),
         {:ok, current} <- copied(invoice.effective_snapshot, scope),
         {:ok, source} <- before_cancellation(current, scope) do
      without_margin_scheme(source)
    end
  end

  defp without_margin_scheme(invoice) do
    if MarginScheme.applies?(invoice) do
      {:error,
       InvalidArgument.exception(
         field: :invoice_id,
         message:
           gettext_noop("Firmowid does not issue invoices under the VAT margin scheme, so this one cannot be copied.")
       )}
    else
      {:ok, invoice}
    end
  end

  @doc "The complete input of a draft copied from the invoice's `source/2`, with the dates of the new sale."
  @spec draft_input(String.t(), %{sale_date: Date.t(), due_date: Date.t() | nil}, Scope.t()) ::
          {:ok, map()} | {:error, term()}
  def draft_input(invoice_id, dates, scope) do
    with {:ok, source} <- source(invoice_id, scope),
         {:ok, organization} <- Core.get_organization(scope.tenant, scope: scope) do
      {:ok, source |> fields(organization) |> Map.merge(dates)}
    end
  end

  defp copied(invoice, scope),
    do: SalesInvoice.by_id(invoice.id, load: [:reference_invoice | @load], scope: scope, not_found_error?: true)

  @doc """
  Whether a correction removed the item. It keeps such an item with a zero quantity, which no draft
  may have, and the correction that cancels the invoice keeps every item so.
  """
  @spec removed?(SalesInvoiceItem.t()) :: boolean()
  def removed?(item), do: Decimal.equal?(item.quantity, 0)

  defp before_cancellation(%{reference_invoice: %SalesInvoice{} = previous} = current, scope) do
    if Enum.all?(current.sales_invoice_items, &removed?/1) do
      with {:ok, previous} <- copied(previous, scope), do: before_cancellation(previous, scope)
    else
      {:ok, current}
    end
  end

  defp before_cancellation(current, _scope), do: {:ok, current}

  @doc """
  The copied fields, items, settlement entries and third parties of an invoice from `source/2`,
  without the items a correction removed.

  The seller's account is left out: the new invoice takes the default one for its currency.
  """
  @spec fields(SalesInvoice.t(), Core.Organization.t()) :: map()
  def fields(invoice, organization) do
    {vat_exemption_type, vat_exemption_basis, zw_rate} = exemption(invoice, organization)

    {buyer_address, buyer_address_country} =
      case buyer_address_choice(invoice) do
        nil -> {invoice.buyer_address, invoice.buyer_address_country}
        choice -> {choice.counterparty, choice.counterparty_country}
      end

    invoice
    |> Map.take(@buyer_fields ++ @document_fields)
    |> Map.merge(%{
      buyer_address: buyer_address,
      buyer_address_country: buyer_address_country,
      # A copy keeps an advance invoice an advance; any other kind, a correction too, becomes a VAT
      # invoice. Its payment, if it was paid on issue, is not copied.
      ksef_invoice_kind: if(invoice.ksef_invoice_kind == :advance, do: :advance, else: :vat),
      vat_exemption_type: vat_exemption_type,
      vat_exemption_basis: vat_exemption_basis,
      invoice_note: invoice_note(invoice),
      settlement_entries: Enum.map(invoice.settlement_entries, &Map.take(&1, [:kind, :amount, :reason])),
      # Only the roles an invoice is issued with: the factor and the seller-side roles of an
      # imported invoice are not offered.
      third_parties:
        for party <- invoice.third_parties, party.role in ThirdPartyRole.issuable() do
          Map.take(party, ThirdPartyInput.fields())
        end,
      sales_invoice_items:
        for item <- invoice.sales_invoice_items, not removed?(item) do
          item
          |> Map.take(@item_fields)
          |> Map.update!(:vat_rate, &if(&1 == "zw", do: zw_rate, else: &1))
        end
    })
  end

  # The note of a correction imported from KSeF, which no session of Firmowid sent, may state the
  # seller's data or the invoice number before it, so a copy takes the note of the corrected invoice.
  defp invoice_note(%{ksef_number: number, ksef_session_reference_number: nil} = invoice) when is_binary(number) do
    if SalesInvoice.correction?(invoice),
      do: invoice.corrected_invoice && invoice.corrected_invoice.invoice_note,
      else: invoice.invoice_note
  end

  defp invoice_note(invoice), do: invoice.invoice_note

  @doc """
  The two addresses to choose from when the counterparty's has changed since the invoice, or nil.
  A copy starts with the counterparty's current one.
  """
  @spec buyer_address_choice(SalesInvoice.t()) :: address_choice() | nil
  def buyer_address_choice(%{counterparty: %Counterparty{address: address}} = invoice) when is_binary(address) do
    current = comparable_address(address)
    copied = comparable_address(invoice.buyer_address)

    if "" not in [current, copied] and current != copied,
      do: %{
        counterparty: address,
        # The counterparty's address is in the country of its tax ID unless it names another.
        counterparty_country: CountryCodes.other_address_country(address, invoice.buyer_country),
        invoice: invoice.buyer_address,
        invoice_country: invoice.buyer_address_country
      }
  end

  def buyer_address_choice(_invoice), do: nil

  # Invoices read from KSeF join the address lines with ", " where a counterparty keeps
  # a line break, so line breaks, commas and spacing do not count as a change.
  defp comparable_address(address) do
    (address || "")
    |> String.split(~r/[\s,]+/u, trim: true)
    |> Enum.join(" ")
  end

  # A seller who has become a VAT payer since the copied invoice leaves its former
  # exemption behind: its "zw" lines start with the buyer's default rate instead.
  defp exemption(invoice, organization) do
    if organization.is_vat_payer and VatExemption.seller_exemption?(invoice.vat_exemption_type) do
      rate =
        VatRate.default_rate(
          invoice.buyer_country,
          invoice.buyer_pesel,
          invoice.buyer_type,
          invoice.buyer_other_tax_id
        )

      {nil, nil, rate}
    else
      {invoice.vat_exemption_type, invoice.vat_exemption_basis, "zw"}
    end
  end
end
