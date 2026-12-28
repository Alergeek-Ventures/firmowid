defmodule Firmowid.Invoicing.Matching.RateDateTest do
  @moduledoc false
  use ExUnit.Case, async: false

  alias Firmowid.Invoicing.Matching.RateDate

  describe "normalize_rate_date/1" do
    # Already 27 December in Poland.
    setup do
      Application.put_env(:firmowid, :now, ~U[2026-12-26 23:30:00Z])
      on_exit(fn -> Application.delete_env(:firmowid, :now) end)
    end

    test "keeps past dates unchanged" do
      date = ~D[2025-01-15]

      assert RateDate.normalize_rate_date(date) == date
    end

    test "caps dates to the last day that is over in UTC" do
      for date <- [~D[2027-01-05], ~D[2026-12-27], ~D[2026-12-26]] do
        assert RateDate.normalize_rate_date(date) == ~D[2026-12-25]
      end
    end

    test "reads a clock set in another time zone as its UTC day" do
      Application.put_env(
        :firmowid,
        :now,
        DateTime.new!(~D[2026-12-27], ~T[00:30:00], "Europe/Warsaw")
      )

      assert RateDate.normalize_rate_date(~D[2027-01-05]) == ~D[2026-12-25]
    end
  end
end
