defmodule FirmowidUI.Invoicing.Components.SalesInvoiceTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoiceCorrectionShare
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Scope
  alias FirmowidUI.Invoicing.Components.SalesInvoice

  @loads [
    :net_value,
    :vat_value,
    :gross_value,
    :amount,
    :amount_due,
    :is_paid_on_issue,
    :is_paid_advance_correction,
    :payment_date,
    :given_correction_shares,
    :corrected_invoice,
    sales_invoice_items: [:net_value, :vat_value, :gross_value]
  ]

  test "a correction prints its own VAT rates although the seller no longer charges VAT" do
    scope = scope()
    original = polish_invoice!(scope)

    html = original |> correction!(scope, "23") |> render_correction(original)

    assert html =~ "Całkowita wartość VAT:"
    assert html =~ "Wartość brutto"
  end

  test "a correction moved entirely to zw still prints the VAT of the corrected invoice" do
    scope = scope()
    original = polish_invoice!(scope)

    html = original |> correction!(scope, "zw") |> render_correction(original)

    assert html =~ "Całkowita wartość VAT:"
    assert html =~ "Wartość brutto"
  end

  test "a correction of the VAT alone prints the line before and after it" do
    scope = scope()
    original = polish_invoice!(scope)

    correction =
      correction!(original, scope, "23", %{
        name: "Line",
        stated_net_value: Decimal.new("100.00"),
        stated_vat_value: Decimal.new("22.00"),
        stated_gross_value: Decimal.new("122.00")
      })

    rows =
      correction
      |> render_correction(original)
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("tbody tr.align-top")
      |> Enum.map(&LazyHTML.text/1)

    assert [before_row, after_row] = rows
    assert before_row =~ "123,00"
    assert after_row =~ "122,00"
  end

  # A sale to a company abroad may carry Polish VAT, and then takes the Polish layout.
  test "the Polish layout names the buyer's tax ID by its kind" do
    scope = scope()

    for {buyer, label, number} <- [
          {%{}, "NIP:", "1111111111"},
          {%{buyer_country: "DE", buyer_id: "123456789"}, "VAT-ID:", "DE123456789"},
          {%{buyer_country: "GR", buyer_id: "123456789"}, "VAT-ID:", "EL123456789"},
          {%{buyer_country: "US", buyer_id: "12-3456789"}, "Nr identyfikacyjny:", "12-3456789"},
          {%{buyer_country: nil, buyer_id: "987654321", buyer_other_tax_id: true}, "Nr identyfikacyjny:", "987654321"}
        ] do
      texts =
        scope
        |> polish_invoice!(buyer)
        |> render_standalone()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("span")
        |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

      # The seller's NIP comes before the buyer's number.
      assert [^label, ^number] = Enum.slice(texts, Enum.find_index(texts, &(&1 == number)) - 1, 2)
    end
  end

  test "a correction with no invoice to correct prints the differences it states" do
    scope = scope()
    correction = standalone_correction!(scope)

    html = render_standalone(correction)

    assert html =~ "Faktura korygująca"
    assert html =~ "Do faktury nr"
    assert html =~ "FV/POZA-KSEF/1"
    assert html =~ "15.01.2026"
    refute html =~ "Przed korektą"
    assert html =~ "Korekta (stawka 23)"

    # It lowers the amount, so it asks for no payment, and the import made its term up.
    assert html =~ "Razem:"
    assert html =~ "nr konta:"
    refute html =~ "Razem do zapłaty"
    refute html =~ "Termin płatności"
  end

  test "a correction raising the amount asks for the payment, a collective one without a term" do
    scope = scope()
    correction = standalone_correction!(scope, %{due_date: ~D[2026-01-25]}, "20.00")

    html = render_standalone(correction)
    assert html =~ "Razem do zapłaty:"
    assert html =~ "Termin płatności:"

    original = polish_invoice!(scope)

    Ash.Seed.seed!(SalesInvoiceCorrectionShare, %{
      correction_id: correction.id,
      sales_invoice_id: original.id,
      net: Decimal.new("20.00"),
      vat: Decimal.new("4.60"),
      gross: Decimal.new("24.60"),
      organization_id: original.organization_id
    })

    html = correction |> load!(scope) |> render_standalone()
    assert html =~ "Razem do zapłaty:"
    refute html =~ "Termin płatności"
  end

  # Asking the buyer to pay an advance they already paid could make them pay it twice.
  test "a paid correction of an advance prints the payment received instead of a payment term" do
    correction =
      standalone_correction!(
        scope(),
        %{ksef_invoice_kind: :kor_advance, due_date: ~D[2026-01-25]},
        "20.00"
      )

    html = render_standalone(correction)

    assert html =~ "Otrzymana zapłata:"
    assert html =~ "Zapłacono:"
    refute html =~ "Razem do zapłaty"
    refute html =~ "Termin płatności"
    refute html =~ "25.01.2026"
  end

  defp render_standalone(correction) do
    render_component(&SalesInvoice.sales_invoice/1, %{
      sales_invoice: correction,
      show_vat: true,
      firmowid_branding: false
    })
  end

  defp render_correction(correction, reference) do
    render_component(&SalesInvoice.sales_invoice/1, %{
      sales_invoice: correction,
      reference_invoice: reference,
      show_vat: false,
      firmowid_branding: false
    })
  end

  defp scope do
    admin = admin_fixture()
    %Scope{actor: admin, tenant: admin.member.organization_id}
  end

  defp polish_invoice!(scope, attrs \\ %{}) do
    %{
      invoice_number: "FV/UI/#{System.unique_integer([:positive])}",
      issue_date: ~D[2026-01-10],
      sale_date: ~D[2026-01-10],
      due_date: ~D[2026-01-24],
      payment_method: :transfer,
      seller_account_number: "PL61109010140000071219812874",
      invoice_type: :poland,
      currency: "PLN",
      seller_nip: "6161525811",
      seller_display_name: "Bytecraft",
      seller_address: "Address",
      buyer_type: :company,
      buyer_id: "1111111111",
      buyer_full_name: "Acme Sp. z o.o.",
      buyer_address: "Buyer address",
      buyer_country: "PL",
      sales_invoice_items: [
        %{name: "Line", quantity: Decimal.new("1"), unit: "szt", unit_price: Decimal.new("100")}
      ]
    }
    |> Map.merge(attrs)
    |> InvoicingFixtures.seed_sales_invoice!(scope: scope)
    |> load!(scope)
  end

  defp correction!(original, scope, vat_rate, item_attrs \\ %{}) do
    %{
      invoice_number: "KZ/UI/#{System.unique_integer([:positive])}",
      issue_date: ~D[2026-01-11],
      sale_date: original.sale_date,
      due_date: original.due_date,
      payment_method: original.payment_method,
      seller_account_number: original.seller_account_number,
      invoice_type: :poland,
      currency: "PLN",
      seller_nip: original.seller_nip,
      seller_display_name: original.seller_display_name,
      seller_address: original.seller_address,
      buyer_type: :company,
      buyer_id: original.buyer_id,
      buyer_full_name: original.buyer_full_name,
      buyer_address: original.buyer_address,
      buyer_country: original.buyer_country,
      ksef_invoice_kind: :kor,
      corrected_invoice_id: original.id,
      correction_reason: "Corrected line",
      sales_invoice_items: [
        Map.merge(
          %{
            name: "Corrected line",
            quantity: Decimal.new("1"),
            unit: "szt",
            unit_price: Decimal.new("100"),
            vat_rate: vat_rate
          },
          item_attrs
        )
      ]
    }
    |> InvoicingFixtures.seed_sales_invoice!(scope: scope)
    |> load!(scope)
  end

  # A correction of invoices issued outside KSeF arrives with no invoice in Firmowid to point at,
  # and the differences it states per rate group as its lines.
  defp standalone_correction!(scope, attrs \\ %{}, unit_price \\ "-20.00") do
    %{
      invoice_number: "KZ/OUTSIDE/#{System.unique_integer([:positive])}",
      issue_date: ~D[2026-01-11],
      sale_date: ~D[2026-01-11],
      due_date: ~D[2026-01-11],
      payment_method: :transfer,
      seller_account_number: "PL61109010140000071219812874",
      invoice_type: :poland,
      currency: "PLN",
      seller_nip: "6161525811",
      seller_display_name: "Bytecraft",
      seller_address: "Address",
      buyer_type: :company,
      buyer_id: "1111111111",
      buyer_full_name: "Acme Sp. z o.o.",
      buyer_address: "Buyer address",
      buyer_country: "PL",
      ksef_invoice_kind: :kor,
      corrected_invoice_number: "FV/POZA-KSEF/1",
      corrected_invoice_date: ~D[2026-01-15],
      sales_invoice_items: [
        %{
          name: "Korekta (stawka 23)",
          quantity: Decimal.new("1"),
          unit: "szt.",
          unit_price: Decimal.new(unit_price),
          vat_rate: "23"
        }
      ]
    }
    |> Map.merge(attrs)
    |> InvoicingFixtures.seed_sales_invoice!(scope: scope)
    |> load!(scope)
  end

  defp load!(invoice, scope) do
    Invoicing.get_sales_invoice!(invoice.id, load: @loads, scope: scope)
  end
end
