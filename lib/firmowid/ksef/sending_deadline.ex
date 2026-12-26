defmodule Firmowid.Ksef.SendingDeadline do
  @moduledoc """
  The last day KSeF must receive an invoice that was not sent on its issue date, given the failures
  and maintenance the Ministry of Finance announced.

  The rules are those of the VAT Act, Dz.U. 2026 poz. 1263 (amendments 1270, 1446, 1509, 1556 and
  1745 leave them as they are): https://api.sejm.gov.pl/eli/acts/DU/2026/1263/text.pdf

    * art. 106nda ust. 2: the next working day after the issue date;
    * art. 106nh ust. 2: issued during maintenance, the next working day after it ends;
    * art. 106nf ust. 4 and 5: issued during a failure, 7 working days from the day it ended, counted
      again from the end of another failure announced within that time;
    * art. 106nh ust. 3 and 106nha: a failure announced while one of the first two deadlines still
      runs replaces it with the one of the failure;
    * art. 106nf ust. 7, 106ng, 106nh ust. 3 and 106nha: a total failure cancels the duty to send.

  The Ministry's description of the same rules, with an example:
  https://github.com/CIRFMF/ksef-docs/blob/main/tryby-offline.md
  """

  alias Firmowid.Ksef
  alias Firmowid.Ksef.Services.AnnouncementsClient
  alias Firmowid.LocalDate

  @typedoc "The rule that decides and the last day: nil during a failure and when nothing has to be sent."
  @type t :: %{
          rule: :issue_date | :maintenance | :failure | :ongoing_failure | :total_failure,
          last_day: Date.t() | nil
        }

  @working_days_after_failure 7

  @doc "Returns the deadline of an invoice; one issued on a day of an event counts as issued during it."
  @spec for_invoice(Date.t(), [AnnouncementsClient.event()]) :: t()
  def for_invoice(issue_date, events) do
    {maintenance, failures} =
      events
      |> Enum.reject(&(&1.end && Date.before?(LocalDate.of(&1.end), issue_date)))
      |> Enum.sort_by(&{not during?(&1, issue_date), DateTime.to_unix(&1.announced_at)})
      |> Enum.split_with(&(&1.kind == :maintenance))

    Enum.reduce_while(failures, without_failure(issue_date, maintenance), fn failure, deadline ->
      cond do
        not applies?(failure, issue_date, deadline) -> {:cont, deadline}
        failure.kind == :total_failure -> {:halt, %{rule: :total_failure, last_day: nil}}
        deadline.rule == :ongoing_failure -> {:cont, deadline}
        true -> {:cont, later(deadline, after_failure(failure))}
      end
    end)
  end

  @doc """
  Returns the other deadline of an invoice issued on the day a failure ended but after its end, or
  on the day maintenance began but before its start, or nil when it is the same. An invoice issued
  before a failure of the same day needs none: art. 106nha gives it the deadline of the failure.
  """
  @spec outside_event(Date.t(), [AnnouncementsClient.event()]) ::
          %{
            rule: atom(),
            last_day: Date.t() | nil,
            issued: [:after_failure | :before_maintenance]
          }
          | nil
  def outside_event(issue_date, events) do
    ended = Enum.filter(events, &(&1.end && LocalDate.of(&1.end) == issue_date))

    began =
      Enum.filter(events, &(&1.kind == :maintenance and LocalDate.of(&1.start) == issue_date))

    inside = for_invoice(issue_date, events)
    outside = for_invoice(issue_date, (events -- ended) -- began)

    # A total failure has no last day either, but it means something else than an ongoing one.
    if outside.last_day != inside.last_day or
         outside.rule == :total_failure != (inside.rule == :total_failure) do
      after_failure =
        if Enum.any?(ended, &(&1.kind != :maintenance)), do: [:after_failure], else: []

      before_maintenance = if began == [], do: [], else: [:before_maintenance]

      Map.put(outside, :issued, after_failure ++ before_maintenance)
    end
  end

  defp without_failure(issue_date, maintenance) do
    case Enum.filter(maintenance, &during?(&1, issue_date)) do
      [] ->
        %{rule: :issue_date, last_day: Ksef.offline_deadline(issue_date)}

      during ->
        ended_on = during |> Enum.map(&LocalDate.of(&1.end)) |> Enum.max(Date)
        %{rule: :maintenance, last_day: LocalDate.add_working_days(ended_on, 1)}
    end
  end

  # Of failures that overlap, the one that ended last decides.
  defp later(%{rule: :failure, last_day: last_day} = deadline, %{last_day: %Date{} = other}),
    do: if(Date.after?(last_day, other), do: deadline, else: %{deadline | last_day: other})

  defp later(_deadline, after_failure), do: after_failure

  defp after_failure(%{end: nil}), do: %{rule: :ongoing_failure, last_day: nil}

  defp after_failure(%{end: ended_at}) do
    last_day =
      ended_at |> LocalDate.of() |> LocalDate.add_working_days(@working_days_after_failure)

    %{rule: :failure, last_day: last_day}
  end

  defp applies?(failure, issue_date, deadline) do
    during?(failure, issue_date) or deadline.rule == :ongoing_failure or
      not Date.after?(LocalDate.of(failure.announced_at), deadline.last_day)
  end

  # Events that ended before the date are already left out.
  defp during?(event, date), do: not Date.after?(LocalDate.of(event.start), date)
end
