defmodule Mix.Tasks.Reconciliation.Evaluate.Report do
  @moduledoc """
  Compares the links matching made in a replay with what really happened, and counts them.

    * `same`: history links the same invoice and transaction in the end, whenever it did.
    * `different`: history decided about the invoice or the transaction otherwise. The reason is the first
      that applies: the pair was taken apart or refused, the invoice or the transaction was linked to
      others, the transaction was a salary, a trip or an expected payment, one of them was skipped, or the
      real partner arrives after the data ends.
    * `unjudged`: nothing was decided about either of them.
    * `left`: history links the pair and matching had not when history did.

  A refund counts among the cost invoices and once more on its own. It is a pair of history that
  `Mix.Tasks.Reconciliation.Evaluate.Proposals` looked at and took for one, or a cost invoice the inbox
  recommends for an incoming transaction. The invoice of a recommended refund was linked to another
  transaction only when that one came in too: the payment before a correction does not contradict it.

  A link belongs to the quarter, and to the range of `--from` and `--until`, in which its transaction
  really arrived. Pairs of an invoice paid by several transfers, or of a transfer that pays several
  invoices, in history or by the links of the pass, are counted in a row of their own; the summary counts
  all links. Each pair has its own verdict, so a group the pass linked only in part would look like a
  success: the groups of history are therefore counted as well, by how much of each the pass linked.

  In the summary a link that is `same` is a true positive and one that is `different` a false positive. A
  true partner was held back when `--delay-payments` or `--delay-invoices` alone kept it from being there
  as the link was made. The proposals are those of `Mix.Tasks.Reconciliation.Evaluate.Proposals`.
  What kept the pass from linking a pair that is `left` is told in the words of that module, for the pairs
  whose proposals were looked at. Each word is split by whether the true partner stood first in both lists.

  After a replay without `--until` everything history decided is settled, so a pair the inbox would still
  recommend then is unjudged or, in a copy cut at a day, waits for a partner that arrived after it. The
  other wrong ones are counted only in the hours in which proposals were looked at, those in which a pair
  of history was first linked, by matching or by history; a wrong one between them is not seen.
  """

  alias Firmowid.LocalDate
  alias Mix.Tasks.Reconciliation.Evaluate.History
  alias Mix.Tasks.Reconciliation.Evaluate.Proposals

  @type judged :: %{
          verdict: :same | :different | :unjudged | :left,
          reason: atom(),
          side: :cost | :sales,
          pair: History.pair(),
          refund?: boolean(),
          several?: boolean(),
          quarter: String.t(),
          made: map() | nil,
          history_at: number() | nil,
          earlier?: boolean(),
          later?: boolean(),
          held_back?: boolean(),
          proposal: Proposals.proposal() | nil
        }

  @type evaluation :: %{
          letter: String.t(),
          links: [judged()],
          recommended: [judged()],
          standing: [judged()],
          failures: %{String.t() => pos_integer()},
          hour_count: non_neg_integer(),
          pass_count: non_neg_integer(),
          look_count: non_neg_integer()
        }

  @sources [
    person: "a person",
    automaton: "earlier automatic matching",
    unscored: "automatic, score not recorded",
    upload: "upload on the transaction's page",
    collective: "collective payment",
    language_model: "language model at KSeF import",
    unknown: "unknown, no event"
  ]

  @reasons [
    refused: "the pair was taken apart or refused",
    invoice_linked_elsewhere: "the invoice was linked to another transaction",
    transaction_linked_elsewhere: "the transaction was linked to another invoice",
    salary: "the transaction was a salary",
    trip: "the transaction paid a business trip",
    expected: "it was an expected payment",
    skipped_both: "the invoice and the transaction were both skipped",
    skipped_transaction: "the transaction was skipped",
    skipped_invoice: "the invoice was skipped",
    late_partner: "the real partner arrives after the data ends"
  ]

  @conditions [
    outside_dates: "the transaction is booked outside the invoice's dates",
    amount: "the amount is out of range",
    direction: "the transaction goes the other way",
    no_date: "the invoice has no issue or due date",
    refund: "the seller owes a refund on the invoice",
    unknown_payer: "nothing tells that the seller sent the refund",
    transaction_not_pending: "the transaction was not pending",
    invoice_not_pending: "the invoice was not pending",
    not_payable: "the sales document is not paid on its own",
    settled_by_original: "the correction is settled with its original",
    unexplained: "another condition"
  ]

  # Only for these is it known, or likely, that a person had to do the work.
  @by_hand [:person, :unknown]

  @hour 3600

  @doc "Gives every link of one replayed organization its verdict."
  @spec judge(map(), %{from: integer() | nil, until: integer() | nil}) :: evaluation()
  def judge(evaluation, range) do
    link_counts =
      evaluation.links
      |> Map.keys()
      |> Enum.flat_map(&Tuple.to_list/1)
      |> Kernel.++(MapSet.to_list(evaluation.late_partner))
      |> Enum.frequencies()

    made_pairs = MapSet.new(evaluation.made, & &1.pair)
    made_counts = evaluation.made |> Enum.flat_map(&Tuple.to_list(&1.pair)) |> Enum.frequencies()
    made = Enum.map(evaluation.made, &verdict(&1, evaluation, link_counts))

    left =
      for {pair, link} <- evaluation.links,
          pair not in made_pairs,
          arrived_in_time?(pair, evaluation, range.until) do
        judged(:left, link.source, %{side: link.side, pair: pair}, evaluation)
      end

    of_inbox = fn pairs ->
      pairs
      |> Enum.map(&verdict(&1, evaluation, link_counts))
      |> place(evaluation, [link_counts], range)
    end

    evaluation
    |> Map.take([:letter, :failures, :hour_count, :pass_count, :look_count])
    |> Map.merge(%{
      links: place(made ++ left, evaluation, [link_counts, made_counts], range),
      recommended: evaluation.recommended |> Enum.map(&inbox_link(&1, evaluation)) |> of_inbox.(),
      standing: evaluation.standing |> Enum.map(&inbox_link(&1, evaluation)) |> of_inbox.()
    })
  end

  # The inbox takes an incoming transaction for a cost invoice only as the refund the seller owes.
  defp inbox_link({invoice_id, transaction_id} = pair, %{sides: sides, incoming: incoming}) do
    side = sides[invoice_id]
    %{side: side, pair: pair, refund?: side == :cost and MapSet.member?(incoming, transaction_id)}
  end

  # Which transaction's time a link belongs to, and only the links of the range, always in one order.
  defp place(links, evaluation, counts, range) do
    links
    |> Enum.map(fn %{pair: {invoice_id, transaction_id}} = link ->
      several? =
        Enum.any?(counts, &(Map.get(&1, invoice_id, 0) > 1 or Map.get(&1, transaction_id, 0) > 1))

      arrived_at = Map.fetch!(evaluation.transactions, transaction_id)
      Map.merge(link, %{several?: several?, arrived_at: arrived_at, quarter: quarter(arrived_at)})
    end)
    |> Enum.filter(&in_range?(&1.arrived_at, range))
    |> Enum.sort_by(fn %{pair: {invoice_id, transaction_id}} -> {transaction_id, invoice_id} end)
  end

  defp verdict(link, evaluation, link_counts) do
    cond do
      history = evaluation.links[link.pair] ->
        judged(:same, history.source, link, evaluation)

      reason = reason(link, evaluation, link_counts) ->
        judged(:different, reason, link, evaluation)

      true ->
        judged(:unjudged, :undecided, link, evaluation)
    end
  end

  defp reason(%{pair: {invoice_id, transaction_id}} = link, evaluation, link_counts) do
    invoice_linked? =
      if link[:refund?],
        do: refunded?(invoice_id, evaluation),
        else: linked?(invoice_id, evaluation, link_counts)

    cond do
      MapSet.member?(evaluation.refused, {invoice_id, transaction_id}) ->
        :refused

      invoice_linked? ->
        :invoice_linked_elsewhere

      linked?(transaction_id, evaluation, link_counts) ->
        :transaction_linked_elsewhere

      # Whoever skips both sides says neither waits for anything, not that they do not belong together.
      match?(
        {:skipped_transaction, :skipped_invoice},
        {evaluation.decided[transaction_id], evaluation.decided[invoice_id]}
      ) ->
        :skipped_both

      true ->
        evaluation.decided[transaction_id] || evaluation.decided[invoice_id] ||
          late_partner([invoice_id, transaction_id], evaluation)
    end
  end

  defp refunded?(invoice_id, evaluation) do
    Enum.any?(evaluation.links, fn {{linked_id, transaction_id}, _link} ->
      linked_id == invoice_id and MapSet.member?(evaluation.incoming, transaction_id)
    end)
  end

  # A partner that comes later was counted too, though the copy has no link to it.
  defp linked?(id, evaluation, link_counts) do
    later = if MapSet.member?(evaluation.late_partner, id), do: 1, else: 0
    Map.get(link_counts, id, 0) > later
  end

  defp late_partner(ids, evaluation),
    do: if(Enum.any?(ids, &MapSet.member?(evaluation.late_partner, &1)), do: :late_partner)

  defp judged(verdict, reason, link, evaluation) do
    history = evaluation.links[link.pair]
    # A pair the inbox recommends was not made at any time.
    made = if is_map_key(link, :at), do: Map.take(link, [:at, :source, :score])

    link
    |> Map.take([:side, :pair])
    |> Map.merge(%{
      verdict: verdict,
      reason: reason,
      refund?: Map.get(link, :refund?) || match?(%{refund?: true}, evaluation.proposals[link.pair]),
      made: made,
      history_at: history && history.at,
      earlier?: made != nil and by_hand?(verdict, reason, :same) and history.at - made.at > @hour,
      later?:
        by_hand?(verdict, reason, :left) and
          history.at - first_match_at(link.pair, evaluation) > @hour,
      held_back?: made != nil and verdict != :same and held_back?(link, evaluation),
      proposal: evaluation.proposals[link.pair]
    })
  end

  defp by_hand?(verdict, reason, verdict), do: reason in @by_hand
  defp by_hand?(_verdict, _reason, _wanted), do: false

  # The end of the hour in which both sides were there.
  defp first_match_at({invoice_id, transaction_id}, %{arrivals: arrivals}) do
    arrived_at = max(Map.fetch!(arrivals, invoice_id), Map.fetch!(arrivals, transaction_id))
    (floor(arrived_at / @hour) + 1) * @hour
  end

  defp held_back?(%{pair: {invoice_id, transaction_id}, at: at}, %{arrivals: arrivals, delays: delays} = evaluation) do
    Enum.any?(Map.keys(evaluation.links), fn {linked_invoice_id, linked_transaction_id} ->
      (linked_invoice_id == invoice_id and
         late?(arrivals[linked_transaction_id], delays.payments, at)) or
        (linked_transaction_id == transaction_id and
           late?(arrivals[linked_invoice_id], delays.invoices, at))
    end)
  end

  # Matching at the end of an hour does not see what arrives at that very moment.
  defp late?(arrived_at, delay, at), do: arrived_at >= at and arrived_at - delay < at

  defp arrived_in_time?(_pair, _evaluation, nil), do: true

  defp arrived_in_time?({invoice_id, transaction_id}, %{arrivals: arrivals}, until),
    do: Map.fetch!(arrivals, invoice_id) < until and Map.fetch!(arrivals, transaction_id) < until

  defp in_range?(at, %{from: from, until: until}), do: (is_nil(from) or at >= from) and (is_nil(until) or at < until)

  defp quarter(at) do
    date = at |> trunc() |> DateTime.from_unix!() |> LocalDate.of()
    "#{date.year}-Q#{Date.quarter_of_year(date)}"
  end

  @doc "The counts, without any id. Organizations are lettered in the order they were created."
  @spec text([evaluation()], keyword(), [String.t()]) :: String.t()
  def text(evaluations, options, differing_tables) do
    organizations =
      for %{letter: letter} = evaluation <- evaluations, side <- [:cost, :sales] do
        {"#{letter} #{side}", "Organization #{letter}, #{side(side)}", only(evaluation, side)}
      end

    all = %{
      links: Enum.flat_map(evaluations, & &1.links),
      recommended: Enum.flat_map(evaluations, & &1.recommended),
      standing: Enum.flat_map(evaluations, & &1.standing)
    }

    sides =
      for side <- [:cost, :sales], do: {"all #{side}", "All, #{side(side)}", only(all, side)}

    refunds = {"refunds", "Refunds of cost invoices", filter(all, & &1.refund?)}
    groups = organizations ++ sides ++ [refunds, {"all", "All", all}]
    columns = for {column, _title, group} <- groups, do: {column, group}

    Enum.join(
      [
        header(evaluations, options, differing_tables),
        headline(all.links),
        summary(columns),
        groups(columns),
        kept(columns),
        proposals(columns)
      ] ++
        for({_column, title, group} <- groups, do: section(title, group.links)),
      "\n\n"
    )
  end

  defp only(evaluation, side), do: filter(evaluation, &(&1.side == side))

  defp filter(evaluation, wanted?) do
    Map.new([:links, :recommended, :standing], fn key ->
      {key, Enum.filter(Map.fetch!(evaluation, key), wanted?)}
    end)
  end

  defp headline(links) do
    for_result =
      for {several?, label} <- [{false, "one to one"}, {true, "one to several"}] do
        proposals = links |> Enum.filter(&(&1.several? == several?)) |> looked_at()
        places = Enum.map(proposals, & &1.transactions)
        listed = Enum.filter(places, &is_integer/1)

        "True partner in the list (#{label}): #{length(listed)} of #{length(places)}; " <>
          "as the top candidate: #{Enum.count(listed, &(&1 == 1))}; " <>
          "as the inbox recommendation: #{Enum.count(proposals, &(&1.inbox == :this))}; " <>
          "absent: #{length(places) - length(listed)}"
      end

    Enum.join(for_result, "\n")
  end

  defp looked_at(links), do: for(%{verdict: verdict, proposal: %{} = it} <- links, verdict in [:same, :left], do: it)

  defp summary(columns) do
    count = fn label, counted? ->
      [label | Enum.map(columns, fn {_, group} -> Enum.count(group.links, counted?) end)]
    end

    wide_table([
      ["Automatic links and history" | Enum.map(columns, &elem(&1, 0))],
      count.("automatic links made", &(&1.verdict != :left)),
      count.("  agree with history (true positives)", &(&1.verdict == :same)),
      count.("  contradict history (false positives)", &(&1.verdict == :different)),
      count.("  unjudged", &(&1.verdict == :unjudged)),
      count.("  made while the true partner was held back", & &1.held_back?),
      count.("pairs of history the pass did not link", &(&1.verdict == :left)),
      count.(
        "  a person linked over 1 h after matching could",
        &(&1.later? and &1.reason == :person)
      ),
      count.("  the same, not known who linked", &(&1.later? and &1.reason == :unknown))
    ])
  end

  # An invoice with all its transfers in history, or a transfer with all its invoices, is one group.
  defp groups(columns) do
    groups =
      for {_, group} <- columns do
        history = Enum.filter(group.links, &(&1.verdict in [:same, :left]))

        for position <- [0, 1],
            {_id, [_first, _second | _] = pairs} <-
              Enum.group_by(history, &elem(&1.pair, position)),
            do: Enum.count(pairs, &(&1.verdict == :same)) / length(pairs)
      end

    count = fn label, counted? -> [label | Enum.map(groups, &Enum.count(&1, counted?))] end

    wide_table([
      [
        "Invoices and transfers with several partners in history"
        | Enum.map(columns, &elem(&1, 0))
      ],
      count.("  the pass linked all of them", &(&1 == 1)),
      count.("  the pass linked a part of them", &(&1 > 0 and &1 < 1)),
      count.("  the pass linked none", &(&1 == 0))
    ])
  end

  # By the words themselves, so that a reason the matching code gains later has its row too.
  defp kept(columns) do
    left =
      for {_, group} <- columns,
          do: group.links |> Enum.filter(&(&1.verdict == :left)) |> looked_at()

    count = fn label, counted? -> [label | Enum.map(left, &Enum.count(&1, counted?))] end
    first? = &(&1.transactions == 1 and &1.invoices == 1)

    # The last column holds all pairs.
    words = left |> List.last() |> Enum.frequencies_by(& &1.kept_by)

    rows =
      for {word, _count} <- Enum.sort_by(words, fn {word, count} -> {-count, word} end),
          row <- [
            count.("  #{word}", &(&1.kept_by == word)),
            count.("    true partner first in both lists", &(&1.kept_by == word and first?.(&1))),
            count.("    otherwise", &(&1.kept_by == word and not first?.(&1)))
          ],
          List.last(row) > 0,
          do: row

    wide_table([
      ["Pairs the pass did not link, by what kept them" | Enum.map(columns, &elem(&1, 0))] | rows
    ])
  end

  defp proposals(columns) do
    groups =
      for {several?, label} <- [{false, "one to one"}, {true, "one to several"}] do
        looked_at =
          for {_, group} <- columns,
              do: group.links |> Enum.filter(&(&1.several? == several?)) |> looked_at()

        count = fn label, counted? -> [label | Enum.map(looked_at, &Enum.count(&1, counted?))] end

        [["Proposals before the link, #{label}" | Enum.map(columns, &elem(&1, 0))]] ++
          places("the transaction in the invoice's list", :transactions, count) ++
          places("the invoice in the transaction's list", :invoices, count) ++
          [
            count.("inbox: would recommend this pair", &(&1.inbox == :this)),
            count.("inbox: would recommend another for one of them", &(&1.inbox == :another)),
            count.("inbox: would recommend nothing for them", &(&1.inbox == :none))
          ]
      end

    inbox =
      for {key, label} <- [
            recommended: "Pairs the inbox would recommend in hours with a history pair",
            standing: "Pairs the inbox would recommend at the end"
          ] do
        count = fn label, counted? ->
          [label | Enum.map(columns, fn {_, group} -> Enum.count(group[key], counted?) end)]
        end

        reasons =
          for {reason, label} <- @reasons,
              row = count.("    #{label}", &(&1.verdict == :different and &1.reason == reason)),
              Enum.any?(tl(row), &(&1 > 0)),
              do: row

        [
          [label | Enum.map(columns, &elem(&1, 0))],
          count.("  history made the same link", &(&1.verdict == :same)),
          count.("  history settled one of them differently", &(&1.verdict == :different))
        ] ++ reasons ++ [count.("  unjudged", &(&1.verdict == :unjudged))]
      end

    Enum.map_join(groups ++ inbox, "\n\n", &wide_table/1)
  end

  defp places(label, key, count) do
    absent =
      for {condition, reason} <- @conditions,
          row = count.("    #{reason}", &(&1[key] == condition)),
          Enum.any?(tl(row), &(&1 > 0)),
          do: row

    [
      count.("#{label}: 1st", &(&1[key] == 1)),
      count.("  2nd or 3rd", &(&1[key] in [2, 3])),
      count.("  lower", &(is_integer(&1[key]) and &1[key] > 3)),
      count.("  absent", &is_atom(&1[key]))
    ] ++ absent
  end

  defp wide_table(rows) do
    Enum.map_join(rows, "\n", fn [label | cells] ->
      String.pad_trailing(label, 60) <>
        Enum.map_join(cells, &(&1 |> to_string() |> String.pad_leading(10)))
    end)
  end

  defp header(evaluations, options, differing_tables) do
    state =
      if differing_tables == [],
        do: "yes",
        else: "NO, differ: #{Enum.join(differing_tables, ", ")}"

    passes =
      Enum.map_join(evaluations, "\n", fn evaluation ->
        "Organization #{evaluation.letter}: #{evaluation.hour_count} hours with an arrival or a decision, " <>
          "matching ran #{evaluation.pass_count} times, proposals were looked at in #{evaluation.look_count}"
      end)

    """
    Transactions that arrived from #{options[:from] || "the first"} until #{options[:until] || "the last"}
    Late by days: payments #{options[:delay_payments] || 0}, invoices #{options[:delay_invoices] || 0}
    Groups of payments that no title names: #{if options[:unnamed_groups], do: "on", else: "off, as in production"}
    #{passes}
    #{failures(evaluations)}
    Final state matches history: #{state}\
    """
  end

  # The kind of an error holds nothing of the record it failed on (`Firmowid.ErrorKind`).
  defp failures(evaluations) do
    counts =
      evaluations
      |> Enum.flat_map(& &1.failures)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.map(fn {kind, counts} -> {kind, Enum.sum(counts)} end)
      |> Enum.sort_by(fn {kind, count} -> {-count, kind} end)

    total = counts |> Enum.map(&elem(&1, 1)) |> Enum.sum()

    Enum.join(
      [
        "Records the matching pass failed on, counted in each hour they failed in: #{total}"
        | for({kind, count} <- counts, do: "  #{kind}: #{count}")
      ],
      "\n"
    )
  end

  defp section(title, links) do
    {several, single} = Enum.split_with(links, & &1.several?)
    quarters = single |> Enum.group_by(& &1.quarter) |> Enum.sort()

    rows =
      [["", "in history", "same", "left", "different", "unjudged"]] ++
        for({quarter, links} <- quarters, do: [quarter | verdicts(links)]) ++
        [["one to one" | verdicts(single)], ["one to several" | verdicts(several)]]

    [title, table(rows), sources(single), reasons(links)]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n")
  end

  defp verdicts(links) do
    counts = Enum.frequencies_by(links, & &1.verdict)
    count = &Map.get(counts, &1, 0)

    [
      count.(:same) + count.(:left),
      count.(:same),
      count.(:left),
      count.(:different),
      count.(:unjudged)
    ]
  end

  defp sources(links) do
    decided = links |> Enum.filter(&(&1.verdict in [:same, :left])) |> Enum.group_by(& &1.reason)

    rows =
      for {source, label} <- @sources, is_map_key(decided, source) do
        links = decided[source]
        same = Enum.filter(links, &(&1.verdict == :same))
        earlier = if source in @by_hand, do: Enum.count(same, & &1.earlier?), else: "-"
        [label, length(links), length(same), length(links) - length(same), earlier]
      end

    if rows == [],
      do: "",
      else: table([["one to one, linked by", "in history", "same", "left", "over 1 h before"] | rows])
  end

  defp reasons(links) do
    counts = links |> Enum.filter(&(&1.verdict == :different)) |> Enum.frequencies_by(& &1.reason)

    lines =
      for {reason, label} <- @reasons,
          is_map_key(counts, reason),
          do: "  different: #{label}: #{counts[reason]}"

    Enum.join(lines, "\n")
  end

  defp table(rows) do
    Enum.map_join(rows, "\n", fn [label | cells] ->
      "  " <>
        String.pad_trailing(label, 34) <>
        Enum.map_join(cells, &(&1 |> to_string() |> String.pad_leading(16)))
    end)
  end

  @doc "One tab-separated row per link, with the ids. Private when the copy is."
  @spec details([evaluation()]) :: String.t()
  def details(evaluations) do
    rows =
      for %{letter: letter, links: links} <- evaluations, link <- links do
        {invoice_id, transaction_id} = link.pair
        made = link.made || %{at: nil, source: nil, score: nil}
        proposal = link.proposal || %{transactions: nil, invoices: nil, inbox: nil}

        # What the pass linked has the score it was linked with.
        kept =
          if link.verdict == :left and link.proposal,
            do: link.proposal,
            else: %{score: nil, kept_by: nil, features: nil}

        [
          letter,
          link.side,
          link.verdict,
          link.reason,
          if(link.several?, do: "several", else: "one"),
          link.quarter,
          invoice_id,
          transaction_id,
          made.source,
          made.score || kept.score,
          time(made.at),
          time(link.history_at),
          proposal.transactions,
          proposal.invoices,
          proposal.inbox,
          kept.kept_by,
          json(kept.features),
          joint(link)
        ]
      end

    header =
      ~w(organization side verdict reason partners quarter invoice_id transaction_id source score made_at history_at
        place_in_invoice_list place_in_transaction_list inbox kept_by features joint)

    Enum.map_join([header | rows], &(Enum.join(&1, "\t") <> "\n"))
  end

  # What the invoice and what the transfer say about being linked to several, before the pass ran.
  defp joint(%{proposal: %{joint: %{} = joint}}), do: "invoice:#{joint.invoice},transfer:#{joint.transfer}"

  defp joint(_link), do: nil

  defp json(nil), do: nil

  # Sorted, since a map gives its keys in no order one can rely on.
  defp json(features), do: features |> Map.from_struct() |> Enum.sort() |> Jason.OrderedObject.new() |> Jason.encode!()

  defp time(nil), do: nil
  defp time(at), do: at |> trunc() |> DateTime.from_unix!() |> DateTime.to_iso8601()

  defp side(:cost), do: "cost invoices"
  defp side(:sales), do: "sales invoices"
end
