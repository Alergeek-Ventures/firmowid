# Runs the exam. See README.md.
#
#   mix run --no-start bench/firmo_exam/run.exs --check
#   mix run --no-start bench/firmo_exam/run.exs --model openai/gpt-6-luna --attempts 8 --out results.jsonl
#   mix run --no-start bench/firmo_exam/run.exs --model claude-code:claude-sonnet-5-5 --attempts 8 --out results.jsonl

alias Ecto.Adapters.SQL.Sandbox
alias FirmoExam.Attempt
alias FirmoExam.Check
alias FirmoExam.Company
alias FirmoExam.Tasks
alias Firmowid.Repo

for file <- ~w(company tasks changes claude_code attempt check),
    do: Code.require_file("#{file}.exs", __DIR__)

{options, []} =
  OptionParser.parse!(System.argv(),
    strict: [
      model: :string,
      attempts: :integer,
      first: :integer,
      task: :keep,
      out: :string,
      parallel: :integer,
      check: :boolean
    ]
  )

# A database of its own, since every run deletes the company and writes it again.
repo = Application.fetch_env!(:firmowid, Repo)

if Mix.env() != :dev or URI.parse(repo[:url]).host != "localhost",
  do: raise("The exam runs only in development, on the local database server.")

url = repo[:url] |> URI.parse() |> Map.put(:path, "/firmowid_exam") |> URI.to_string()
repo = Keyword.put(repo, :url, url)
Application.put_env(:firmowid, Repo, repo)
Logger.configure(level: :error)
Repo.__adapter__().storage_up(Repo.config())
{:ok, _migrations, _apps} = Ecto.Migrator.with_repo(Repo, &Ecto.Migrator.run(&1, :up, all: true))

parallel = Keyword.get(options, :parallel, 5)

# Transactions that never commit; a query may wait for another attempt that holds the same record.
# Also jobs that wait instead of e-mailing, calling KSeF or a model.
Application.put_env(
  :firmowid,
  Repo,
  Keyword.merge(repo, pool: Sandbox, pool_size: parallel + 3, timeout: to_timeout(minute: 15))
)

oban = Application.fetch_env!(:firmowid, Oban)
Application.put_env(:firmowid, Oban, Keyword.put(oban, :testing, :manual))
Application.put_env(:firmowid, :start_gocardless_token_manager, false)
{:ok, _apps} = Application.ensure_all_started(:firmowid)
Logger.configure(level: :error)

Company.rebuild!()
Sandbox.mode(Repo, :manual)

if options[:check] do
  Check.run!()
else
  model = Keyword.fetch!(options, :model)
  attempts = Keyword.get(options, :attempts, 1)
  first = Keyword.get(options, :first, 1)
  chosen = Keyword.get_values(options, :task)
  tasks = Enum.filter(Tasks.all(), &(chosen == [] or &1.key in chosen))
  # A result names the commit it comes from, so nothing may differ from it.
  {"", 0} = System.cmd("git", ["status", "--porcelain"])
  {commit, 0} = System.cmd("git", ["rev-parse", "HEAD"])

  # A file of its own for every run: two runs in one file would count as one longer run.
  out = File.open!(Keyword.fetch!(options, :out), [:write, :exclusive, :utf8])

  origin = %{date: Date.utc_today(), commit: String.trim(commit)}

  # A provider's failure is not the model's: such an attempt runs again on the untouched company.
  run = fn run, task, number, tries ->
    record = Attempt.run(task, model, number)

    cond do
      record.error in [nil, ":max_iterations_reached"] ->
        Map.put(record, :tries, tries)

      tries < 3 ->
        IO.puts("retry #{task.key} #{number}: #{String.slice(record.error, 0, 200)}")
        run.(run, task, number, tries + 1)

      true ->
        IO.puts("NO RESULT #{task.key} #{number}: #{String.slice(record.error, 0, 200)}")
        nil
    end
  end

  # Attempts at one task change the same rows, so they run one after another.
  tasks
  |> Task.async_stream(
    fn task ->
      for number <- first..(first + attempts - 1), record = run.(run, task, number, 1) do
        IO.puts(out, Jason.encode!(Map.merge(record, origin)))

        IO.puts("#{if record.passed, do: "ok  ", else: "FAIL"} #{task.key} #{number} #{record.seconds}s #{record.answer}")
      end
    end,
    max_concurrency: parallel,
    timeout: :infinity
  )
  |> Stream.run()

  File.close(out)
end
