defmodule Firmowid.Invoicing.Matching.Training.Evaluation do
  @moduledoc """
  Tells how a matching model would have decided the `Decisions` of a database.

  A model that is being trained is judged only by decisions it has not learned from.
  """

  alias Firmowid.Invoicing.Matching.Training.Decisions
  alias Firmowid.Invoicing.Matching.Training.LogisticRegression

  @folds 5

  # The share of the decisions, the newest ones, that a model fitted to the older ones is judged by.
  @newest 0.2

  # How far above the best wrong pair the automatic threshold is set, in log odds: a pair must be
  # nearly three times as likely as the worst mistake seen.
  @margin 1.0

  @type score :: (Decisions.t(), pair :: map() -> float())

  @typedoc "The decisions a model may be judged by, and its scores of their pairs."
  @type judged :: {[Decisions.t()], score()}

  @type result :: %{
          paid: non_neg_integer(),
          best_first: non_neg_integer(),
          proposed: {right :: non_neg_integer(), wrong :: non_neg_integer()},
          linked: {right :: non_neg_integer(), wrong :: non_neg_integer()},
          worst: float() | nil,
          unsafe: non_neg_integer()
        }

  @doc """
  Scores of a model fitted to other decisions. Folds by `:invoice` and by `:organization` judge
  every decision once, the latter by a model that has seen nothing of its company, so it needs two;
  `:time` fits the model to the older invoices and judges it by the newest, as it will be used.
  """
  @spec held_out([Decisions.t()], [atom()], :invoice | :organization | :time) :: judged()
  def held_out(decisions, features, :time) do
    # Within each organization, so that a model is judged by companies it knows.
    {older, newest} =
      decisions
      |> Enum.group_by(& &1.organization_id)
      |> Enum.map(fn {_organization_id, decisions} -> split_newest(decisions) end)
      |> Enum.unzip()

    older |> Enum.concat() |> fit(features) |> judge(Enum.concat(newest))
  end

  def held_out(decisions, features, by) do
    models =
      for fold <- decisions |> Enum.map(&fold(&1, by)) |> Enum.uniq(), into: %{} do
        {fold, decisions |> Enum.reject(&(fold(&1, by) == fold)) |> fit(features)}
      end

    {decisions,
     fn decision, pair ->
       LogisticRegression.probability(models[fold(decision, by)], pair.features)
     end}
  end

  @doc "Scores of a model for decisions that none of its own came from, such as another company's."
  @spec judge(LogisticRegression.t(), [Decisions.t()]) :: judged()
  def judge(model, decisions),
    do: {decisions, fn _decision, pair -> LogisticRegression.probability(model, pair.features) end}

  defp split_newest(decisions) do
    decisions
    |> Enum.sort_by(&{Date.to_gregorian_days(&1.issued_on), &1.invoice_id})
    |> Enum.split(-ceil(length(decisions) * @newest))
  end

  # The hash keeps an invoice in its fold from one run to another.
  defp fold(decision, :invoice), do: :erlang.phash2(decision.invoice_id, @folds)
  defp fold(decision, :organization), do: decision.organization_id

  @doc "Whether the decisions hold both matches and wrong pairs, which a model needs."
  @spec fits?([Decisions.t()]) :: boolean()
  def fits?(decisions), do: decisions |> Enum.flat_map(& &1.pairs) |> Enum.uniq_by(& &1.match?) |> length() == 2

  @doc "Fits a model to the pairs of the decisions."
  @spec fit([Decisions.t()], [atom()]) :: LogisticRegression.t()
  def fit(decisions, features) do
    rows =
      for decision <- decisions, pair <- decision.pairs do
        {Enum.map(features, &Map.fetch!(pair.features, &1)), pair.match?}
      end

    LogisticRegression.fit(rows, features)
  end

  @doc """
  The wrong pairs with the highest of the scores, which only the threshold keeps from being linked:
  those `Certainty` refuses anyway are left out.
  """
  @spec worst([judged()]) :: [{float(), Decisions.t(), map()}]
  def worst(judged) do
    wrong =
      for {decisions, score} <- judged,
          decision <- decisions,
          pair <- decision.pairs ++ decision.wrong_pairs,
          not pair.match? and not pair.contradicted?,
          do: {score.(decision, pair), decision, pair}

    # Each pair once, at its highest score.
    wrong
    |> Enum.sort_by(&elem(&1, 0), :desc)
    |> Enum.uniq_by(fn {_score, _decision, pair} -> {pair.invoice_id, pair.transaction_id} end)
  end

  @doc """
  The threshold that links none of the wrong pairs at any of the scores, with a margin, as a wrong
  link costs more than a missing one. It is never below `lowest`, whatever the pairs: few wrong
  ones prove little.
  """
  @spec safe_threshold([judged()], float()) :: float()
  def safe_threshold(judged, lowest) do
    case worst(judged) do
      [] ->
        lowest

      [{worst, _decision, _pair} | _] ->
        safe = 1.0 / (1.0 + (1.0 - worst) / worst * :math.exp(-@margin))

        # Rounded here, so what is written is what was evaluated.
        safe |> max(lowest) |> Float.round(6)
    end
  end

  @doc """
  What a model does: whether the payment of a paid invoice comes first, whether what the inbox
  proposes (from `proposal`) and what is linked without asking (from `automatic`) is right, and the
  highest score of a wrong pair that nothing but the threshold keeps from being linked. `unsafe`
  counts those above it: matching links the best pair it has at once, so such a pair is linked when
  the right one comes later or never, which a right pair with a higher score hides in `linked`.
  """
  @spec summary(judged(), %{proposal: float(), automatic: float()}) :: result()
  def summary({decisions, score}, thresholds) do
    wrong = for {score, _decision, _pair} <- worst([{decisions, score}]), do: score

    scored =
      Enum.map(decisions, fn decision -> Enum.map(decision.pairs, &{score.(decision, &1), &1}) end)

    paid =
      Enum.filter(scored, fn pairs -> Enum.any?(pairs, fn {_score, pair} -> pair.match? end) end)

    %{
      paid: length(paid),
      best_first: Enum.count(paid, &first?/1),
      proposed: right_and_wrong(scored, fn {score, _pair} -> score >= thresholds.proposal end),
      linked:
        right_and_wrong(scored, fn {score, pair} ->
          score >= thresholds.automatic and not pair.contradicted?
        end),
      worst: List.first(wrong),
      unsafe: Enum.count(wrong, &(&1 >= thresholds.automatic))
    }
  end

  # A wrong pair with the same score could as well be shown first.
  defp first?(pairs) do
    {right, wrong} = Enum.split_with(pairs, fn {_score, pair} -> pair.match? end)
    [{payment, _pair}] = right
    Enum.all?(wrong, fn {score, _pair} -> score < payment end)
  end

  defp right_and_wrong(scored, chosen?) do
    chosen =
      for pairs <- scored,
          {_score, pair} <- [pairs |> Enum.filter(chosen?) |> best()],
          do: pair.match?

    {Enum.count(chosen, & &1), Enum.count(chosen, &(not &1))}
  end

  # Of equal scores the wrong pair, as either could be taken.
  defp best(pairs), do: Enum.max_by(pairs, fn {score, pair} -> {score, not pair.match?} end, fn -> nil end)
end
