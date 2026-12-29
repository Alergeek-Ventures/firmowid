defmodule FirmowidWeb.Inbox.Utilities.CompanyCalendar do
  @moduledoc """
  The company's dates laid out in full weeks: the weeks ahead, or those of one month.

  Which dates those are is decided here: the weeks ahead are five full weeks from the current one
  (`window/1`), a month is all the weeks it touches, and months go from a year back to thirteen
  ahead (`reachable?/2`).

  An entry (`t:entry/0`) says what kind of date it is, what it is called, from when to when it
  lasts and where it leads, so any kind of date can become one. So far these are the team's
  absences and birthdays and the company's tax and ZUS payments, for administrators only: other
  members read just their own absences and birthday. The reason and the note of an absence are
  never read here, and a birthday is an entry only once its owner shares it in their settings; the
  year of birth stays out even when they share it too. The payments are the ones the tax forecast
  keeps (`Firmowid.Taxes.TaxYear.Actions.SaveForecasts`), so they reach about three months ahead.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.LocalDate
  alias Firmowid.Taxes.Forecast.Period
  alias Firmowid.Timetracker
  alias FirmowidWeb.Inbox.Utilities.Navigation
  alias FirmowidWeb.Inbox.Utilities.Queue.Format
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation
  alias FirmowidWeb.Management.Utilities.Navigation, as: ManagementNavigation

  @type entry :: %{
          id: String.t(),
          kind: :accepted | :pending | :birthday | :tax | :paid_tax,
          title: String.t(),
          short_title: String.t(),
          amount: String.t() | nil,
          description: String.t() | nil,
          from: Date.t(),
          to: Date.t(),
          member_id: String.t() | nil,
          href: String.t()
        }

  @typedoc "The part of an entry that falls into one week; columns go from 1, Monday, to 7."
  @type bar :: %{
          entry: entry(),
          lane: pos_integer(),
          first: 1..7,
          last: 1..7,
          starts?: boolean(),
          ends?: boolean()
        }

  @typedoc "`away` counts the people absent on a working day; a day off takes nobody away."
  @type day :: %{date: Date.t(), off?: boolean(), away: non_neg_integer()}
  @type week :: %{days: [day()], bars: [bar()]}
  @typedoc "`unshared_birthdays?` says that a coworker's birthday is missing because they do not share it."
  @type t :: %{
          from: Date.t(),
          to: Date.t(),
          month: Date.t() | nil,
          weeks: [week()],
          unshared_birthdays?: boolean()
        }

  @doc "The first and last day of the weeks ahead: five full weeks from the one with `today`."
  @spec window(Date.t()) :: {Date.t(), Date.t()}
  def window(today) do
    from = Date.beginning_of_week(today)
    {from, Date.add(from, 5 * 7 - 1)}
  end

  @doc """
  The months before and after what is shown. Next to `month` they are its neighbours; next to the
  weeks ahead (nil), the nearest months that are not wholly on screen.
  """
  @spec neighbours(Date.t() | nil, Date.t()) :: {Date.t(), Date.t()}
  def neighbours(nil, today) do
    {from, to} = window(today)

    {from |> Date.add(-1) |> Date.beginning_of_month(), to |> Date.add(1) |> Date.beginning_of_month()}
  end

  def neighbours(month, _today), do: {Date.shift(month, month: -1), Date.shift(month, month: 1)}

  @doc "Whether the calendar goes as far as `month`."
  @spec reachable?(Date.t(), Date.t()) :: boolean()
  def reachable?(month, today), do: clamp(month, today) == month

  @doc "`month`, or the nearest one the calendar goes to; nil stays the weeks ahead."
  @spec clamp(Date.t() | nil, Date.t()) :: Date.t() | nil
  def clamp(nil, _today), do: nil

  def clamp(month, today) do
    current = Date.beginning_of_month(today)

    cond do
      Date.before?(month, Date.shift(current, month: -12)) -> Date.shift(current, month: -12)
      Date.after?(month, Date.shift(current, month: 13)) -> Date.shift(current, month: 13)
      true -> month
    end
  end

  @doc "The full weeks that cover `month`, or without one the weeks ahead of `today`."
  @spec build(Ash.Scope.t(), Date.t(), Date.t() | nil) :: t()
  def build(scope, today, month) do
    {from, to} =
      if month,
        do: {Date.beginning_of_week(month), month |> Date.end_of_month() |> Date.end_of_week()},
        else: window(today)

    members =
      Core.list_management_members!(%{status: :active},
        scope: scope,
        load: [:display_name, :shared_birthday]
      )

    entries =
      Enum.sort_by(
        absences(scope, from, to) ++ birthdays(members, from, to) ++ taxes(scope, from, to),
        # The longest of those starting together goes on top, so the bars leave few gaps.
        &{Date.to_gregorian_days(&1.from), -Date.to_gregorian_days(&1.to), &1.title}
      )

    weeks =
      from
      |> Date.range(to)
      |> Enum.chunk_every(7)
      |> Enum.map(&week(&1, entries))

    %{
      from: from,
      to: to,
      month: month,
      weeks: weeks,
      unshared_birthdays?: match?([_, _ | _], members) and Enum.any?(members, &is_nil(&1.shared_birthday))
    }
  end

  defp absences(scope, from, to) do
    %{start_date: from, end_date: to}
    |> Timetracker.list_leave_requests!(
      scope: scope,
      load: [member: [:display_name]],
      query: [
        filter: [status: [in: [:pending, :accepted]], member: [archived_at: [is_nil: true]]],
        select: [:id, :member_id, :starts_on, :ends_on, :status]
      ]
    )
    |> Enum.map(fn request ->
      %{
        id: "leave-#{request.id}",
        kind: request.status,
        title: request.member.display_name,
        short_title: first_name(request.member),
        amount: nil,
        description: nil,
        from: request.starts_on,
        to: request.ends_on,
        member_id: request.member_id,
        # The tab lists the decided requests of one year, that of the month asked for.
        href:
          ManagementNavigation.employee_action_path(:leaves, request.member_id, %{
            miesiac: request.starts_on
          })
      }
    end)
  end

  defp birthdays(members, from, to) do
    for %{shared_birthday: %{day: day, month: month}} = member <- members,
        year <- from.year..to.year,
        date = birthday(year, month, day),
        Date.compare(date, from) != :lt and Date.compare(date, to) != :gt do
      %{
        id: "birthday-#{member.id}-#{year}",
        kind: :birthday,
        title: member.display_name,
        short_title: first_name(member),
        amount: nil,
        description: nil,
        from: date,
        to: date,
        member_id: member.id,
        href: Navigation.employee_path(member.id)
      }
    end
  end

  # The payments of taxes and ZUS on the day each is due, paid ones as well, without those a person
  # set to zero. Until its period ends, the amount includes what the rest of the period typically
  # brings, so it is only approximate, unless a person gave it.
  # The periods follow Polish days, wherever the member is.
  defp taxes(scope, from, to) do
    today = LocalDate.today()

    %{forecast: true, date_from: from, date_to: to}
    |> Finances.list_expected_transactions!(scope: scope, load: [:transactions])
    |> Enum.reject(&ExpectedTransaction.nothing_to_pay?/1)
    |> Enum.map(fn payment ->
      # The key starts with what is paid and for when, as in `vat:2026-11`.
      [kind, period | _owner] = String.split(payment.forecast_key, ":")
      transfer = List.first(payment.transactions)
      name = String.upcase(kind)

      {short_amount, amount} =
        if ExpectedTransaction.amount_entered_by_hand?(payment) or
             Date.before?(period_end(period), today) do
          {whole_money(payment.amount), Format.money(payment.amount)}
        else
          amount = whole_money(payment.amount)
          {"~#{amount}", gettext("approx. %{amount}", amount: amount)}
        end

      %{
        id: "tax-#{payment.id}",
        kind: if(transfer, do: :paid_tax, else: :tax),
        title: name,
        short_title: name,
        amount: short_amount,
        description: "#{payment.description}, #{amount}",
        from: payment.date,
        to: payment.date,
        member_id: nil,
        href:
          InvoicingNavigation.invoicing_index_path(%{
            # Once paid, the list has the transfer instead, in the month of its booking.
            month: if(transfer, do: transfer.booking_date, else: payment.date),
            filter: :transactions,
            subfilter: nil
          })
      }
    end)
  end

  # The last day of a month (`2026-11`) or a quarter (`2026-Q4`).
  defp period_end(<<year::binary-size(4), "-", _rest::binary>> = key) do
    [:monthly, :quarterly]
    |> Enum.flat_map(&Period.of_year(String.to_integer(year), &1))
    |> Enum.find_value(&if(&1.key == key, do: &1.last))
  end

  # A day's bar has no room for the grosze; its description has the exact amount.
  defp whole_money(amount), do: Money.to_string!(Money.abs(amount), fractional_digits: 0, minimum_grouping_digits: 1)

  defp first_name(member), do: member.display_name |> String.split() |> hd()

  # Someone born on 29 February celebrates on the 28th when the year has no 29th.
  defp birthday(year, month, day) do
    first = Date.new!(year, month, 1)
    %{first | day: min(day, Date.days_in_month(first))}
  end

  defp week([monday | _] = dates, entries) do
    sunday = List.last(dates)
    entries = Enum.filter(entries, &overlaps?(&1, monday, sunday))

    %{days: Enum.map(dates, &day(&1, entries)), bars: bars(entries, monday, sunday)}
  end

  defp day(date, entries) do
    off? = LocalDate.working_day(date) != date

    away =
      if off?,
        do: 0,
        else:
          entries
          |> Enum.filter(&(&1.kind in [:accepted, :pending] and overlaps?(&1, date, date)))
          |> Enum.uniq_by(& &1.member_id)
          |> length()

    %{date: date, off?: off?, away: away}
  end

  # Each bar takes the first lane that is free from its first day.
  defp bars(entries, monday, sunday) do
    {bars, _taken} =
      Enum.map_reduce(entries, %{}, fn entry, taken ->
        first = [entry.from, monday] |> Enum.max(Date) |> Date.day_of_week()
        last = [entry.to, sunday] |> Enum.min(Date) |> Date.day_of_week()
        lane = Enum.find(1..(map_size(taken) + 1), &(Map.get(taken, &1, 0) < first))

        bar = %{
          entry: entry,
          lane: lane,
          first: first,
          last: last,
          starts?: Date.compare(entry.from, monday) != :lt,
          ends?: Date.compare(entry.to, sunday) != :gt
        }

        {bar, Map.put(taken, lane, last)}
      end)

    bars
  end

  defp overlaps?(entry, from, to), do: Date.compare(entry.from, to) != :gt and Date.compare(entry.to, from) != :lt
end
