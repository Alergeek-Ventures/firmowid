defmodule Mix.Tasks.Reconciliation.Evaluate.Replay do
  @moduledoc """
  Moves a copy of the database through an organization's past and runs matching in each hour of it.

  Works only inside a transaction that its caller rolls back: `hide/1` keeps the rows of the matching
  tables in temporary copies and deletes them, and `run/3` brings them back as
  `Mix.Tasks.Reconciliation.Evaluate.History` tells. Foreign keys and triggers are off for these
  writes, so no row of another table is lost with a hidden one, and on again while matching runs.

  A link made by matching stays until history decides about its invoice or its transaction. If history
  made the same link, its row takes the place of this one; otherwise the link is taken back and history
  goes on from what was true then. A link history makes in the end stays even while a decision undone later
  gave its invoice or transaction to another.

  What the application proposes for a pair of history is looked up once: right before matching links it or,
  when it does not, right before matching runs in the hour in which history links it. What kept matching
  from linking it is looked up with it, so it explains the last run before history's own link.

  The pairs of an invoice paid by several transfers, or of a transfer that pays several invoices, are
  looked up together, as soon as the first of them is: after that link the invoice is no longer pending,
  which would explain nothing about the others. Only one whose other side arrives later waits for its own
  link.
  """

  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Repo
  alias Mix.Tasks.Reconciliation.Evaluate.History
  alias Mix.Tasks.Reconciliation.Evaluate.Proposals

  @type link :: %{
          side: :cost | :sales,
          pair: History.pair(),
          at: integer(),
          source: String.t() | nil,
          score: float() | nil
        }

  @tables ~w(
    transactions cost_invoices sales_invoices sales_invoice_correction_shares pro_forma_invoices
    expected_transactions inbox_snoozes ash_events cost_invoices_transactions sales_invoices_transactions
    expected_transaction_fulfilments sales_invoices_expected_transactions
  )

  @link_tables %{
    cost: {"cost_invoices_transactions", "cost_invoice_id"},
    sales: {"sales_invoices_transactions", "sales_invoice_id"}
  }

  # What a person decides on a record itself, and the value before the decision.
  @undecided %{
    "transactions" => %{
      "skip_invoicing" => "false",
      "salary_month" => "null",
      "salary_user_id" => "null",
      "salary_member_id" => "null",
      "delegation_id" => "null",
      "delegation_payment" => "null"
    },
    "cost_invoices" => %{"skip_invoicing" => "false"},
    "sales_invoices" => %{"skip_invoicing" => "false"}
  }

  @doc "Empties the matching tables of the organizations, keeping their rows aside."
  @spec hide([String.t()]) :: :ok
  def hide(organization_ids) do
    require_transaction()
    ids = dump(organization_ids)

    # A rollback does not give back the numbers taken from a sequence, but it undoes a restart with them.
    query("alter sequence oban.oban_jobs_id_seq restart")

    unchecked(fn ->
      for table <- @tables do
        query("create temporary table replay_#{table} (like #{table}) on commit drop")

        query(
          "insert into replay_#{table} select * from #{table} where organization_id = any($1)",
          [ids]
        )

        # A read without an order of its own returns rows as the table holds them. A rewritten table without
        # gaps, where returning rows are appended in the order of their ids, and fresh statistics make that the
        # same in every run.
        query("cluster #{table} using #{table}_pkey")
        query("analyze #{table}")
        query("delete from #{table} where organization_id = any($1)", [ids])
      end
    end)

    :ok
  end

  @doc """
  Replays one organization's hours, running `match` with its id and the end of the hour in each.
  From `until` on, a Unix time or nil, history goes on without it. Returns the links `match` made, each
  pair once, at the end of the hour it was first made in; the `failures` it returned, as the number of
  records by the kind of the error, a record counted in each hour it failed in; the `proposals` for each
  pair of history; the `recommended` pairs of the inbox in the hours these were looked up in, each once;
  and those `standing` there after the last hour.
  """
  @spec run(
          History.t(),
          (String.t(), DateTime.t() -> [InvoiceMatching.PassError.t()]),
          integer() | nil
        ) ::
          %{
            made: [link()],
            failures: %{String.t() => pos_integer()},
            proposals: %{History.pair() => Proposals.proposal()},
            recommended: MapSet.t(History.pair()),
            standing: [History.pair()],
            hour_count: non_neg_integer(),
            pass_count: non_neg_integer(),
            look_count: non_neg_integer()
          }
  def run(history, match, until) do
    require_transaction()
    scope = InvoiceMatching.matcher_scope(history.organization_id)
    {replayed, rest} = Enum.split_while(history.hours, &(until == nil or ends_at(&1) <= until))

    state = %{
      live: %{},
      removed: %{},
      made: [],
      failures: %{},
      proposals: %{},
      recommended: MapSet.new(),
      looks: 0
    }

    state =
      Enum.reduce(replayed, state, fn hour, state ->
        unchecked(fn -> arrive(hour.arrivals, history) end)
        now = DateTime.from_unix!(ends_at(hour))
        Application.put_env(:firmowid, :now, now)
        errors = match.(history.organization_id, now)
        failures = Enum.reduce(errors, state.failures, &add_counts(&1.counts, &2))
        state = %{state | failures: failures}

        known = Map.values(state.removed) ++ Map.keys(state.live)
        new = new_links(history.organization_id, known, ends_at(hour))
        state = look(state, new, hour, history, scope)

        decide_all(hour.decisions, history, %{
          state
          | live: Map.merge(state.live, Map.new(new, &{&1.row_id, &1})),
            made: Enum.reverse(new, state.made)
        })
      end)

    standing = Proposals.recommended(scope)

    state =
      Enum.reduce(rest, state, fn hour, state ->
        unchecked(fn -> arrive(hour.arrivals, history) end)
        decide_all(hour.decisions, history, state)
      end)

    unchecked(fn -> state.live |> Map.values() |> Enum.each(&take_back/1) end)

    %{
      made:
        state.made
        |> Enum.reverse()
        |> Enum.uniq_by(& &1.pair)
        |> Enum.map(&Map.drop(&1, [:row_id, :event_id])),
      failures: state.failures,
      proposals: state.proposals,
      recommended: state.recommended,
      standing: standing,
      hour_count: length(history.hours),
      pass_count: length(replayed),
      look_count: state.looks
    }
  end

  defp require_transaction do
    if not Repo.in_transaction?(),
      do: raise("The replay runs only inside a transaction that is rolled back")
  end

  defp ends_at(%{hour: hour}), do: (hour + 1) * 3600

  defp add_counts(counts, total), do: Map.merge(total, counts, fn _kind, a, b -> a + b end)

  # Looks at the state before matching ran, then puts back what it did.
  defp look(state, new, hour, history, scope) do
    linked_now = for {:link, _side, pair, _row_id} <- hour.decisions, do: pair
    ends_at = ends_at(hour)

    pairs =
      (Enum.map(new, & &1.pair) ++ linked_now)
      |> with_partners(history, ends_at)
      |> Enum.filter(&(is_map_key(history.links, &1) and not is_map_key(state.proposals, &1)))

    if pairs == [] do
      state
    else
      query("savepoint before_look")
      unchecked(fn -> Enum.each(new, &take_back/1) end)

      recommended = Proposals.recommended(scope)

      known = %{
        recommended: recommended,
        made_now: Enum.map(new, & &1.pair),
        made_earlier: Enum.map(Map.values(state.live), & &1.pair)
      }

      proposals =
        Map.new(pairs, fn {invoice_id, transaction_id} = pair ->
          several? =
            Enum.any?(history.links, fn {{other_invoice_id, other_transaction_id} = other, _link} ->
              other != pair and
                (other_invoice_id == invoice_id or other_transaction_id == transaction_id)
            end)

          {pair, Proposals.look(history.links[pair].side, pair, known, several?, scope)}
        end)

      query("rollback to savepoint before_look")

      %{
        state
        | proposals: Map.merge(state.proposals, proposals),
          recommended: MapSet.union(state.recommended, MapSet.new(recommended)),
          looks: state.looks + 1
      }
    end
  end

  # And history's other pairs of the same invoices and transactions, when both sides are there.
  defp with_partners(pairs, history, ends_at) do
    ids = pairs |> Enum.flat_map(&Tuple.to_list/1) |> MapSet.new()

    partners =
      for {{invoice_id, transaction_id} = pair, _link} <- history.links,
          invoice_id in ids or transaction_id in ids,
          history.arrivals[invoice_id] < ends_at and history.arrivals[transaction_id] < ends_at,
          do: pair

    Enum.uniq(pairs ++ Enum.sort(partners))
  end

  @doc """
  The tables of the organizations that differ from what was hidden, once everything is replayed. A row's
  `updated_at` does not count: linking an invoice changes it.
  """
  @spec differing_tables([String.t()]) :: [String.t()]
  def differing_tables(organization_ids) do
    ids = dump(organization_ids)

    Enum.filter(@tables, fn table ->
      [[missing, added]] =
        query(
          """
          with replayed as (select to_jsonb(t) - 'updated_at' as row from #{table} t where organization_id = any($1)),
            real as (select to_jsonb(t) - 'updated_at' as row from replay_#{table} t)
          select (select count(*) from (select row from real except all select row from replayed) missing),
            (select count(*) from (select row from replayed except all select row from real) added)
          """,
          [ids]
        )

      missing + added > 0
    end)
  end

  defp decide_all(decisions, history, state),
    do: unchecked(fn -> Enum.reduce(decisions, state, &decide(&1, &2, history)) end)

  defp arrive(arrivals, history) do
    for {table, ids} <- Enum.group_by(arrivals, &elem(&1, 0), &elem(&1, 1)) do
      insert(table, ids)

      case Enum.filter(ids, &MapSet.member?(history.decided_later, &1)) do
        [] ->
          :ok

        undecided ->
          values =
            Enum.map_join(@undecided[table], ", ", fn {column, value} ->
              "#{column} = #{value}"
            end)

          query("update #{table} set #{values} where id = any($1)", [dump(undecided)])
      end
    end
  end

  defp decide({:link, side, {invoice_id, transaction_id} = pair, row_id}, state, history) do
    state = state |> settle([invoice_id, transaction_id], history) |> drop(pair)
    {table, column} = @link_tables[side]

    if row_id do
      insert(table, [row_id])
      state
    else
      # A link removed later left no row, only events.
      [[removed_id]] =
        query(
          "insert into #{table} (organization_id, #{column}, transaction_id) values ($1, $2, $3) returning id::text",
          dump([history.organization_id, invoice_id, transaction_id])
        )

      %{state | removed: Map.put(state.removed, pair, removed_id)}
    end
  end

  defp decide({:unlink, side, pair}, state, _history) do
    {table, _column} = @link_tables[side]
    {row_id, removed} = Map.pop!(state.removed, pair)
    query("delete from #{table} where id = $1", dump([row_id]))
    drop(%{state | removed: removed}, pair)
  end

  # A refusal says nothing about other partners of the two, so only this link goes.
  defp decide({:refuse, pair}, state, _history), do: drop(state, pair)

  defp decide({:decide, table, id}, state, history) do
    values =
      Enum.map_join(@undecided[table], ", ", fn {column, _value} ->
        "#{column} = real.#{column}"
      end)

    query(
      "update #{table} set #{values} from replay_#{table} real where real.id = #{table}.id and real.id = $1",
      dump([id])
    )

    settle(state, [id], history)
  end

  defp decide({:insert, table, id, touched}, state, history) do
    insert(table, [id])
    settle(state, touched, history)
  end

  # History decided about these records, so the links matching gave them go, except those history makes too.
  defp settle(state, record_ids, history) do
    {wrong, live} =
      Enum.split_with(state.live, fn {_row_id, %{pair: {invoice_id, transaction_id} = pair}} ->
        (invoice_id in record_ids or transaction_id in record_ids) and
          not is_map_key(history.links, pair)
      end)

    Enum.each(wrong, fn {_row_id, link} -> take_back(link) end)
    %{state | live: Map.new(live)}
  end

  defp drop(state, pair) do
    {same, live} = Enum.split_with(state.live, fn {_row_id, link} -> link.pair == pair end)
    Enum.each(same, fn {_row_id, link} -> take_back(link) end)
    %{state | live: Map.new(live)}
  end

  defp take_back(link) do
    {table, _column} = @link_tables[link.side]
    query("delete from #{table} where id = $1", dump([link.row_id]))
    if link.event_id, do: query("delete from ash_events where id = $1", dump([link.event_id]))
  end

  # The links that are neither history's nor known from an earlier hour.
  defp new_links(organization_id, known, ends_at) do
    for {side, {table, column}} <- @link_tables,
        [row_id, invoice_id, transaction_id] <-
          query(
            """
            select id::text, #{column}::text, transaction_id::text from #{table}
            where organization_id = $1 and not (id = any($2)) and id not in (select id from replay_#{table})
            order by id
            """,
            [Ecto.UUID.dump!(organization_id), dump(known)]
          ) do
      Map.merge(
        %{side: side, pair: {invoice_id, transaction_id}, row_id: row_id, at: ends_at},
        made_by(invoice_id, transaction_id)
      )
    end
  end

  defp made_by(invoice_id, transaction_id) do
    case query(
           """
           select id::text, metadata->>'source', (metadata->>'confidence_score')::float8 from ash_events
           where record_id = $1 and action = 'connect_transactions' and data->'transaction_ids' ? $2
             and id not in (select id from replay_ash_events)
           order by occurred_at desc limit 1
           """,
           [Ecto.UUID.dump!(invoice_id), transaction_id]
         ) do
      [[event_id, source, score]] -> %{event_id: event_id, source: source, score: score}
      [] -> %{event_id: nil, source: nil, score: nil}
    end
  end

  # In the order the ids were given out, which is the order production wrote the rows in.
  defp insert(table, ids),
    do: query("insert into #{table} select * from replay_#{table} where id = any($1) order by id", [dump(ids)])

  # Without foreign keys and triggers.
  defp unchecked(fun) do
    query("set local session_replication_role = replica")
    result = fun.()
    query("set local session_replication_role = origin")
    result
  end

  defp dump(ids), do: Enum.map(ids, &Ecto.UUID.dump!/1)

  # sobelow_skip ["SQL.Query"]
  # Table and column names are literals of this module and of History; values are parameters.
  defp query(sql, params \\ []), do: Repo.query!(sql, params).rows
end
