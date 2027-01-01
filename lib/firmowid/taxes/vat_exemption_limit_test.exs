defmodule Firmowid.Taxes.VatExemptionLimitTest do
  use ExUnit.Case, async: true

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Taxes.VatExemptionLimit

  test "the status follows the total: 90% is near the limit, exactly the limit is not over it" do
    for {net, status} <- [
          {"15999.99", :below},
          {"16000", :near},
          {"40000", :near},
          {"40000.01", :exceeded}
        ] do
      assert %{status: ^status} = VatExemptionLimit.check([invoice("200000")], invoice(net))
    end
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

  test "a collective correction changes an exempt invoice by its share" do
    share = share("-200", ~U[2026-06-10 10:00:00Z])

    assert_total("900", [invoice("1000", collective_correction_shares: [share])])

    assert_total("250", [
      invoice("1000", latest_correction: invoice("350"), collective_correction_shares: [share])
    ])

    assert_total("250", [
      invoice("1000", currency_rate: Decimal.new("0.1875"), collective_correction_shares: [share])
    ])

    # The share names no VAT rate, so it cannot be told how much of it is exempt.
    exempt = invoice("1000", collective_correction_shares: [share])
    taxed = invoice("1000", vat_rate: "23")

    mixed = %{
      exempt
      | sales_invoice_items: exempt.sales_invoice_items ++ taxed.sales_invoice_items
    }

    assert_total("1100", [mixed])
  end

  test "a settlement leaves out its advance with the collective corrections stored before it" do
    advance =
      invoice("300", collective_correction_shares: [share("-200", ~U[2026-06-10 10:00:00Z])])

    for {settled_at, expected} <- [
          {~U[2026-06-11 10:00:00Z], "1100"},
          {~U[2026-06-09 10:00:00Z], "900"}
        ] do
      settlement = invoice("1000", locked_at: settled_at, settlement_entries: [entry(advance)])
      assert_total(expected, [advance, settlement])
    end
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

  test "deductions without their advance invoice add up, in PLN" do
    deduction = deduction("100")

    result =
      VatExemptionLimit.check(
        [
          invoice("500", settlement_entries: [deduction, %{deduction | kind: :charge}]),
          invoice("500", settlement_entries: [deduction], currency_rate: Decimal.new("4.25")),
          invoice("500", settlement_entries: [%{deduction | advance_invoice_id: "advance"}]),
          invoice("500", settlement_entries: [deduction], invoice_type: :foreign),
          invoice("500", settlement_entries: [deduction], latest_correction: invoice("0")),
          invoice("-500")
        ],
        invoice("500", settlement_entries: [deduction])
      )

    assert Decimal.equal?(result.unlinked_deductions, "625")
  end

  test "the excess is uncertain only when the unlinked deductions decide it" do
    issued = [invoice("200000", settlement_entries: [deduction("5000")])]

    assert %{status: :near} = VatExemptionLimit.check(issued, invoice("40000"))
    assert %{status: :uncertain} = VatExemptionLimit.check(issued, invoice("45000"))
    assert %{status: :exceeded} = VatExemptionLimit.check(issued, invoice("45000.01"))
  end

  test "a draft dated before the sale that exceeds the limit is told apart" do
    june = ~D[2026-06-02]
    later = invoice("30000", sale_date: june)
    moved = invoice("30000", latest_correction: later)

    for later <- [later, moved],
        {net, before_excess?} <- [{"10000", false}, {"10000.01", true}, {"40000.01", false}] do
      assert %{before_excess?: ^before_excess?} =
               VatExemptionLimit.check([invoice("200000"), later], invoice(net))
    end

    same_day = invoice("10000.01", sale_date: june)

    assert %{before_excess?: false} =
             VatExemptionLimit.check([invoice("200000"), later], same_day)

    # The year exceeds the limit for sure, the sales up to the draft only without the deduction.
    with_deduction = invoice("200000", settlement_entries: [deduction("5000")])

    assert %{status: :exceeded, before_excess?: true} =
             VatExemptionLimit.check([with_deduction, later], invoice("41000"))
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
    assert Decimal.equal?(VatExemptionLimit.check(invoices, invoice("100")).total, expected)
  end

  defp deduction(amount) do
    %{
      kind: :deduction,
      amount: Decimal.new(amount),
      advance_invoice_id: nil,
      advance_invoice: nil
    }
  end

  defp entry(nil), do: %{advance_invoice: nil}

  defp entry(advance), do: %{advance_invoice: struct!(SalesInvoice, Map.put(advance, :corrections, []))}

  defp share(net, stored_at), do: %{net: Decimal.new(net), correction: %{locked_at: stored_at}}

  defp invoice(net, attrs \\ []) do
    {item, invoice} = Keyword.split(attrs, [:vat_rate, :currency_rate])
    item = Enum.into(item, %{net_value: Decimal.new(net), vat_rate: "zw", currency_rate: nil})

    Enum.into(invoice, %{
      invoice_type: :poland,
      sale_date: ~D[2026-06-01],
      vat_exemption_type: :art_113,
      sales_invoice_items: [item],
      locked_at: nil,
      latest_correction: nil,
      collective_correction_shares: [],
      settlement_entries: []
    })
  end
end
