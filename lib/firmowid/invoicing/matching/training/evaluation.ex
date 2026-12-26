defmodule Firmowid.Invoicing.Matching.Training.Evaluation do
  @moduledoc """
  Tells how a matching model would have decided the `Decisions` of a database.

  A model that is being trained is judged only by decisions it has not learned from: they are split
  into folds, and each fold is scored by a model fitted to the others.
  """

  alias Firmowid.Invoicing.Matching.Training.Decisions
  alias Firmowid.Invoicing.Matching.Training.LogisticRegression

  @folds 5

  # How far above the best wrong pair the automatic threshold is set, in log odds: a pair must be
  # nearly three times as likely as the worst mistake seen.
  @margin 1.0

  # A pair is never linked without asking when the model itself doubts it, however far below the
  # wrong pairs of the database are.
  @lowest_threshold 0.95

  @type score :: (Decisions.t(), pair :: map() -> float())

  @type result :: %{
          paid: non_neg_integer(),
          best_first: non_neg_integer(),
          proposed: {right :: non_neg_integer(), wrong :: non_neg_integer()},
          linked: {right :: non_neg_integer(), wrong :: non_neg_integer()}
        }

  @doc """
  Scores of a model fitted to the other folds. Folds by `:invoice` tell how it does in the companies
  it knows, by `:organization` in a company it has never seen.
  """
  @spec held_out([Decisions.t()], [atom()], :invoice | :organization) :: score()
  def held_out(decisions, features, by) do
    models =
      for fold <- decisions |> Enum.map(&fold(&1, by)) |> Enum.uniq(), into: %{} do
        {fold, decisions |> Enum.reject(&(fold(&1, by) == fold)) |> fit(features)}
      end

    fn decision, pair ->
      LogisticRegression.probability(models[fold(decision, by)], pair.features)
    end
  end

  # The hash keeps an invoice in its fold from one run to another.
  defp fold(decision, :invoice), do: :erlang.phash2(decision.invoice_id, @folds)
  defp fold(decision, :organization), do: decision.organization_id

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
  @spec worst([Decisions.t()], [score()]) :: [{float(), Decisions.t(), map()}]
  def worst(decisions, scores) do
    wrong =
      for decision <- decisions,
          pair <- decision.pairs,
          not pair.match? and not pair.contradicted?,
          do: {scores |> Enum.map(& &1.(decision, pair)) |> Enum.max(), decision, pair}

    Enum.sort_by(wrong, &elem(&1, 0), :desc)
  end

  @doc "The lowest threshold that links none of the wrong pairs at any of the scores, with a margin."
  @spec safe_threshold([Decisions.t()], [score()]) :: float()
  def safe_threshold(decisions, scores) do
    {worst, _decision, _pair} = decisions |> worst(scores) |> hd()
    safe = 1.0 / (1.0 + (1.0 - worst) / worst * :math.exp(-@margin))

    # Rounded here, so what is written is what was evaluated.
    safe |> max(@lowest_threshold) |> Float.round(6)
  end

  @doc """
  What a model does: whether the payment of a paid invoice comes first, whether what the inbox
  proposes (from `proposal`) and what is linked without asking (from `automatic`) is right.
  """
  @spec summary([Decisions.t()], score(), %{proposal: float(), automatic: float()}) :: result()
  def summary(decisions, score, thresholds) do
    scored =
      Enum.map(decisions, fn decision -> Enum.map(decision.pairs, &{score.(decision, &1), &1}) end)

    paid =
      Enum.filter(scored, fn pairs -> Enum.any?(pairs, fn {_score, pair} -> pair.match? end) end)

    %{
      paid: length(paid),
      best_first: Enum.count(paid, fn pairs -> pairs |> best() |> elem(1) |> Map.fetch!(:match?) end),
      proposed: right_and_wrong(scored, fn {score, _pair} -> score >= thresholds.proposal end),
      linked:
        right_and_wrong(scored, fn {score, pair} ->
          score >= thresholds.automatic and not pair.contradicted?
        end)
    }
  end

  defp right_and_wrong(scored, chosen?) do
    chosen =
      for pairs <- scored,
          {_score, pair} <- [pairs |> Enum.filter(chosen?) |> best()],
          do: pair.match?

    {Enum.count(chosen, & &1), Enum.count(chosen, &(not &1))}
  end

  defp best(pairs), do: Enum.max_by(pairs, &elem(&1, 0), fn -> nil end)
end
