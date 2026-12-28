defmodule Mix.Tasks.Reconciliation.Evaluate.History do
  @moduledoc """
  Reads from a copy of the database when each record of an organization arrived and what was decided
  about it, as a list of hours to replay.

  In each hour first its `arrivals` happen, then matching runs, then its `decisions`. Times are Unix
  seconds; those stored without a time zone are UTC.

  ## What is approximate

    * A record arrives with the values it has today: a later correction of a due date, or a name filled
      in by a background job, is there from the start.
    * A sales invoice can be matched once it has a number, which leaves no time. It is numbered just
      before it is locked for KSeF, so it arrives when it was locked. One locked again after it was
      linked (sent to KSeF once more) arrives when it was inserted.
    * A skipped transaction or invoice, and a transaction assigned to a salary or a trip, was decided
      when its row last changed: no event says when, and a later change of the row hides the real
      time. A row that never changed arrived already decided.
    * A link removed since is known only from events, which exist since April 2026. One removed without
      an event that made it is taken to be there since both sides arrived. Links to documents
      deleted since are lost.
    * A pair answered "not this invoice" in the inbox is refused from the last change of that answer, since
      it may have been put aside only until a day before.
    * An expected payment of an invoice paid on issue is there from the moment the invoice is, which it was
      written with.
    * An automatic link scored above the old threshold may as well come from an upload on the
      transaction's page, which leaves the same event. Those uploads and the worker that links the
      invoices of a KSeF import are not replayed: their links are history's.
    * An event that took apart several links is there once all its records are, so with a delay a pair of
      it can be matched again before that.
    * The order of a link undone and made again within the same second is not certain.
    * An expected payment shared by several invoices arrives with one of them, maybe not the first.
  """

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.Refusals
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Repo

  # The automatic threshold in the whole history. A link scored lower was made when a person uploaded the
  # invoice on the transaction's page. It describes the past, so it does not follow the current threshold.
  @automatic_score 0.9989

  @reasons %{
    "salary" => :salary,
    "trip" => :trip,
    "skipped_transaction" => :skipped_transaction,
    "skipped_invoice" => :skipped_invoice
  }

  @sides %{"cost" => :cost, "sales" => :sales}

  # A link and the event that made it are written together.
  @same_moment 60

  @type pair :: {invoice_id :: String.t(), transaction_id :: String.t()}
  @type source ::
          :person | :automaton | :unscored | :upload | :collective | :language_model | :unknown
  @type decision ::
          {:link, :cost | :sales, pair(), row_id :: String.t() | nil}
          | {:unlink, :cost | :sales, pair()}
          | {:refuse, pair()}
          | {:decide, table :: String.t(), record_id :: String.t()}
          | {:insert, table :: String.t(), row_id :: String.t(), touched :: [String.t()]}
  @type hour :: %{
          hour: integer(),
          arrivals: [{table :: String.t(), record_id :: String.t()}],
          decisions: [decision()]
        }
  @type t :: %{
          organization_id: String.t(),
          hours: [hour()],
          links: %{pair() => %{side: :cost | :sales, source: source(), at: number()}},
          refused: MapSet.t(pair()),
          decided: %{String.t() => atom()},
          decided_later: MapSet.t(String.t()),
          late_partner: MapSet.t(String.t()),
          arrivals: %{String.t() => number()},
          delays: %{payments: integer(), invoices: integer()},
          sides: %{String.t() => :cost | :sales},
          incoming: MapSet.t(String.t()),
          transactions: %{String.t() => number()}
        }

  @doc """
  Reads one organization's history, before anything is hidden. `delays` are seconds by which its
  transactions and its invoices arrive later than they did.
  """
  @spec load(String.t(), %{payments: integer(), invoices: integer()}) :: t()
  def load(organization_id, delays) do
    id = Ecto.UUID.dump!(organization_id)
    transactions = transactions(id)
    cost_invoices = cost_invoices(id)
    sales_invoices = sales_invoices(id)
    events = events(id)
    rows = link_rows(id)
    lifetimes = lifetimes(rows, events)
    records = transactions ++ cost_invoices ++ sales_invoices ++ others(id)

    first_link =
      Enum.reduce(lifetimes, %{}, fn link, first ->
        if link.at,
          do: Map.update(first, elem(link.pair, 0), link.at, &min(&1, link.at)),
          else: first
      end)

    paid_on_issue = paid_on_issue(id)
    arrivals = Map.new(records, &{&1.id, arrival(&1, first_link, delays)})

    arrivals =
      Map.merge(arrivals, Map.new(paid_on_issue, &{&1.expected_id, arrivals[&1.invoice_id]}))

    # Nothing is decided about a record that is not there yet.
    no_earlier = fn at, ids ->
      ids |> Enum.map(&Map.get(arrivals, &1, 0)) |> Enum.max(fn -> 0 end) |> max(at)
    end

    decided_later = Enum.filter(records, &(&1.decided && &1.updated_at > &1.inserted_at))
    {connects, other_events} = Enum.split_with(events, &(&1.action == "connect_transactions"))
    fulfilments = fulfilments(id)
    snoozes = snoozes(id)

    arriving =
      Enum.map(records, &{arrivals[&1.id], {&1.table, &1.id}}) ++
        Enum.map(
          shares(id),
          &{no_earlier.(0, [&1.correction_id]), {"sales_invoice_correction_shares", &1.id}}
        ) ++
        Enum.map(
          paid_on_issue,
          &{arrivals[&1.invoice_id], {"sales_invoices_expected_transactions", &1.id}}
        ) ++
        Enum.map(snoozes, &{no_earlier.(&1.at, &1.record_ids), {"inbox_snoozes", &1.id}}) ++
        Enum.map(other_events, &{no_earlier.(&1.at, record_ids(&1)), {"ash_events", &1.id}})

    # A connect event tells what was linked, so matching sees it only together with the link.
    decisions =
      Enum.flat_map(lifetimes, &link_decisions(&1, no_earlier)) ++
        for(
          %{refused: pair, at: at} when pair != nil <- snoozes,
          do: {no_earlier.(at, Tuple.to_list(pair)), {:refuse, pair}}
        ) ++
        Enum.map(
          decided_later,
          &{no_earlier.(&1.updated_at, [&1.id]), {:decide, &1.table, &1.id}}
        ) ++
        Enum.map(
          connects,
          &{no_earlier.(&1.at, record_ids(&1)), {:insert, "ash_events", &1.id, []}}
        ) ++
        Enum.map(
          fulfilments,
          &{no_earlier.(&1.at, [&1.transaction_id, &1.expected_id]),
           {:insert, "expected_transaction_fulfilments", &1.id, [&1.transaction_id]}}
        )

    # A pair linked more than once counts from the first time, also when that link was removed since.
    kept =
      for %{row_id: row_id, pair: pair} when is_binary(row_id) <- lifetimes,
          into: MapSet.new(),
          do: pair

    links =
      for %{pair: pair} = link <- Enum.sort_by(lifetimes, &(&1.at || 0), :desc),
          MapSet.member?(kept, pair),
          into: %{} do
        at = no_earlier.(link.at || 0, Tuple.to_list(pair))
        {pair, %{side: link.side, source: link.source, at: at}}
      end

    %{
      organization_id: organization_id,
      hours: hours(arriving, decisions),
      links: links,
      refused: refused(lifetimes, snoozes),
      decided:
        Map.merge(
          Map.new(
            Enum.map(fulfilments, & &1.transaction_id) ++ Enum.map(paid_on_issue, & &1.invoice_id),
            &{&1, :expected}
          ),
          for(%{decided: reason} = r when reason != nil <- records, into: %{}, do: {r.id, reason})
        ),
      decided_later: MapSet.new(decided_later, & &1.id),
      late_partner: late_partner(),
      arrivals: arrivals,
      delays: delays,
      sides:
        cost_invoices
        |> Map.new(&{&1.id, :cost})
        |> Map.merge(Map.new(sales_invoices, &{&1.id, :sales})),
      incoming: transactions |> Enum.filter(& &1.incoming?) |> MapSet.new(& &1.id),
      transactions: Map.new(transactions, &{&1.id, &1.inserted_at})
    }
  end

  defp arrival(%{table: "transactions"} = record, _first_link, delays), do: record.inserted_at + delays.payments

  defp arrival(%{table: "sales_invoices"} = record, first_link, delays) do
    linked_at = Map.get(first_link, record.id, :never)
    # An atom is greater than any number.
    matchable_at =
      if record.locked_at && record.locked_at <= linked_at, do: record.locked_at, else: 0

    max(record.inserted_at, matchable_at) + delays.invoices
  end

  defp arrival(%{table: "expected_transactions"} = record, _first_link, _delays), do: record.inserted_at

  defp arrival(record, _first_link, delays), do: record.inserted_at + delays.invoices

  defp record_ids(event), do: [event.record_id | event.transaction_ids]

  # One entry for each time an invoice and a transaction were linked: `row_id` names the row of a link
  # that still exists, `until` is when a link was removed, and `at` is nil when that is unknown.
  defp lifetimes(rows, events) do
    marks =
      for event <- events, event.side != nil, transaction_id <- event.transaction_ids do
        {{event.side, {event.record_id, transaction_id}}, event}
      end

    marks = Enum.group_by(marks, &elem(&1, 0), &elem(&1, 1))
    rows = Enum.group_by(rows, &{&1.side, &1.pair})

    (Map.keys(marks) ++ Map.keys(rows))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.flat_map(fn {side, pair} = key ->
      {removed, open} = marks |> Map.get(key, []) |> Enum.reduce({[], nil}, &mark/2)

      kept =
        for row <- Map.get(rows, key, []) do
          made_by =
            if open && abs(open.at - row.at) <= @same_moment, do: open.source, else: :unknown

          %{side: side, pair: pair, row_id: row.id, at: row.at, until: nil, source: made_by}
        end

      # Taking apart a pair linked twice removed one of the rows; the pair stayed linked.
      removed = Enum.reject(removed, fn link -> Enum.any?(kept, &(&1.at <= link.until)) end)
      Enum.map(removed, &Map.merge(&1, %{side: side, pair: pair, row_id: nil})) ++ kept
    end)
  end

  # Connecting a pair again while it is linked changes nothing.
  defp mark(%{action: "connect_transactions"} = event, {removed, nil}), do: {removed, event}
  defp mark(%{action: "connect_transactions"}, state), do: state

  defp mark(event, {removed, nil}), do: {[%{at: nil, until: event.at, source: :unknown} | removed], nil}

  defp mark(event, {removed, open}), do: {[%{at: open.at, until: event.at, source: open.source} | removed], nil}

  defp link_decisions(%{pair: pair} = link, no_earlier) do
    at = no_earlier.(link.at || 0, Tuple.to_list(pair))
    made = {at, {:link, link.side, pair, link.row_id}}

    if link.until, do: [made, {max(link.until, at), {:unlink, link.side, pair}}], else: [made]
  end

  # Within an hour, decisions keep their order in time; of those of one moment, the order given here.
  defp hours(arriving, decisions) do
    arrivals = Enum.group_by(arriving, &hour/1, &elem(&1, 1))
    decisions = decisions |> Enum.sort_by(&elem(&1, 0)) |> Enum.group_by(&hour/1, &elem(&1, 1))

    (Map.keys(arrivals) ++ Map.keys(decisions))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.map(&%{hour: &1, arrivals: Map.get(arrivals, &1, []), decisions: Map.get(decisions, &1, [])})
  end

  defp hour({at, _what}), do: floor(at / 3600)

  # The pairs a person took apart, or answered "not this invoice" about in the inbox.
  defp refused(lifetimes, snoozes) do
    undone = for %{row_id: nil, pair: pair} <- lifetimes, do: pair

    answered = for %{refused: pair} when pair != nil <- snoozes, do: pair
    MapSet.new(undone ++ answered)
  end

  defp transactions(id) do
    for [id, inserted_at, updated_at, decided, incoming?] <-
          rows(
            """
            select id::text, extract(epoch from inserted_at)::float8, extract(epoch from updated_at)::float8,
              case when salary_month is not null then 'salary' when delegation_id is not null then 'trip'
                when skip_invoicing then 'skipped_transaction' end,
              (amount).amount > 0
            from transactions where organization_id = $1 order by id
            """,
            id
          ),
        do:
          "transactions"
          |> record(id, inserted_at, updated_at, decided)
          |> Map.put(:incoming?, incoming?)
  end

  defp cost_invoices(id) do
    for [id, inserted_at, updated_at, decided] <-
          rows(
            """
            select id::text, extract(epoch from inserted_at)::float8, extract(epoch from updated_at)::float8,
              case when skip_invoicing then 'skipped_invoice' end
            from cost_invoices where organization_id = $1 order by id
            """,
            id
          ),
        do: record("cost_invoices", id, inserted_at, updated_at, decided)
  end

  defp sales_invoices(id) do
    for [id, inserted_at, updated_at, decided, locked_at] <-
          rows(
            """
            select id::text, extract(epoch from inserted_at)::float8, extract(epoch from updated_at)::float8,
              case when skip_invoicing then 'skipped_invoice' end, extract(epoch from locked_at)::float8
            from sales_invoices where organization_id = $1 order by id
            """,
            id
          ),
        do:
          "sales_invoices"
          |> record(id, inserted_at, updated_at, decided)
          |> Map.put(:locked_at, locked_at)
  end

  defp others(id) do
    for [table, id, inserted_at] <-
          rows(
            """
            select 'pro_forma_invoices', id::text, extract(epoch from inserted_at)::float8
            from pro_forma_invoices where organization_id = $1
            union all
            select 'expected_transactions', id::text, extract(epoch from inserted_at)::float8
            from expected_transactions where organization_id = $1
            order by 2
            """,
            id
          ),
        do: record(table, id, inserted_at, inserted_at, nil)
  end

  defp record(table, id, inserted_at, updated_at, decided) do
    %{
      table: table,
      id: id,
      inserted_at: inserted_at,
      updated_at: updated_at,
      decided: @reasons[decided]
    }
  end

  defp link_rows(id) do
    for [side, row_id, invoice_id, transaction_id, at] <-
          rows(
            """
            select 'cost', id::text, cost_invoice_id::text, transaction_id::text, extract(epoch from inserted_at)::float8
            from cost_invoices_transactions where organization_id = $1
            union all
            select 'sales', id::text, sales_invoice_id::text, transaction_id::text, extract(epoch from inserted_at)::float8
            from sales_invoices_transactions where organization_id = $1
            order by 2
            """,
            id
          ),
        do: %{side: @sides[side], id: row_id, pair: {invoice_id, transaction_id}, at: at}
  end

  defp events(id) do
    for [id, resource, action, record_id, at, source, score, transaction_ids] <-
          rows(
            """
            select id::text, resource, action, record_id::text, extract(epoch from occurred_at)::float8,
              metadata->>'source', (metadata->>'confidence_score')::float8,
              coalesce(data->'transaction_ids', metadata->'transaction_ids', '[]')
            from ash_events where organization_id = $1 order by occurred_at, id
            """,
            id
          ) do
      %{
        id: id,
        side: side(resource),
        action: action,
        record_id: record_id,
        at: at,
        source: source(source, score),
        transaction_ids: transaction_ids
      }
    end
  end

  defp side("Elixir.Firmowid.Invoicing.CostInvoice"), do: :cost
  defp side("Elixir.Firmowid.Invoicing.SalesInvoice"), do: :sales
  defp side(_bank_account), do: nil

  defp source("manual", _score), do: :person
  defp source("auto_match", nil), do: :unscored
  defp source("auto_match", score) when score >= @automatic_score, do: :automaton
  defp source("auto_match", _score), do: :upload
  defp source("only_owed", _score), do: :automaton
  defp source("only_fitting", _score), do: :automaton
  defp source("joint_payment", _score), do: :automaton
  defp source("collective_identifier", _score), do: :collective
  defp source("history_reconciliation", _score), do: :language_model
  defp source(_other, _score), do: :unknown

  defp shares(id) do
    for [id, correction_id] <-
          rows(
            "select id::text, correction_id::text from sales_invoice_correction_shares where organization_id = $1 order by id",
            id
          ),
        do: %{id: id, correction_id: correction_id}
  end

  # An item's id names the records it is about: "match-<invoice>-<transaction>".
  defp snoozes(id) do
    for [id, item_id, for_good?, at, changed_at] <-
          rows(
            """
            select id::text, item_id, until is null, extract(epoch from inserted_at)::float8,
              extract(epoch from updated_at)::float8
            from inbox_snoozes where organization_id = $1 order by id
            """,
            id
          ) do
      ids =
        ~r/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}/ |> Regex.scan(item_id) |> List.flatten()

      # An item put aside until a day refuses nothing.
      refused =
        case ids do
          [invoice_id, transaction_id] when for_good? ->
            if refused?(item_id, invoice_id, transaction_id), do: {invoice_id, transaction_id}

          _ids ->
            nil
        end

      %{id: id, refused: refused, at: if(for_good?, do: changed_at, else: at), record_ids: ids}
    end
  end

  # Asks production which kinds of inbox items refuse a pair; others name two records as well.
  defp refused?(item_id, invoice_id, transaction_id) do
    refusals = %Refusals{inbox_ids: MapSet.new([item_id])}

    Enum.any?(
      [%CostInvoice{id: invoice_id}, %SalesInvoice{id: invoice_id}],
      &Refusals.refused?(refusals, &1, %Transaction{id: transaction_id})
    )
  end

  # The payment an invoice paid on issue expects, written together with the invoice.
  defp paid_on_issue(id) do
    for [id, invoice_id, expected_id] <-
          rows(
            """
            select id::text, sales_invoice_id::text, expected_transaction_id::text
            from sales_invoices_expected_transactions where organization_id = $1 order by id
            """,
            id
          ),
        do: %{id: id, invoice_id: invoice_id, expected_id: expected_id}
  end

  # The transactions that turned out to be an expected payment.
  defp fulfilments(id) do
    for [id, transaction_id, expected_id, at] <-
          rows(
            """
            select id::text, transaction_id::text, expected_transaction_id::text, extract(epoch from inserted_at)::float8
            from expected_transaction_fulfilments where organization_id = $1 order by id
            """,
            id
          ),
        do: %{id: id, transaction_id: transaction_id, expected_id: expected_id, at: at}
  end

  # A copy cut at a day may keep here the records whose partner arrived after it.
  defp late_partner do
    case Repo.query!("select to_regclass('public.replay_late_partner') is not null").rows do
      [[true]] ->
        MapSet.new(
          Repo.query!("select record_id::text from public.replay_late_partner").rows,
          &hd/1
        )

      [[false]] ->
        MapSet.new()
    end
  end

  # sobelow_skip ["SQL.Query"]
  # Every statement is a literal in this module; the organization's id is a parameter.
  defp rows(sql, organization_id), do: Repo.query!(sql, [organization_id]).rows
end
