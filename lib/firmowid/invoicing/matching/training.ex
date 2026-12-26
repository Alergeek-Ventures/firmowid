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

  # Below it the model itself is in doubt, however low the wrong pairs score.
  @lowest_threshold 0.95

  @type evaluation :: %{
          model: :in_use | :trained,
          judged_by: :learned | :invoice | :organization | :newest | :checked,
          kind: :all | :card | :cost | :sales,
          result: Evaluation.result()
        }

  @type t :: %{
          learned: [Decisions.t()],
          checked: [Decisions.t()],
          model: LogisticRegression.t(),
          threshold: float(),
          evaluations: [evaluation()],
          worst: [{float(), Decisions.t(), map()}],
          unsafe: [{float(), Decisions.t(), map()}]
        }

  @doc """
  Trains a model on the decisions of the organizations in `learn_from` and checks it on those of
  `check_on`, which move no weight and can only raise the threshold. Other organizations the database
  may hold are not read.
  """
  @spec run([Ash.UUID.t(), ...], [Ash.UUID.t()]) :: t()
  def run([_ | _] = learn_from, check_on) do
    use_stored_rates()

    learned = Enum.flat_map(learn_from, &load/1)
    checked = Enum.flat_map(check_on, &load/1)
    features = features()
    model = Evaluation.fit(learned, features)

    # Without one organization the others must still hold matches and wrong pairs to learn from.
    by_organization =
      if Enum.all?(learn_from, fn id ->
           Evaluation.fits?(Enum.reject(learned, &(&1.organization_id == id)))
         end),
         do: [organization: Evaluation.held_out(learned, features, :organization)],
         else: []

    trained =
      [invoice: Evaluation.held_out(learned, features, :invoice)] ++
        by_organization ++
        [
          newest: Evaluation.held_out(learned, features, :time),
          checked: Evaluation.judge(model, checked)
        ]

    judged = Keyword.values(trained)

    # The threshold in use says nothing about other weights, whose scores are on another scale.
    threshold = Evaluation.safe_threshold(judged, @lowest_threshold)
    {newest, _score} = trained[:newest]

    models =
      in_use([learned: learned, newest: newest, checked: checked], features) ++
        for({by, judged} <- trained, do: {:trained, by, judged, threshold})

    evaluations =
      for {model, by, {[_ | _] = decisions, score}, automatic} <- models,
          kind <- [:all, :card, :cost, :sales] do
        thresholds = %{proposal: RecommendationThresholds.high_threshold(), automatic: automatic}
        decisions = if kind == :all, do: decisions, else: Decisions.of_kind(decisions, kind)

        %{
          model: model,
          judged_by: by,
          kind: kind,
          result: Evaluation.summary({decisions, score}, thresholds)
        }
      end

    %{
      learned: learned,
      checked: checked,
      model: model,
      threshold: threshold,
      evaluations: evaluations,
      worst: judged |> Evaluation.worst() |> Enum.take(10),
      unsafe: unsafe(models)
    }
  end

  defp load(organization_id) do
    decisions = Decisions.load(organization_id)

    if not Enum.any?(decisions, &Decisions.paid?/1),
      do: raise("No invoice of organization #{organization_id} is linked to its payment in this database")

    decisions
  end

  # The wrong pairs the model in use would link when the right one is not there.
  defp unsafe(models) do
    judged = for {:in_use, _by, judged, _threshold} <- models, do: judged

    judged
    |> Evaluation.worst()
    |> Enum.filter(fn {score, _decision, _pair} ->
      RegressionPredictor.confident_match?(score)
    end)
  end

  # The model in use cannot score pairs without a feature it weighs.
  defp in_use(judged_by, features) do
    if RegressionPredictor.features() -- features == [] do
      score = fn _decision, pair -> RegressionPredictor.score(pair.features) end

      for {by, decisions} <- judged_by,
          do: {:in_use, by, {decisions, score}, RegressionPredictor.auto_match_threshold()}
    else
      []
    end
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
