defmodule Firmowid.Taxes.VatExemptionLimitTest do
  use ExUnit.Case, async: true

  alias Firmowid.Taxes.VatExemptionLimit

  test "exactly the limit keeps the exemption, one grosz more ends it" do
    issued = [invoice("200000")]

    refute issued |> VatExemptionLimit.total(invoice("40000")) |> VatExemptionLimit.exceeded?()
    assert issued |> VatExemptionLimit.total(invoice("40000.01")) |> VatExemptionLimit.exceeded?()
  end

  test "a corrected invoice counts as its latest correction leaves it" do
    assert_total("350", [invoice("1000", latest_correction: invoice("250"))])
  end

  test "a settlement leaves out its advance, which counts on its own" do
    advance = invoice("300")

    corrected_settlement =
      invoice("1000", latest_correction: invoice("900"), settlement_entries: [entry(advance)])

    assert_total("1000", [advance, corrected_settlement])
    assert_total("1100", [invoice("1000", settlement_entries: [entry(nil)])])
  end

  test "a line in a foreign currency counts at its rate" do
    assert_total("525", [invoice("100", currency_rate: Decimal.new("4.25"))])
  end

  test "sales outside the exemption do not count" do
    assert_total("100", [
      invoice("1000", vat_exemption_type: :art_43),
      invoice("1000", invoice_type: :foreign),
      invoice("1000", vat_rate: "23")
    ])
  end

  test "an invoice whose basis names art. 113 in other words counts" do
    assert_total("400", [
      invoice("300",
        vat_exemption_type: :other,
        vat_exemption_basis: "art. 113 ust. 1 ustawy o VAT"
      ),
      invoice("1000", vat_exemption_type: :other, vat_exemption_basis: "art. 113a ustawy o VAT"),
      invoice("1000", vat_exemption_type: :other, vat_exemption_basis: "art. 43 ust. 1 pkt 37")
    ])
  end

  test "a deduction without its advance invoice makes the total uncertain" do
    deduction = %{kind: :deduction, advance_invoice_id: nil}

    assert VatExemptionLimit.unlinked_deduction?([
             invoice("100", settlement_entries: [deduction])
           ])

    refute VatExemptionLimit.unlinked_deduction?([
             invoice("100", settlement_entries: [%{deduction | advance_invoice_id: "advance"}]),
             invoice("100", settlement_entries: [%{deduction | kind: :charge}]),
             invoice("100", invoice_type: :foreign, settlement_entries: [deduction])
           ])
  end

  test "no answer for a VAT payer, another exemption or a draft without its rate" do
    draft = "100" |> invoice() |> Map.merge(%{sale_date: ~D[2026-12-28], currency: "EUR"})
    exempt = %{is_vat_payer: false, vat_exemption_type: :art_113}
    art_43 = %{draft | currency: "PLN", vat_exemption_type: :art_43}

    assert VatExemptionLimit.after_invoice(art_43, exempt, nil) == nil

    assert VatExemptionLimit.after_invoice(draft, exempt, nil) == nil

    assert VatExemptionLimit.after_invoice(
             %{draft | currency: "PLN"},
             %{exempt | is_vat_payer: true},
             nil
           ) == nil

    assert VatExemptionLimit.after_invoice(
             %{draft | currency: "PLN"},
             %{exempt | vat_exemption_type: :art_43},
             nil
           ) == nil
  end

  # With a draft of 100.
  defp assert_total(expected, invoices) do
    assert Decimal.equal?(VatExemptionLimit.total(invoices, invoice("100")), expected)
  end

  defp entry(advance), do: %{advance_invoice: advance}

  defp invoice(net, attrs \\ []) do
    {item, invoice} = Keyword.split(attrs, [:vat_rate, :currency_rate])
    item = Enum.into(item, %{net_value: Decimal.new(net), vat_rate: "zw", currency_rate: nil})

    Enum.into(invoice, %{
      invoice_type: :poland,
      vat_exemption_type: :art_113,
      sales_invoice_items: [item],
      latest_correction: nil,
      settlement_entries: []
    })
  end
end
