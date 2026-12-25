defmodule FirmowidWeb.Timetracker.Utilities.LeavePresentationTest do
  use ExUnit.Case, async: true

  alias FirmowidWeb.Timetracker.Utilities.LeavePresentation

  test "count_days counts Monday to Friday and the public holidays among them" do
    assert LeavePresentation.count_days(~D[2026-12-28], ~D[2027-01-08]) == {10, 2}
    assert LeavePresentation.count_days(~D[2027-01-09], ~D[2027-01-10]) == {0, 0}
  end

  test "count_days gives nothing without two dates in order, at most a year apart" do
    assert LeavePresentation.count_days(~D[2027-01-08], ~D[2026-12-28]) == nil
    assert LeavePresentation.count_days(~D[2026-12-28], "") == nil
    assert LeavePresentation.count_days(nil, ~D[2027-01-08]) == nil
    # A year still being typed.
    assert LeavePresentation.count_days(~D[0002-12-28], ~D[2027-01-08]) == nil
  end
end
