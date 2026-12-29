defmodule FirmowidWeb.Inbox.Utilities.CompanyCalendarTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias FirmowidWeb.Inbox.Utilities.CompanyCalendar

  test "the weeks ahead are five, and their arrows lead to the months not wholly on screen" do
    for {today, window, neighbours} <- [
          {~D[2026-12-29], {~D[2026-12-28], ~D[2027-01-31]}, {~D[2026-12-01], ~D[2027-02-01]}},
          {~D[2026-12-10], {~D[2026-12-07], ~D[2027-01-10]}, {~D[2026-12-01], ~D[2027-01-01]}},
          {~D[2026-12-01], {~D[2026-11-30], ~D[2027-01-03]}, {~D[2026-11-01], ~D[2027-01-01]}},
          {~D[2027-02-01], {~D[2027-02-01], ~D[2027-03-07]}, {~D[2027-01-01], ~D[2027-03-01]}}
        ] do
      assert CompanyCalendar.window(today) == window
      assert CompanyCalendar.neighbours(nil, today) == neighbours
    end
  end

  test "months go from a year back to thirteen ahead" do
    today = ~D[2026-12-29]

    assert CompanyCalendar.neighbours(~D[2027-01-01], today) == {~D[2026-12-01], ~D[2027-02-01]}
    assert CompanyCalendar.clamp(~D[2025-11-01], today) == ~D[2025-12-01]
    assert CompanyCalendar.clamp(~D[2028-02-01], today) == ~D[2028-01-01]
    assert CompanyCalendar.reachable?(~D[2025-12-01], today)
    assert CompanyCalendar.reachable?(~D[2028-01-01], today)
  end
end
