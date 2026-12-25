defmodule Firmowid.Invoicing.Services.InvoiceUbl do
  @moduledoc """
  Renders a sales invoice as a UBL 2.1 file that follows EN 16931, the European standard for
  electronic invoices, which accounting programs in other EU countries read.

  Covers the ordinary invoice for a company in another EU country, on which the buyer settles
  the VAT (reverse charge), and refuses every other one. The file states the invoice as issued,
  without its later corrections. `invoice_ubl_example.xml` shows the result.

  A proof of concept: nothing calls it.
  """

  import Firmowid.Ksef.Services.InvoiceRenderer,
    only: [
      address_country: 1,
      buyer_address_country: 1,
      buyer_name: 1,
      format_decimal: 1,
      format_quantity: 1,
      format_unit_price: 1
    ]

  alias Firmowid.Core.Validations.ValidateIban
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.EuVatNumber
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Validations.ValidateSellerAccountForTransfer

  require EEx

  # Codes of UN/ECE Recommendation 20, which EN 16931 takes units from: an hour and a piece.
  @units %{"godz." => "HUR", "h" => "HUR", "szt." => "C62"}

  # Rates of an invoice without Polish VAT on which the buyer settles the tax.
  @reverse_charge_rates ["oo", "np II"]

  @doc "Renders the invoice, or refuses one this format does not cover here. `opts` are Ash options."
  @spec render(SalesInvoice.t(), keyword()) :: {:ok, binary()} | {:error, :unsupported}
  def render(%SalesInvoice{} = invoice, opts) do
    invoice =
      Ash.load!(
        invoice,
        [:settlement_entries, :third_parties, sales_invoice_items: [:net_value, :vat_value]],
        opts
      )

    if supported?(invoice),
      do: {:ok, invoice |> assigns() |> do_render() |> Phoenix.HTML.safe_to_string()},
      else: {:error, :unsupported}
  end

  EEx.function_from_file(
    :defp,
    :do_render,
    "lib/firmowid/invoicing/services/invoice_ubl.xml.eex",
    [:assigns],
    engine: Phoenix.HTML.Engine,
    trim: true
  )

  defp supported?(invoice) do
    ordinary?(invoice) and eu_company?(invoice) and complete?(invoice) and
      invoice.sales_invoice_items != [] and
      Enum.all?(invoice.sales_invoice_items, &supported_item?/1)
  end

  defp ordinary?(invoice) do
    invoice.ksef_invoice_kind == :vat and invoice.is_reverse_charge == true and
      is_nil(invoice.paid_on) and
      is_nil(invoice.payment_description) and invoice.settlement_entries == [] and
      invoice.third_parties == []
  end

  # Greek VAT numbers start with EL, which the official rules (BR-CO-09 in 1.3.17) do not accept.
  defp eu_company?(invoice) do
    CountryCodes.normalize(invoice.buyer_country) != "EL" and
      CountryCodes.tax_id_type(
        invoice.buyer_country,
        invoice.buyer_pesel,
        invoice.buyer_type,
        invoice.buyer_other_tax_id
      ) == :eu_vat and
      match?({:ok, _number}, EuVatNumber.check(invoice.buyer_country, invoice.buyer_id))
  end

  # A draft has no number yet.
  defp complete?(invoice) do
    not is_nil(invoice.issue_date) and not is_nil(invoice.due_date) and
      Enum.all?(
        [
          invoice.invoice_number,
          invoice.currency,
          invoice.seller_nip,
          invoice.seller_display_name,
          invoice.seller_address,
          invoice.buyer_id,
          invoice.buyer_address,
          buyer_name(invoice)
        ],
        &(String.trim(&1 || "") != "")
      )
  end

  defp supported_item?(item) do
    item.vat_rate in @reverse_charge_rates and Decimal.equal?(item.vat_value, 0) and
      Decimal.equal?(item.discount || 0, 0) and not Decimal.negative?(item.unit_price) and
      is_map_key(@units, item.unit)
  end

  defp assigns(invoice) do
    total =
      Enum.reduce(invoice.sales_invoice_items, Decimal.new(0), &Decimal.add(&1.net_value, &2))

    %{
      invoice: invoice,
      seller: %{
        name: invoice.seller_display_name,
        address: invoice.seller_address,
        country: "PL",
        vat_id: "PL" <> invoice.seller_nip
      },
      buyer: %{
        name: buyer_name(invoice),
        address: invoice.buyer_address,
        country: invoice |> buyer_address_country() |> address_country(),
        vat_id: CountryCodes.normalize(invoice.buyer_country) <> invoice.buyer_id
      },
      account: account(invoice),
      total: format_decimal(total)
    }
  end

  defp account(%{payment_method: :transfer, seller_account_number: number}) when is_binary(number),
    do: number |> ValidateSellerAccountForTransfer.compact() |> ValidateIban.with_polish_prefix()

  defp account(_invoice), do: ""

  defp unit_code(unit), do: Map.fetch!(@units, unit)
end
