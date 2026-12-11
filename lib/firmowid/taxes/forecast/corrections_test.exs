defmodule Firmowid.Taxes.Forecast.CorrectionsTest do
  use ExUnit.Case, async: true

  alias Firmowid.Taxes.Forecast.Corrections

  test "a collective correction counts on its issue date, having no single corrected invoice" do
    correction = %{
      correction_effect: :original_date,
      corrected_invoice: nil,
      issue_date: ~D[2026-03-06]
    }

    assert Corrections.date(correction) == ~D[2026-03-06]
  end
end
