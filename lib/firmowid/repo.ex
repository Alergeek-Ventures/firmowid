defmodule Firmowid.Repo do
  use Ecto.Repo,
    otp_app: :firmowid,
    adapter: Ecto.Adapters.Postgres,
    pool_size: 10

  use AshPostgres.Repo,
    define_ecto_repo?: false

  @impl AshPostgres.Repo
  def min_pg_version, do: %Version{major: 17, minor: 0, patch: 0}

  @impl AshPostgres.Repo
  def installed_extensions, do: ["ash-functions", "uuid-ossp", "citext", "btree_gist", AshMoney.AshPostgresExtension]

  @paradedb_key {__MODULE__, :paradedb_unnamed}

  @doc """
  Enable `prepare: :unnamed` for the current process.

  ParadeDB's `@@@` operator is incompatible with Postgrex prepared statement
  caching. Call this before any Ash query that uses `paradedb_search/2`.
  The flag is process-scoped and cleared automatically on process exit.
  """
  @spec put_paradedb_unnamed :: :unnamed | nil
  def put_paradedb_unnamed do
    Process.put(@paradedb_key, :unnamed)
  end

  @doc "Disable `prepare: :unnamed` for the current process."
  @spec drop_paradedb_unnamed :: :unnamed | nil
  def drop_paradedb_unnamed do
    Process.delete(@paradedb_key)
  end

  @impl true
  def default_options(_operation) do
    case Process.get(@paradedb_key) do
      :unnamed -> [prepare: :unnamed]
      _ -> []
    end
  end

  @doc """
  Holds the company's row against its deletion until the transaction ends, so the
  deletion, which locks that row before anything else, waits for the transaction
  or makes it wait before it has locked anything (see `Firmowid.Core` for the lock
  order). Updates of the row (`UPDATE`, `FOR NO KEY UPDATE`) still go through.

  Every Ash transaction opened for a company calls it first
  (`on_transaction_begin/1`); a transaction opened another way calls it itself.
  Without a company (`nil`) there is nothing to hold.
  """
  @spec reference_organization(Ecto.UUID.t() | nil) :: :ok
  def reference_organization(nil), do: :ok

  def reference_organization(organization_id) do
    query!("SELECT 1 FROM organizations WHERE id = $1 FOR KEY SHARE", [
      Ecto.UUID.dump!(organization_id)
    ])

    :ok
  end

  # An update of a company is a write in it, whichever tenant its caller set. Its
  # deletion runs only inside `Firmowid.Core.destroy_organization_in_transaction/2`,
  # whose transaction has no tenant and locks the row for update first.
  @impl AshPostgres.Repo
  def on_transaction_begin(%{type: :update, metadata: %{resource: Firmowid.Core.Organization, record: %{id: id}}}),
    do: reference_organization(id)

  def on_transaction_begin(%{tenant: organization_id}) when is_binary(organization_id),
    do: reference_organization(organization_id)

  def on_transaction_begin(_reason), do: :ok

  @impl true
  def prepare_query(_operation, query, opts) do
    if opts[:oban_jobs] do
      {query, Keyword.put(opts, :prefix, "oban")}
    else
      {query, opts}
    end
  end
end
