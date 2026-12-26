defmodule Firmowid.Invoicing.Matching.Training do
  @moduledoc """
  Trains the matching model on what organizations already decided and compares it with the model in use.

  `mix matching.train` runs it; the matching-training skill tells when and how. It computes the
  features with `ParametrizedResult`, as matching does, so the two cannot drift apart.
  """

  alias Firmowid.Currencies.Converter
  alias Firmowid.Currencies.DatabaseCache
  alias Firmowid.Currencies.ExchangeRate
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.RegressionPredictor
  alias Firmowid.Invoicing.Matching.Training.Decisions
  alias Firmowid.Invoicing.Matching.Training.Evaluation
  alias Firmowid.Invoicing.Matching.Training.LogisticRegression
  alias Firmowid.Invoicing.RecommendationThresholds
  alias Firmowid.SystemActor

  @type evaluation :: %{
          model: :in_use | :trained,
          held_out: :none | :invoice | :organization | :time,
          kind: :all | :card | :cost | :sales,
          result: Evaluation.result()
        }

  @type t :: %{
          decisions: [Decisions.t()],
          model: LogisticRegression.t(),
          threshold: float(),
          evaluations: [evaluation()],
          worst: [{float(), Decisions.t(), map()}]
        }

  @doc """
  Trains a model on the decisions of the given organizations. Those of others that the database may
  hold are not read.
  """
  @spec run([Ash.UUID.t(), ...]) :: t()
  def run([_ | _] = organization_ids) do
    use_stored_rates()

    decisions =
      Enum.flat_map(organization_ids, fn id ->
        decisions = Decisions.load(id)

        if not Enum.any?(decisions, &Decisions.paid?/1),
          do: raise("No invoice of organization #{id} is linked to its payment in this database")

        decisions
      end)

    features = features()

    # Without a second organization nothing tells how the model does in one it has not seen.
    splits =
      if match?([_, _ | _], organization_ids),
        do: [:invoice, :time, :organization],
        else: [:invoice, :time]

    held_out = Enum.map(splits, &{&1, Evaluation.held_out(decisions, features, &1)})
    judged = Enum.map(held_out, &elem(&1, 1))
    threshold = Evaluation.safe_threshold(judged, RegressionPredictor.auto_match_threshold())

    models =
      in_use(decisions, held_out[:time], features) ++
        for({split, judged} <- held_out, do: {:trained, split, judged, threshold})

    evaluations =
      for {model, split, {decisions, score}, automatic} <- models,
          kind <- [:all, :card, :cost, :sales] do
        thresholds = %{proposal: RecommendationThresholds.high_threshold(), automatic: automatic}
        decisions = Enum.filter(decisions, &(kind in [:all, &1.kind]))

        %{
          model: model,
          held_out: split,
          kind: kind,
          result: Evaluation.summary({decisions, score}, thresholds)
        }
      end

    %{
      decisions: decisions,
      model: Evaluation.fit(decisions, features),
      threshold: threshold,
      evaluations: evaluations,
      worst: judged |> Evaluation.worst() |> Enum.take(10)
    }
  end

  # On all decisions, and on the newest ones that the model fitted to the older is judged by. The
  # model in use cannot score pairs without a feature it weighs.
  defp in_use(decisions, {newest, _score}, features) do
    score = fn _decision, pair -> RegressionPredictor.score(pair.features) end
    threshold = RegressionPredictor.auto_match_threshold()

    if RegressionPredictor.features() -- features == [],
      do: [
        {:in_use, :none, {decisions, score}, threshold},
        {:in_use, :time, {newest, score}, threshold}
      ],
      else: []
  end

  @doc "The contents of `model.json`, which `RegressionPredictor` reads."
  @spec encode(LogisticRegression.t(), float()) :: String.t()
  def encode(%LogisticRegression{} = model, threshold) do
    coefficients =
      Enum.zip_with(model.features, model.weights, fn feature, weight ->
        ~s(    { "feature": "#{feature}", "weight": #{Float.round(weight, 6)} })
      end)

    """
    {
      "auto_match_threshold": #{threshold},
      "bias": #{Float.round(model.bias, 6)},
      "coefficients": [
    #{Enum.join(coefficients, ",\n")}
      ]
    }
    """
  end

  # The order the model has, then the features it does not know yet, so a retraining reads as a diff.
  defp features do
    known = RegressionPredictor.features()
    all = ParametrizedResult.__struct__() |> Map.from_struct() |> Map.keys()

    Enum.filter(known, &(&1 in all)) ++ Enum.sort(all -- known)
  end

  # The rates the application had stored are converted with, and a day without them takes those of the
  # nearest day, so training asks no service. A database without any, such as the seeds, keeps the
  # fixed rates of development.
  defp use_stored_rates do
    actor = %SystemActor{org_id: nil, role: :exchange_rate_cache}

    case Enum.sort_by(ExchangeRate.read!(actor: actor), & &1.cache_date, Date) do
      [] ->
        :ok

      stored ->
        Application.put_env(:firmowid, Converter, rates_provider: :api)

        rates =
          Enum.map(stored, &{&1.cache_date, DatabaseCache.convert_rates_to_decimal(&1.rates)})

        for date <- Date.range(~D[2000-01-01], Date.utc_today()) do
          {_day, nearest} = Enum.min_by(rates, fn {day, _rates} -> abs(Date.diff(day, date)) end)
          Cachex.put!(:currencies, date, nearest)
        end

        :ok
    end
  end
end
