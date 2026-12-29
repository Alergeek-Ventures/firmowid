defmodule Mix.Tasks.Reconciliation.Evaluate do
  @shortdoc "Replays history against the real matching pass and reports what it links"

  @moduledoc """
  Measures how well Firmowid links bank transactions to invoices, on what really happened in a copy
  of a database.

      mix reconciliation.evaluate
      mix reconciliation.evaluate --from 2026-07-01 --until 2026-10-01
      mix reconciliation.evaluate --delay-payments 14 --details /tmp/links.tsv

  It empties the matching tables, lets the records arrive hour by hour as they once did, runs the
  matching that production runs (`match_organization/2`) at the end of each such hour, and compares
  what it linked with what people and earlier versions decided. It holds no matching rule of its own,
  so a later version is measured by running the same command on it. For a pair the pass did not link it
  asks the matching code which rule kept it (`Mix.Tasks.Reconciliation.Evaluate.Proposals`).

  The day a new rule starts on is ignored (`Firmowid.Invoicing.Matching.StartDate`): a replay shows what
  the rules of today would have done all along.

  Hours in which nothing arrived and nothing was decided are left out. A rule that waits for time to
  pass therefore acts in the next hour in which something happened.

  The copy is named only by `RECONCILIATION_DATABASE_URL`: a `postgresql` URL with the user, the
  password, the host `127.0.0.1`, the port and the database. It has to be on this machine and cannot
  have the name of the configured database.

  ## Options

    * `--from`, `--until` report only links whose transaction arrived from the first day to the day
      before the second, in Polish time. The replay always starts with the first record, and stops
      at `--until`. A pair both sides of which were there by then counts as not linked, also when
      history linked it only later, unless the pass linked it before `--until`. No proposal is
      measured for such a pair that was not linked.
    * `--organization` names one organization by its id and can repeat; all of them by default.
    * `--delay-payments`, `--delay-invoices` make every transaction, or every invoice, arrive that many
      times 24 hours late. A decision of history then waits until both sides exist. It shows what is
      linked while the right partner is not there yet.
    * `--unnamed-groups` also links the groups of payments that no title names, which production does not
      (`Firmowid.Invoicing.Matching.JointPayment`).
    * `--details` names a file for one row per link, with record ids, that only you can read. For a
      pair the pass did not link, `score`, `kept_by` and `features` are those of the pair just before
      history linked it. Rows of a copy of production never go to this public repository, so the file
      cannot be inside it.

  ## What the copy goes through

  Everything happens in one database transaction, on the only connection there is, and it is always
  rolled back. No application process runs: Oban only stores jobs, in that same transaction, Ash
  sends no notifications, and every HTTP request made with Req is refused. Exchange rates come
  from the copy, a day without them taking those of the nearest day. The clock of matching is the end
  of the replayed hour, so an invoice dated after it gets the rate of the day before, as in production.
  KSeF's answer about a collective identifier is known from the start when the copy has it; otherwise
  the identifier stays unresolved, as when KSeF cannot be reached.

  How the times of the past are read, and where they are only approximate, is described in
  `Mix.Tasks.Reconciliation.Evaluate.History`; how the verdicts are given, in
  `Mix.Tasks.Reconciliation.Evaluate.Report`.
  """

  use Mix.Task

  alias Firmowid.Currencies.Converter
  alias Firmowid.Currencies.DatabaseCache
  alias Firmowid.Currencies.ExchangeRate
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.LocalDate
  alias Firmowid.Repo
  alias Firmowid.SystemActor
  alias Mix.Tasks.Reconciliation.Evaluate.History
  alias Mix.Tasks.Reconciliation.Evaluate.Replay
  alias Mix.Tasks.Reconciliation.Evaluate.Report

  @requirements ["app.config"]

  @switches [
    from: :string,
    until: :string,
    organization: :keep,
    delay_payments: :integer,
    delay_invoices: :integer,
    unnamed_groups: :boolean,
    details: :string
  ]

  @variable "RECONCILIATION_DATABASE_URL"
  @this_machine ["127.0.0.1", "localhost"]
  # `URI.decode/1` raises on one with a message that repeats what it was given.
  @broken_escape ~r/%(?![0-9A-Fa-f]{2})/

  @day 24 * 60 * 60

  @impl Mix.Task
  def run(args) do
    {options, []} = OptionParser.parse!(args, strict: @switches)
    # Only Mix runs this module.
    # credo:disable-for-next-line Credo.Check.Warning.MixEnv
    if Mix.env() != :dev, do: Mix.raise("Run it in development, on a copy of the data")

    delays = %{
      payments: delay(options, :delay_payments),
      invoices: delay(options, :delay_invoices)
    }

    range = %{from: midnight(options[:from]), until: midnight(options[:until])}
    details = if path = options[:details], do: create_private(path)
    Application.put_env(:firmowid, :unnamed_groups, Keyword.get(options, :unnamed_groups, false))
    start(copy(), delays)

    {microseconds, {evaluations, differing}} =
      :timer.tc(fn -> evaluate(Keyword.get_values(options, :organization), delays, range) end)

    judged = Enum.map(evaluations, &Report.judge(&1, range))
    if details, do: File.write!(details, Report.details(judged))

    Mix.shell().info(Report.text(judged, options, differing))
    # Not a part of the report, which is the same in every run.
    IO.puts(:stderr, "Replayed in #{div(microseconds, 1_000_000)} s")
  end

  defp delay(options, name) do
    days = Keyword.get(options, name, 0)
    if days < 0, do: Mix.raise("A delay cannot be negative")
    days * @day
  end

  # Before the replay, so that a wrong path does not cost its time.
  # sobelow_skip ["Traversal.FileModule"]
  # The path is an argument of whoever runs the command on their own machine.
  defp create_private(path) do
    path = Path.expand(path)

    if String.starts_with?(path, File.cwd!() <> "/"),
      do: Mix.raise("--details holds ids of the copy and cannot be a file of this repository")

    if File.exists?(path) and not File.regular?(path),
      do: Mix.raise("--details names something that is not a regular file")

    File.touch!(path)
    File.chmod!(path, 0o600)
    path
  end

  @doc """
  What production runs every hour for an organization (`Firmowid.Invoicing.Workers.MatchingWorker`).
  `now` is the end of the replayed hour; `Firmowid.LocalDate` already tells that time. Returns what
  failed, for the report.
  """
  @spec match_organization(Ash.UUID.t(), DateTime.t()) :: [InvoiceMatching.PassError.t()]
  def match_organization(organization_id, _now) do
    scope = InvoiceMatching.matcher_scope(organization_id)

    results = [
      InvoiceMatching.match_cost_invoices(scope),
      InvoiceMatching.match_sales_invoices(scope)
    ]

    for {:error, error} <- results, do: error
  end

  defp evaluate(chosen, delays, range) do
    replay = fn ->
      lettered = organizations(chosen)
      organization_ids = Enum.map(lettered, &elem(&1, 1))

      histories =
        for {letter, id} <- lettered, do: id |> History.load(delays) |> Map.put(:letter, letter)

      Replay.hide(organization_ids)

      evaluations =
        for history <- histories,
            do: Map.merge(history, Replay.run(history, &match_organization/2, range.until))

      Repo.rollback({:replayed, {evaluations, Replay.differing_tables(organization_ids)}})
    end

    # It spans all companies of a copy nobody else uses, and is never committed.
    # credo:disable-for-next-line Checks.RequireTransactionTenant
    {:error, {:replayed, result}} = Repo.transaction(replay, timeout: :infinity)
    result
  end

  # Lettered in the order they were created, so a report names none of them.
  defp organizations(chosen) do
    chosen = Enum.map(chosen, &Ecto.UUID.cast!/1)
    %{rows: rows} = Repo.query!("select id::text from organizations order by inserted_at, id")
    all = Enum.with_index(rows, fn [id], index -> {letter(index), id} end)

    if chosen -- List.flatten(rows) != [], do: Mix.raise("The copy has no such organization")
    if chosen == [], do: all, else: Enum.filter(all, fn {_letter, id} -> id in chosen end)
  end

  # A to Z, then AA, AB and so on.
  defp letter(index) when index < 26, do: <<?A + index>>
  defp letter(index), do: letter(div(index, 26) - 1) <> letter(rem(index, 26))

  # The connection options of the copy. Ecto does not get the URL: its message about a malformed one
  # repeats it with the password, and a query string would override the options of `start/1`.
  defp copy do
    url = System.get_env(@variable) || Mix.raise("Name the copy to replay in #{@variable}")

    with false <- url =~ @broken_escape,
         {:ok, %URI{scheme: "postgresql", query: nil, fragment: nil, path: "/" <> database} = uri}
         when database != "" <- URI.new(url),
         [username, password] <- String.split(uri.userinfo || "", ":", parts: 2) do
      copy = [
        hostname: uri.host,
        port: uri.port || 5432,
        username: URI.decode(username),
        password: URI.decode(password),
        database: URI.decode(database)
      ]

      refuse_other_databases(copy)
      copy
    else
      _malformed ->
        Mix.raise("#{@variable} is not a postgresql URL of a database on 127.0.0.1, without parameters")
    end
  end

  # The replay locks every row it hides until it ends, which nobody may do to a database in use.
  defp refuse_other_databases(copy) do
    if copy[:hostname] not in @this_machine, do: Mix.raise("The copy must be on this machine")

    # By name alone, since one server answers to many spellings of its host.
    if Repo.config()[:database] == copy[:database],
      do: Mix.raise("#{@variable} names the configured database, not a copy")
  end

  defp midnight(nil), do: nil

  defp midnight(day), do: day |> Date.from_iso8601!() |> LocalDate.start_of() |> DateTime.to_unix()

  defp start(copy, delays) do
    # Queries of a copy of production stay out of the output.
    Logger.configure(level: :error)

    Req.default_options(adapter: &refuse_request/1, retry: false)
    Application.put_env(:ex_money, :auto_start_exchange_rate_service, false)
    Application.put_env(:ash, :missed_notifications, :ignore)
    Application.put_env(:firmowid, :ignore_matching_start_dates, true)

    # A second connection would write outside the transaction that is rolled back.
    # Parallel workers return rows in any order.
    parameters = [jit: "off", max_parallel_workers_per_gather: "0"]

    repo = [
      pool_size: 1,
      log: false,
      show_sensitive_data_on_connection_error: false,
      parameters: parameters
    ]

    configured = Keyword.delete(Application.fetch_env!(:firmowid, Repo), :url)
    Application.put_env(:firmowid, Repo, configured |> Keyword.merge(copy) |> Keyword.merge(repo))

    {:ok, _started} = Application.ensure_all_started([:ash_postgres, :cachex, :ex_money, :oban])
    {:ok, _pid} = Repo.start_link()
    {:ok, _pid} = Cachex.start_link(:currencies)

    {:ok, _pid} =
      Oban.start_link(
        repo: Repo,
        prefix: "oban",
        testing: :manual,
        notifier: Oban.Notifiers.Isolated
      )

    use_stored_rates(delays)
    refuse_ksef()
  end

  # The callers get what they get when the network is down.
  defp refuse_request(request), do: {request, RuntimeError.exception("The replay makes no requests")}

  # Matching asks KSeF about an unknown collective identifier with a token from this cache. Without one it
  # would renew the session, which reads a stored secret in another process, and so on a connection there
  # is none of. A made-up token takes it straight to the request, which is refused like any other.
  defp refuse_ksef do
    {:ok, _pid} = Cachex.start_link(:ksef)
    %{rows: rows} = Repo.query!("select id::text from organizations")
    for [id] <- rows, do: Cachex.put!(:ksef, {:access_token, id}, "none")
  end

  defp use_stored_rates(delays) do
    actor = %SystemActor{org_id: nil, role: :exchange_rate_cache}

    rates =
      for %{cache_date: day, rates: rates} <- ExchangeRate.read!(actor: actor),
          do: {day, DatabaseCache.convert_rates_to_decimal(rates)}

    if rates == [], do: Mix.raise("The copy has no exchange rates")
    Application.put_env(:firmowid, Converter, rates_provider: :api)

    # The clock of a late run passes today by as much as its records are late. A day that is not here
    # would be read from the database by another process, which has no connection.
    last = Date.add(Date.utc_today(), div(max(delays.payments, delays.invoices), @day))

    for date <- Date.range(~D[2000-01-01], last) do
      {_day, nearest} =
        Enum.min_by(rates, fn {day, _rates} -> {abs(Date.diff(day, date)), Date.to_erl(day)} end)

      Cachex.put!(:currencies, date, nearest)
    end
  end
end
