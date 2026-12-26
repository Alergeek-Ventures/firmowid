defmodule Firmowid.Ksef.Actions.OutageStatus do
  @moduledoc "Answers whether the Ministry of Finance announced a KSeF outage and until when an invoice can be sent."

  use Ash.Resource.Actions.Implementation

  alias Firmowid.Ksef.SendingDeadline
  alias Firmowid.Ksef.Services.AnnouncementsClient
  alias Firmowid.LocalDate

  # The most serious first, the order of the Ministry's own status.
  @kinds [:total_failure, :failure, :maintenance]

  @impl true
  def run(input, _opts, _context) do
    issue_date = input.arguments[:issue_date]

    {announced_now, events, caution} =
      case AnnouncementsClient.list_events() do
        {:ok, events} ->
          {announced_now(events), events,
           "These are only the outages the Ministry of Finance announced. No outage now does not mean that KSeF works " <>
             "without problems or that the user's invoice is wrong. A coming one is in announcements."}

        {:error, :unavailable} ->
          {:unknown, [],
           "The Ministry's status service did not answer, so an outage may be announced. The user can check it at " <>
             "https://ksef.podatki.gov.pl. The deadline assumes that no outage is announced."}
      end

    {:ok,
     %{
       today: LocalDate.today(),
       announced_now: to_string(announced_now),
       announcements: Enum.map(events, &announcement/1),
       invoice: issue_date && invoice(issue_date, events),
       caution: caution
     }}
  end

  defp announced_now(events) do
    now = DateTime.utc_now()

    running =
      for event <- events,
          not DateTime.after?(event.start, now),
          is_nil(event.end) or DateTime.after?(event.end, now),
          do: event.kind

    Enum.find(@kinds, :no_outage_now, &(&1 in running))
  end

  defp announcement(event) do
    %{
      kind: event.kind,
      title: event.title,
      text: event.text,
      start: local(event.start),
      end: event.end && local(event.end)
    }
  end

  defp local(time), do: time |> DateTime.shift_zone!("Europe/Warsaw") |> Calendar.strftime("%Y-%m-%d %H:%M")

  defp invoice(issue_date, events) do
    deadline = SendingDeadline.for_invoice(issue_date, events)

    %{
      issue_date: issue_date,
      last_day_to_send: deadline.last_day,
      why: why(deadline.rule),
      other_case: issue_date |> SendingDeadline.outside_event(events) |> other_case()
    }
  end

  defp other_case(nil), do: nil

  defp other_case(deadline) do
    %{
      applies_if:
        "the invoice was issued that day " <>
          Enum.map_join(deadline.issued, " and ", &applies_if/1),
      last_day_to_send: deadline.last_day,
      why: why(deadline.rule)
    }
  end

  defp applies_if(:after_failure), do: "after the failure ended"

  defp applies_if(:before_maintenance), do: "before the maintenance began"

  defp why(:issue_date),
    do:
      "Without an announced outage it is the next working day after the issue date (art. 106nda ust. 2 of the VAT Act). " <>
        "Announcements disappear 30 days after an outage ends, so for an older invoice an outage of that time is not seen here."

  defp why(:maintenance),
    do: "Issued during announced maintenance: the next working day after it ends (art. 106nh ust. 2 of the VAT Act)."

  defp why(:failure),
    do:
      "An announced failure moved it to 7 working days from the day the failure ended (art. 106nf ust. 4 of the VAT Act)."

  defp why(:ongoing_failure),
    do:
      "An announced failure is still going on. The invoice will have to be sent within 7 working days from the day the " <>
        "failure ends (art. 106nf ust. 4 of the VAT Act); that day is not known yet."

  defp why(:total_failure),
    do:
      "The Ministry announced a total failure, so this invoice does not have to be sent to KSeF at all, also later " <>
        "(art. 106nf ust. 7, 106ng and 106nha of the VAT Act)."
end
