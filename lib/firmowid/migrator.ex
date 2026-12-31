defmodule Firmowid.Migrator do
  @moduledoc """
  Runs pending migrations while the application starts, before anything uses the
  database, and for `Firmowid.Release.migrate/0`.

  An `ALTER TABLE` that waits for its lock makes every later query to that table wait
  behind it, including those of the release that still serves requests. So a
  migration gives up after waiting 5 s for any one lock (`lock_timeout`): the new
  container does not start, the previous release keeps running, and the next deploy
  runs the migration again. There is no retry here, because it would hide the
  transaction that holds the lock.

  The limit is set on connections opened only for the migrations, so queries of the
  application never have it.

  Migrations with `@disable_ddl_transaction true` run without the limit, on the
  application's connections. They are there for `CREATE INDEX CONCURRENTLY`, which
  lets reads and writes through while it waits, and which leaves an invalid index
  behind when a limit interrupts it.
  """
  use GenServer

  @lock_timeout "5s"

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil)

  @impl true
  def init(nil) do
    migrate()
    :ignore
  end

  @doc "Runs the pending migrations of every repo and raises when one fails."
  @spec migrate :: :ok
  def migrate do
    for repo <- Application.fetch_env!(:firmowid, :ecto_repos) do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &run_pending/1)
    end

    :ok
  end

  defp run_pending(repo) do
    pending =
      for {:down, version, name} <- Ecto.Migrator.migrations(repo),
          do: {version, load!(repo, version, name)}

    pending
    |> Enum.chunk_by(fn {_version, module} -> in_transaction?(module) end)
    |> Enum.each(fn [{_version, module} | _] = migrations ->
      if in_transaction?(module) do
        run_with_lock_timeout(repo, migrations)
      else
        Ecto.Migrator.run(repo, migrations, :up, all: true)
      end
    end)
  end

  defp run_with_lock_timeout(repo, migrations) do
    parameters = Keyword.put(repo.config()[:parameters] || [], :lock_timeout, @lock_timeout)
    # The migrator needs two connections: one holds the lock on `schema_migrations`.
    {:ok, limited} = repo.start_link(name: nil, pool_size: 2, parameters: parameters)

    try do
      Ecto.Migrator.run(repo, migrations, :up, all: true, dynamic_repo: limited)
    after
      Supervisor.stop(limited)
    end
  end

  # sobelow_skip ["RCE.Compile"]
  # The path is a file that Ecto found in the release's own priv/repo/migrations, never
  # user input, and Ecto.Migrator compiles its migrations the same way.
  defp load!(repo, version, name) do
    path = Path.join(Ecto.Migrator.migrations_path(repo), "#{version}_#{name}.exs")

    [module] =
      for {module, _} <- Code.compile_file(path),
          function_exported?(module, :__migration__, 0),
          do: module

    module
  end

  defp in_transaction?(module), do: !module.__migration__()[:disable_ddl_transaction]
end
