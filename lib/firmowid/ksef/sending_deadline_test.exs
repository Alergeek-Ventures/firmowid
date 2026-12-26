defmodule Firmowid.Ksef.SendingDeadlineTest do
  @moduledoc "Checks the last day to send an invoice to KSeF against the outages the Ministry announced."
  use ExUnit.Case, async: true

  alias Firmowid.Ksef.SendingDeadline
  alias Firmowid.Ksef.Services.AnnouncementsClient

  # Monday to Friday, without a public holiday.
  @tuesday ~D[2026-05-12]

  test "without an announced outage it is the next working day" do
    assert deadline(~D[2027-01-11], []) == {:issue_date, ~D[2027-01-12]}
    # Friday, and the day before Epiphany.
    assert deadline(~D[2027-01-08], []) == {:issue_date, ~D[2027-01-11]}
    assert deadline(~D[2027-01-05], []) == {:issue_date, ~D[2027-01-07]}
  end

  test "maintenance moves it to the next working day after its end" do
    # Friday evening to Sunday morning.
    maintenance = maintenance("2026-05-15T18:00:00+00:00", "2026-05-17T04:00:00+00:00")

    assert deadline(~D[2026-05-16], maintenance) == {:maintenance, ~D[2026-05-18]}
    # On the day it begins, an invoice issued before it has only the next working day.
    long = maintenance("2026-05-12T18:00:00+00:00", "2026-05-14T04:00:00+00:00")
    assert deadline(@tuesday, long) == {:maintenance, ~D[2026-05-15]}

    assert %{rule: :issue_date, last_day: ~D[2026-05-13]} =
             SendingDeadline.outside_event(@tuesday, AnnouncementsClient.events(long))

    # Also when a failure after the maintenance is what sets the deadline of the one issued during it.
    failure = failure(1, "2026-05-15T08:00:00+00:00", "2026-05-15T10:00:00+00:00")
    assert deadline(@tuesday, long ++ failure) == {:failure, ~D[2026-05-26]}

    assert %{last_day: ~D[2026-05-13], issued: [:before_maintenance]} =
             SendingDeadline.outside_event(@tuesday, AnnouncementsClient.events(long ++ failure))

    # Maintenance that only covers the last day does not help an invoice issued before it.
    assert deadline(~D[2026-05-14], maintenance) == {:issue_date, ~D[2026-05-15]}
  end

  test "a failure gives 7 working days from the day it ended" do
    failure = failure(1, "2026-05-12T08:00:00+00:00", "2026-05-12T14:30:00+00:00")

    assert deadline(@tuesday, failure) == {:failure, ~D[2026-05-21]}
    # An invoice issued in the evening, after the failure, has only the next working day.
    assert %{rule: :issue_date, last_day: ~D[2026-05-13]} =
             SendingDeadline.outside_event(@tuesday, AnnouncementsClient.events(failure))

    # The day ends at Polish midnight, not at the one of UTC.
    late = failure(1, "2026-05-12T08:00:00+00:00", "2026-05-12T22:30:00+00:00")
    assert deadline(@tuesday, late) == {:failure, ~D[2026-05-22]}
  end

  test "a failure announced before the deadline moves it, one announced later does not" do
    # The Ministry's example: issued on 8 July, a failure from 9 July to Saturday 12 July.
    failure = failure(1, "2025-07-09T08:00:00+00:00", "2025-07-12T10:00:00+00:00")

    assert deadline(~D[2025-07-08], failure) == {:failure, ~D[2025-07-22]}
    assert deadline(~D[2025-07-07], failure) == {:issue_date, ~D[2025-07-08]}
  end

  test "another failure within the 7 days counts them again" do
    first = failure(1, "2026-05-12T08:00:00+00:00", "2026-05-12T14:30:00+00:00")
    second = failure(2, "2026-05-20T08:00:00+00:00", "2026-05-20T10:00:00+00:00")
    third = failure(3, "2026-06-15T08:00:00+00:00", "2026-06-15T10:00:00+00:00")

    assert deadline(@tuesday, third ++ second ++ first) == {:failure, ~D[2026-05-29]}
    assert deadline(@tuesday, third ++ first) == {:failure, ~D[2026-05-21]}
  end

  test "of failures that overlap the one that ends last decides, also when it was announced late" do
    long = failure(1, "2026-05-12T08:00:00+00:00", "2026-05-20T10:00:00+00:00")
    short = failure(2, "2026-05-13T08:00:00+00:00", "2026-05-14T10:00:00+00:00")
    announced_late = Enum.map(long, &%{&1 | "published" => "2026-05-20T10:00:00+00:00"})

    assert deadline(@tuesday, long ++ short) == {:failure, ~D[2026-05-29]}
    assert deadline(~D[2026-05-11], long ++ short) == {:failure, ~D[2026-05-29]}
    assert deadline(~D[2026-05-11], announced_late) == {:issue_date, ~D[2026-05-12]}
    # The late one began first, but does not hide the other.
    earlier =
      Enum.map(
        long,
        &%{
          &1
          | "published" => "2026-05-20T10:00:00+00:00",
            "start" => "2026-05-13T06:00:00+00:00"
        }
      )

    assert deadline(@tuesday, earlier ++ short) == {:failure, ~D[2026-05-29]}
    # A failure of the issue date, announced late, brings in the one announced before it.
    own =
      Enum.map(
        failure(1, "2026-05-12T08:00:00+00:00", "2026-05-15T10:00:00+00:00"),
        &%{&1 | "published" => "2026-05-15T10:00:00+00:00"}
      )

    next = failure(2, "2026-05-14T08:00:00+00:00", "2026-05-25T10:00:00+00:00")
    assert deadline(@tuesday, own ++ next) == {:failure, ~D[2026-06-03]}
  end

  test "an invoice issued after a total failure of the same day still has to be sent" do
    total =
      message(
        1,
        "TOTAL_FAILURE",
        "FAILURE_END",
        "2026-05-12T06:00:00+00:00",
        "2026-05-12T08:00:00+00:00"
      )

    ongoing = message(2, "FAILURE", "FAILURE_START", "2026-05-12T09:00:00+00:00", nil)

    assert deadline(@tuesday, [total, ongoing]) == {:total_failure, nil}

    assert %{rule: :ongoing_failure} =
             SendingDeadline.outside_event(@tuesday, AnnouncementsClient.events([total, ongoing]))
  end

  test "during a failure the day is not known, and a total failure cancels the duty" do
    ongoing = [message(1, "FAILURE", "FAILURE_START", "2026-05-12T08:00:00+00:00", nil)]
    total = [message(2, "TOTAL_FAILURE", "FAILURE_START", "2026-05-13T08:00:00+00:00", nil)]

    assert deadline(@tuesday, ongoing) == {:ongoing_failure, nil}
    assert SendingDeadline.outside_event(@tuesday, AnnouncementsClient.events(ongoing)) == nil
    assert deadline(@tuesday, total) == {:total_failure, nil}
    assert deadline(@tuesday, ongoing ++ total) == {:total_failure, nil}
    assert deadline(~D[2026-05-11], total) == {:issue_date, ~D[2026-05-12]}
  end

  defp deadline(issue_date, messages) do
    %{rule: rule, last_day: last_day} =
      SendingDeadline.for_invoice(issue_date, AnnouncementsClient.events(messages))

    {rule, last_day}
  end

  defp maintenance(from, to), do: [message(9, "MAINTENANCE", "MAINTENANCE_ANNOUNCEMENT", from, to)]

  # As the service publishes an ended failure: its start and its end are two messages.
  defp failure(id, from, to),
    do: [message(id, "FAILURE", "FAILURE_END", from, to), message(id, "FAILURE", "FAILURE_START", from, nil)]

  defp message(event_id, category, type, from, to) do
    Map.merge(
      %{
        "eventId" => event_id,
        "category" => category,
        "type" => type,
        "title" => type,
        "text" => type,
        "start" => from,
        "published" => if(type == "FAILURE_END", do: to, else: from),
        "version" => 1
      },
      if(to, do: %{"end" => to}, else: %{})
    )
  end
end
