defmodule Firmowid.Invoicing.MarginScheme do
  @moduledoc """
  The VAT margin scheme of a sales invoice (art. 119 and 120 of the VAT Act, FA(3) `PMarzy`).

  VAT under it is a part of the seller's margin, which the invoice must not state (art. 106e ust. 2
  and 3), so such an invoice has only gross amounts and the words that name the scheme. Its lines
  have no VAT rate and FA(3) sums them in `P_13_11`. Firmowid reads these invoices from KSeF and shows them, but
  issues none and does not calculate the VAT on the margin.
  """
  use Gettext, backend: Firmowid.Gettext

  use Ash.Type.Enum,
    values: [
      travel_agency: [
        label: gettext_noop("Margin scheme: travel agency"),
        description: "Tourist services of a travel agency (P_PMarzy_2)."
      ],
      used_goods: [
        label: gettext_noop("Margin scheme: used goods"),
        description: "Used goods (P_PMarzy_3_1)."
      ],
      works_of_art: [
        label: gettext_noop("Margin scheme: works of art"),
        description: "Works of art (P_PMarzy_3_2)."
      ],
      collectibles: [
        label: gettext_noop("Margin scheme: collectibles and antiques"),
        description: "Collectors' items and antiques (P_PMarzy_3_3)."
      ]
    ]

  alias Firmowid.Invoicing.SalesInvoice

  # The FA(3) element that marks each scheme.
  @elements %{
    travel_agency: "P_PMarzy_2",
    used_goods: "P_PMarzy_3_1",
    works_of_art: "P_PMarzy_3_2",
    collectibles: "P_PMarzy_3_3"
  }

  # The words the VAT Act requires on the invoice and their counterparts in art. 226 of Directive 2006/112/EC.
  @document_texts %{
    travel_agency: {"procedura marży dla biur podróży", "margin scheme – travel agents"},
    used_goods: {"procedura marży - towary używane", "margin scheme – second-hand goods"},
    works_of_art: {"procedura marży - dzieła sztuki", "margin scheme – works of art"},
    collectibles:
      {"procedura marży - przedmioty kolekcjonerskie i antyki", "margin scheme – collector's items and antiques"}
  }

  @doc "Returns the translated label of a scheme."
  @spec label(t() | nil) :: String.t() | nil
  def label(nil), do: nil
  def label(scheme), do: Gettext.gettext(Firmowid.Gettext, super(scheme))

  @doc "Returns the FA(3) element of each scheme."
  @spec elements() :: %{t() => String.t()}
  def elements, do: @elements

  @doc "Returns the words that name the scheme on the invoice, in Polish and in English."
  @spec document_text(t()) :: {String.t(), String.t()}
  def document_text(scheme), do: Map.fetch!(@document_texts, scheme)

  @doc """
  Whether the document has sales under the margin scheme. A correction that ends the scheme no longer marks
  it, and one of an invoice Firmowid does not hold still has the line it takes away, without a VAT rate.
  """
  @spec applies?(map()) :: boolean()
  def applies?(%{margin_scheme: nil, corrected_invoice_id: nil, sales_invoice_items: items} = document),
    do: SalesInvoice.correction?(document) and Enum.any?(items, &is_nil(&1.vat_rate))

  def applies?(%{margin_scheme: scheme}), do: not is_nil(scheme)

  @doc """
  Whether every line of the document is sold under the margin scheme, so it states no net amount and
  no VAT. A document may also have other lines, at VAT rates of their own.
  """
  @spec whole?(map() | nil) :: boolean()
  def whole?(%{margin_scheme: scheme, sales_invoice_items: items}) when not is_nil(scheme) and is_list(items),
    do: Enum.all?(items, &is_nil(&1.vat_rate))

  def whole?(_document), do: false

  @doc """
  The document's net total without its lines under the scheme, and the gross total of those lines, nil
  when it has none. Such a line keeps its gross value as the net one, so `:net_value` sums both.
  """
  @spec totals(map()) :: {Decimal.t(), Decimal.t() | nil}
  def totals(%{net_value: net, sales_invoice_items: items}) do
    case Enum.filter(items, &is_nil(&1.vat_rate)) do
      [] ->
        {net, nil}

      lines ->
        margin = Enum.reduce(lines, Decimal.new(0), &Decimal.add(&1.gross_value, &2))
        {Decimal.sub(net, margin), margin}
    end
  end
end
