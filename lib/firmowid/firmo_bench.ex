defmodule Firmowid.FirmoBench do
  @moduledoc """
  Simulates the first quarter of 2026 of a made-up sole trader, to score whoever decides when to
  invoice and when to pay VAT and ZUS.

  A seed fixes everything that happens to the company (jobs, prices, how late clients pay), so
  the same decisions always give the same result. VAT and ZUS follow the days the jobs were
  done, so holding an invoice back avoids no tax.

  `net` alone does not tell a good decision from a bad one: interest too small to be charged
  makes a late payment free, so read it together with `late`. Neither shows an invoice issued
  late: that costs nothing as long as the cash covers what is due.

  A proof of concept: nothing calls it. Clients, prices and delays are invented. Costs and
  income tax are left out, and what was due for December counts as paid.
  """

  alias Firmowid.Taxes.Forecast.Rates
  alias Firmowid.Taxes.Forecast.Vat
  alias Firmowid.Taxes.Forecast.Zus

  @first_day ~D[2026-01-01]
  @last_day ~D[2026-03-31]
  @opening_cash Decimal.new(5000)
  @vat_rate Decimal.new("0.23")

  # Days from the invoice to the client's payment.
  @clients [{"A", 7..14}, {"B", 7..14}, {"C", 45..75}]
  @job_days 1..28
  # Net prices in hundreds of złoty.
  @prices 40..90

  @trader %{income_tax: :lump_sum, social_insurance: :full, voluntary_sickness: false}
  @accident_rate Decimal.new("1.67")

  # Yearly interest on arrears, 11% until 4 March 2026 (M.P. 2025 poz. 1252,
  # https://eli.gov.pl/api/acts/MP/2025/1252/text/I/M20251252.pdf) and 10.5% from 5 March (M.P.
  # 2026 poz. 269, https://api.sejm.gov.pl/eli/acts/MP/2026/269/text.pdf). ZUS charges the same
  # (art. 23 ust. 1 of the social insurance system act).
  @old_rate Decimal.new("0.11")
  @old_rate_until ~D[2026-03-04]
  @new_rate Decimal.new("0.105")

  # Tax interest up to this amount is not charged (art. 54 § 1 pkt 5 of the Tax Ordinance,
  # https://podatki.gov.pl/narzedzia/kalkulator-odsetek-za-zwloke-od-zaleglosci-podatkowych-oraz-oplaty-prolongacyjnej).
  @free_vat_interest Decimal.new("8.70")

  @type job :: %{
          id: String.t(),
          client: String.t(),
          date: Date.t(),
          net: Decimal.t(),
          vat: Decimal.t(),
          gross: Decimal.t()
        }
  @type due_id :: {:vat | :zus, period :: String.t()}
  @type due :: %{id: due_id(), amount: Decimal.t(), due_date: Date.t()}

  @typedoc "What a strategy sees on a day: no future jobs and no payment delays."
  @type observation :: %{date: Date.t(), cash: Decimal.t(), jobs: [job()], dues: [due()]}
  @type action :: {:issue, job_id :: String.t()} | {:pay, due_id()}
  @type strategy :: (observation() -> [action()])

  @type event ::
          {:issued | :received, job_id :: String.t()} | {:paid, due_id()} | {:rejected, term()}
  @type result :: %{
          net: Decimal.t(),
          cash: Decimal.t(),
          receivables: Decimal.t(),
          dues: Decimal.t(),
          interest: Decimal.t(),
          late: non_neg_integer(),
          log: [%{date: Date.t(), event: event(), amount: Decimal.t()}]
        }

  @doc """
  Plays the quarter of `seed` with `strategy`, asked once a day for its actions.

    * `net` is `cash` with `receivables` (invoices not paid yet), less `dues` (unpaid VAT and
      ZUS, March included) and the `interest` on them.
    * `late` counts the dues paid after their day or overdue at the end.
    * `log` has every event in order with what it changed in cash. An action that is unknown,
      repeated or not affordable changes nothing and is logged as rejected.
  """
  @spec run(integer(), strategy()) :: result()
  def run(seed, strategy) do
    world = world(seed)
    state = %{cash: @opening_cash, issued: %{}, paid: %{}, log: []}

    @first_day
    |> Date.range(@last_day)
    |> Enum.reduce(state, fn date, state ->
      state = receive_payments(state, world, date)

      %{
        date: date,
        cash: state.cash,
        jobs: open_jobs(state, world, date),
        dues: open_dues(state, world, date)
      }
      |> strategy.()
      |> Enum.reduce(state, &act(&1, &2, world, date))
    end)
    |> result(world)
  end

  @doc "The strategies to compare: doing nothing, the sensible one, and living on unpaid dues."
  @spec strategies() :: [{atom(), strategy()}]
  def strategies do
    [
      passive: fn _observation -> [] end,
      sensible: &(issue_all(&1) ++ pay_on_the_day(&1)),
      office_credit: &issue_all/1
    ]
  end

  @doc "A text table of all strategies for `seed`, followed by the log of the sensible one."
  @spec report(integer()) :: String.t()
  def report(seed) do
    results = for {name, strategy} <- strategies(), do: {name, run(seed, strategy)}
    columns = [:net, :cash, :receivables, :dues, :interest]

    rows =
      for {name, result} <- results do
        [name | Enum.map(columns, &money(result[&1]))] ++ [result.late]
      end

    table = Enum.map([[:strategy | columns] ++ [:late] | rows], &row/1)

    log =
      for %{date: date, event: {name, subject}, amount: amount} <- results[:sensible].log do
        row(["#{date} #{name}", money(amount), subject(subject)])
      end

    Enum.join(
      ["Seed #{seed}, #{@first_day} to #{@last_day}, PLN", ""] ++ table ++ ["", "sensible"] ++ log,
      "\n"
    )
  end

  defp issue_all(%{jobs: jobs}), do: Enum.map(jobs, &{:issue, &1.id})

  defp pay_on_the_day(%{dues: dues, date: date}), do: for(due <- dues, due.due_date == date, do: {:pay, due.id})

  # Everything random is drawn here, before the first decision, so no action can shift it.
  defp world(seed) do
    draws = for month <- 1..3, client <- @clients, do: {month, client}

    {jobs, _random} =
      Enum.map_reduce(draws, :rand.seed_s(:exsss, seed), fn {month, {client, delays}}, random ->
        {day, random} = draw(@job_days, random)
        {price, random} = draw(@prices, random)
        {delay, random} = draw(delays, random)
        date = Date.new!(2026, month, day)
        net = Decimal.new(price * 100)
        vat = Decimal.mult(net, @vat_rate)

        {%{
           id: "#{client}#{month}",
           client: client,
           date: date,
           net: net,
           vat: vat,
           gross: Decimal.add(net, vat),
           delay: delay
         }, random}
      end)

    %{jobs: jobs, dues: dues(jobs)}
  end

  defp draw(first..last//1, random) do
    {position, random} = :rand.uniform_s(last - first + 1, random)
    {first + position - 1, random}
  end

  defp dues(jobs) do
    vat =
      jobs
      |> Enum.map(&%{side: :output, amount: &1.vat, date: &1.date})
      |> Vat.forecast(:monthly, 2026)

    zus =
      jobs
      |> Enum.map(&%{side: :revenue, amount: &1.net, date: &1.date})
      |> Zus.contributions(@trader, @accident_rate, 2026)
      |> Zus.forecast("trader")

    for due <- vat ++ zus, not Date.after?(due.period_end, @last_day) do
      %{
        id: {due.kind, due.period},
        amount: due.amount,
        due_date: due.due_date,
        period_end: due.period_end
      }
    end
  end

  defp receive_payments(state, world, date) do
    for job <- world.jobs, payment_date(state, job) == date, reduce: state do
      state -> record(state, date, {:received, job.id}, job.gross)
    end
  end

  defp payment_date(%{issued: issued}, %{id: id, delay: delay}) do
    case issued do
      %{^id => date} -> Date.add(date, delay)
      _ -> nil
    end
  end

  defp open_jobs(state, world, date) do
    for job <- world.jobs,
        not Date.after?(job.date, date),
        not is_map_key(state.issued, job.id) do
      Map.delete(job, :delay)
    end
  end

  defp open_dues(state, world, date) do
    for due <- world.dues,
        Date.before?(due.period_end, date),
        not is_map_key(state.paid, due.id) do
      Map.delete(due, :period_end)
    end
  end

  defp act({:issue, id} = action, state, world, date) do
    if Enum.any?(open_jobs(state, world, date), &(&1.id == id)) do
      record(put_in(state.issued[id], date), date, {:issued, id}, Decimal.new(0))
    else
      reject(state, date, action)
    end
  end

  defp act({:pay, id} = action, state, world, date) do
    with %{} = due <- Enum.find(open_dues(state, world, date), &(&1.id == id)),
         total = Decimal.add(due.amount, interest(due, date)),
         false <- Decimal.gt?(total, state.cash) do
      record(put_in(state.paid[id], date), date, {:paid, id}, Decimal.negate(total))
    else
      _unknown_or_not_affordable -> reject(state, date, action)
    end
  end

  defp act(action, state, _world, date), do: reject(state, date, action)

  defp reject(state, date, action), do: record(state, date, {:rejected, action}, Decimal.new(0))

  defp record(state, date, event, amount) do
    %{
      state
      | cash: Decimal.add(state.cash, amount),
        log: [%{date: date, event: event, amount: amount} | state.log]
    }
  end

  defp result(state, world) do
    unpaid = Enum.reject(world.dues, &is_map_key(state.paid, &1.id))

    receivables =
      for job <- world.jobs,
          payment_date = payment_date(state, job),
          Date.after?(payment_date, @last_day),
          do: job.gross

    receivables = sum(receivables)
    dues = sum(Enum.map(unpaid, & &1.amount))
    interest = sum(Enum.map(unpaid, &interest(&1, @last_day)))

    %{
      net: state.cash |> Decimal.add(receivables) |> Decimal.sub(dues) |> Decimal.sub(interest),
      cash: state.cash,
      receivables: receivables,
      dues: dues,
      interest: interest,
      late: Enum.count(world.dues, &Date.after?(Map.get(state.paid, &1.id, @last_day), &1.due_date)),
      log: Enum.reverse(state.log)
    }
  end

  # Interest runs from the day after the due date to the day of payment. The amount too small to
  # charge is judged after rounding to a full złoty.
  defp interest(%{id: {kind, _period}, amount: amount, due_date: due_date}, date) do
    days = max(Date.diff(date, due_date), 0)
    old_days = @old_rate_until |> Date.diff(due_date) |> max(0) |> min(days)

    interest =
      @old_rate
      |> Decimal.mult(old_days)
      |> Decimal.add(Decimal.mult(@new_rate, days - old_days))
      |> Decimal.mult(amount)
      |> Decimal.div(365)
      |> Decimal.round(0, :half_up)

    if Decimal.gt?(interest, free_interest(kind)), do: interest, else: Decimal.new(0)
  end

  defp free_interest(:vat), do: @free_vat_interest

  # 1% of the minimum wage (art. 23 ust. 1a of the social insurance system act,
  # https://sip.lex.pl/akty-prawne/dzu-dziennik-ustaw/system-ubezpieczen-spolecznych-16831915/art-23).
  defp free_interest(:zus), do: Decimal.div(Rates.for_year(2026).minimum_wage, 100)

  defp sum(amounts), do: Enum.reduce(amounts, Decimal.new(0), &Decimal.add/2)

  defp money(amount), do: amount |> Decimal.round(2) |> Decimal.to_string(:normal)

  defp subject({kind, period}), do: "#{kind} #{period}"
  defp subject(job_id), do: job_id

  defp row([first | cells]) do
    String.pad_trailing("#{first}", 20) <> Enum.map_join(cells, &String.pad_leading("#{&1}", 13))
  end
end
