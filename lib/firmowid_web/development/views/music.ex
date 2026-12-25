defmodule FirmowidWeb.Development.Views.Music do
  @moduledoc """
  Development-only prototype that plays a month of bank transactions: income as melody, costs as
  bass, and an ending that resolves only when the month is closed.

  Only listening can show whether a month sounds like something. The cells of the days are the
  score the page's hook plays. The page's route exists only in the development environment.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Analysis
  alias Firmowid.Analysis.OwnAccounts
  alias Firmowid.Currencies.Converter
  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Finances.TransactionDirection
  alias Firmowid.LocalDate
  alias FirmowidWeb.Analysis.Utilities.Periods

  @guide_path "/development"

  # Two octaves of a five-note scale.
  @top_step 9

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.ash_scope
    today = LocalDate.today()
    current = Date.beginning_of_month(today)
    previous = Date.shift(current, month: -1)

    score = previous |> transactions(today, scope) |> score()

    months =
      for month <- Analysis.period_summary({previous, current}, [], scope).months do
        days =
          for date <- Date.range(month.month, Date.end_of_month(month.month)),
              do: day(date, score, today)

        %{first: month.month, closed?: month.closed?, days: days}
      end

    {:ok, assign(socket, page_title: "Muzyka miesiąca", guide_path: @guide_path, months: months)}
  end

  # Money that only moved between the company's own accounts or currencies is no income or cost.
  defp transactions(from, to, scope) do
    own_accounts = OwnAccounts.load(scope)

    %{date_from: from, date_to: to}
    |> Finances.list_transactions!(scope: scope, load: [:bank_account, :entity_tags])
    |> Enum.reject(fn transaction ->
      OwnAccounts.transfer?(transaction, own_accounts) or
        Enum.any?(transaction.entity_tags, &(&1.kind == :internal))
    end)
  end

  defp day(date, score, today) do
    notes = Map.get(score, date, %{income: nil, expense: nil})

    Map.merge(notes, %{
      date: date,
      weekend?: Date.day_of_week(date) > 5,
      future?: Date.after?(date, today)
    })
  end

  @doc """
  The notes of each day with money moved: a step from 0 to 9 for its income and one for its costs.

  The month's largest day of a side is 9, and each halving is one step lower, so steps do not
  compare income with costs, or months with each other.
  """
  @spec score([Transaction.t()]) :: %{
          Date.t() => %{income: 0..9 | nil, expense: 0..9 | nil}
        }
  def score(transactions) do
    sums =
      transactions
      |> Enum.group_by(&{&1.booking_date, TransactionDirection.direction(&1)}, &pln/1)
      |> Map.new(fn {day_side, amounts} ->
        {day_side, amounts |> Enum.reduce(&Decimal.add/2) |> Decimal.to_float()}
      end)
      |> Map.reject(fn {_day_side, sum} -> sum == 0 end)

    peaks =
      sums
      |> Enum.group_by(
        fn {{date, side}, _sum} -> {Date.beginning_of_month(date), side} end,
        &elem(&1, 1)
      )
      |> Map.new(fn {month_side, day_sums} -> {month_side, Enum.max(day_sums)} end)

    Enum.reduce(sums, %{}, fn {{date, side}, sum}, score ->
      peak = Map.fetch!(peaks, {Date.beginning_of_month(date), side})
      step = max(0, @top_step - round(:math.log2(peak / sum)))

      score
      |> Map.put_new(date, %{income: nil, expense: nil})
      |> put_in([date, side], step)
    end)
  end

  defp pln(%{amount: amount, booking_date: date}) do
    amount
    |> Money.to_decimal()
    |> Decimal.abs()
    |> Converter.normalize_amount_to_pln(to_string(Money.to_currency_code(amount)), date)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex w-full max-w-4xl flex-col gap-10 p-8 max-md:px-0">
      <header class="flex flex-col items-start gap-2">
        <.link navigate={@guide_path} kind="text">← Development</.link>
        <h1 class="text-2xl font-medium">Muzyka miesiąca</h1>
        <p class="text-sm text-grey-700">{@current_org.display_name}</p>
      </header>

      <section
        :for={month <- @months}
        id={"month-#{month.first}"}
        phx-hook=".MonthMusic"
        data-closed={to_string(month.closed?)}
        class="flex flex-col gap-3"
      >
        <div class="flex items-center justify-between gap-4">
          <h2 class="text-base font-medium">{Periods.month_name(month.first, "LLLL y")}</h2>
          <.button type="button" size="small" variant="outline"><span data-label>Odtwórz</span></.button>
        </div>
        <div class="flex gap-px rounded-md bg-white p-3">
          <div
            :for={day <- month.days}
            data-day={day.date.day}
            data-income={day.income}
            data-expense={day.expense}
            data-weekend={day.weekend?}
            data-future={day.future?}
            class="flex min-w-0 flex-1 flex-col rounded-xs data-future:opacity-30 data-playing:bg-grey-200 data-weekend:bg-grey-50 data-playing:data-weekend:bg-grey-200"
          >
            <div class="flex h-16 items-end">
              <div :if={day.income} class="w-full bg-teal-500" style={bar(day.income)}></div>
            </div>
            <div class="h-16 border-t border-grey-300">
              <div :if={day.expense} class="w-full bg-rust-500" style={bar(day.expense)}></div>
            </div>
            <span class="text-center text-xs text-grey-600 max-sm:hidden">{day.date.day}</span>
          </div>
        </div>
      </section>
    </div>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".MonthMusic">
      const DAY = 0.6;
      const ENDING = 2;
      const C3 = 130.81;
      const SEMITONES = [0, 2, 4, 7, 9];

      const pitch = (base, step) =>
        base * 2 ** (Math.floor(step / 5) + SEMITONES[step % 5] / 12);

      // Rises and fades instead of starting and stopping at once, which would click.
      function note(ctx, out, type, frequency, at, length, loudness) {
        const oscillator = ctx.createOscillator();
        const envelope = ctx.createGain();
        oscillator.type = type;
        oscillator.frequency.value = frequency;
        envelope.gain.setValueAtTime(0, at);
        envelope.gain.linearRampToValueAtTime(loudness, at + 0.01);
        envelope.gain.exponentialRampToValueAtTime(0.0001, at + length);
        oscillator.connect(envelope).connect(out);
        oscillator.start(at);
        oscillator.stop(at + length);
      }

      // Schedules the whole month in any audio context, live or offline, and returns when it ends.
      function schedule(ctx, days, closed, start) {
        const out = ctx.createGain();
        out.gain.value = 0.3;
        out.connect(ctx.destination);
        const loudness = (step) => 0.2 + (0.8 * step) / 9;

        days.forEach(({ income, expense, weekend }, index) => {
          const at = start + index * DAY;
          if (income !== null) note(ctx, out, "sine", pitch(4 * C3, income), at, 0.55, loudness(income));
          // The larger the cost, the lower: from two octaves up down to C3, which laptops still play.
          if (expense !== null) note(ctx, out, "triangle", pitch(C3, 9 - expense), at, 0.58, loudness(expense));
          if (!weekend) note(ctx, out, "square", 1800, at, 0.03, 0.03);
        });

        const end = start + days.length * DAY;
        const chord = closed ? [0, 4, 7] : [2, 7, 9];
        for (const semitone of chord) note(ctx, out, "triangle", 2 * C3 * 2 ** (semitone / 12), end, ENDING, 0.5);
        return end + ENDING;
      }

      // The row that plays now; there is at most one.
      let playing = null;

      export default {
        mounted() {
          this.button = this.el.querySelector("button");
          this.button.addEventListener("click", () => {
            const again = playing === this;
            playing?.stop();
            if (!again) this.play();
          });
        },
        destroyed() {
          if (playing === this) this.stop();
        },
        play() {
          const cells = [...this.el.querySelectorAll("[data-day]:not([data-future])")];
          const step = (value) => (value === undefined ? null : Number(value));
          const days = cells.map(({ dataset }) => ({
            income: step(dataset.income),
            expense: step(dataset.expense),
            weekend: "weekend" in dataset,
          }));

          this.ctx = new AudioContext();
          playing = this;
          this.label("Stop");
          const start = this.ctx.currentTime + 0.1;
          const end = schedule(this.ctx, days, this.el.dataset.closed === "true", start);

          const follow = () => {
            const now = this.ctx.currentTime;
            if (now >= end) return this.stop();
            this.mark(cells[Math.floor((now - start) / DAY)]);
            this.frame = requestAnimationFrame(follow);
          };
          follow();
        },
        stop() {
          cancelAnimationFrame(this.frame);
          this.ctx.close();
          this.mark(null);
          this.label("Odtwórz");
          playing = null;
        },
        mark(cell) {
          if (cell === this.marked) return;
          this.marked?.removeAttribute("data-playing");
          cell?.setAttribute("data-playing", "");
          this.marked = cell;
        },
        label(text) {
          this.button.querySelector("[data-label]").textContent = text;
        },
      };
    </script>
    """
  end

  defp bar(step), do: "height: #{(step + 1) * 10}%"
end
