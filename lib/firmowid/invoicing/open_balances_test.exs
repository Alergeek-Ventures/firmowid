defmodule Firmowid.Invoicing.OpenBalancesTest do
  use ExUnit.Case, async: true

  alias Firmowid.Invoicing.OpenBalances

  @day ~D[2026-03-15]
  @before ~D[2026-03-10]
  @later ~D[2026-03-20]

  test "an invoice paid after the day was open on it, and settled from the payment on" do
    invoice = document(100, transfers: [transfer(100, @later)])

    assert [%{open: open, paid_later: [%{date: @later}]}] = OpenBalances.on([invoice], @day).open
    assert open == pln(100)
    assert OpenBalances.on([invoice], @later) == %{open: [], to_check: []}
    assert OpenBalances.on([invoice], ~D[2026-02-28]) == %{open: [], to_check: []}
  end

  test "a part payment by the day leaves the rest, on both sides" do
    for {side, sign} <- [sales: 1, cost: -1] do
      invoice =
        document(sign * 100,
          side: side,
          transfers: [transfer(sign * 30, @day), transfer(sign * 70, @later)]
        )

      assert [%{amount: amount, paid: paid, open: open}] = OpenBalances.on([invoice], @day).open
      assert {amount, paid, open} == {pln(sign * 100), pln(sign * 30), pln(sign * 70)}
    end
  end

  test "a correction counts from its issue date, on both sides" do
    for {side, sign} <- [sales: 1, cost: -1] do
      invoice =
        document(sign * 100,
          side: side,
          effective: pln(sign * 60),
          corrections: [correction(@later)]
        )

      assert [%{open: open}] = OpenBalances.on([invoice], @day).open
      assert open == pln(sign * 100)
      assert [%{open: open}] = OpenBalances.on([invoice], @later).open
      assert open == pln(sign * 60)
    end
  end

  test "sums each currency apart" do
    euro = document(50, original: Money.new!(:EUR, 50), effective: Money.new!(:EUR, 50))
    rows = OpenBalances.on([document(100), euro, document(20)], @day).open
    assert OpenBalances.totals(rows) == [Money.new!(:EUR, 50), pln(120)]
  end

  test "lists what the stored dates do not settle with the reason" do
    for {reason, invoice} <- [
          no_issue_date: document(100, issue_date: nil),
          no_payment_date: document(100, unmatched?: true),
          no_transfer: document(100, other_payment?: true),
          shared_transfer: document(100, transfers: [%{transfer(100, @before) | shared?: true}]),
          other_currency: document(100, transfers: [%{transfer(100, @before) | amount: Money.new!(:EUR, 25)}]),
          other_currency: document(100, corrections: [%{correction(@before) | currency: :EUR}]),
          corrected_correction: document(100, corrections: [%{correction(@before) | corrected?: true}]),
          undated_correction: document(100, corrections: [correction(nil)]),
          collective_correction: document(100, collective_correction?: true),
          paid_correction: document(100, corrections: [%{correction(@before) | paid?: true}]),
          corrections_on_both_sides: document(100, corrections: [correction(@before), correction(@later)]),
          wrong_sign: document(-100),
          overpaid: document(100, transfers: [transfer(120, @before)])
        ] do
      assert %{open: [], to_check: [%{reason: ^reason}]} = OpenBalances.on([invoice], @day)
    end
  end

  defp document(amount, attrs \\ []) do
    Map.merge(
      %{
        side: :sales,
        number: "FV/1/2026",
        counterparty: "Acme",
        issue_date: ~D[2026-03-01],
        original: pln(amount),
        effective: pln(amount),
        corrections: [],
        collective_correction?: false,
        transfers: [],
        unmatched?: false,
        other_payment?: false
      },
      Map.new(attrs)
    )
  end

  defp transfer(amount, date), do: %{date: date, amount: pln(amount), shared?: false}
  defp correction(date), do: %{issue_date: date, currency: :PLN, paid?: false, corrected?: false}
  defp pln(amount), do: Money.new!(:PLN, amount)
end
