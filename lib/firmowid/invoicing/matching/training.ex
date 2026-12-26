defmodule Firmowid.Invoicing.Matching.Training do
  @moduledoc """
  Trains the matching model on what a database already decided and compares it with the model in use.

  `mix matching.train` runs it; the matching-training skill tells when and how. It computes the
  features with `ParametrizedResult`, as matching does, so the two cannot drift apart.
  """

  alias Firmowid.Core.Organization
  alias Firmowid.Currencies.Converter
  alias Firmowid.Currencies.DatabaseCache
  alias Firmowid.Currencies.ExchangeRate
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.RegressionPredictor
  alias Firmowid.Invoicing.Matching.Training.Decisions
  alias Firmowid.Invoicing.Matching.Training.Evaluation
  alias Firmowid.Invoicing.Matching.Training.LogisticRegression
  alias Firmowid.Invoicing.RecommendationThresholds
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @type evaluation :: %{
          model: :in_use | :trained,
          folds: :none | :invoice | :organization,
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

  @doc "Reads the decisions of every organization in the database and trains a model on them."
  @spec run() :: t()
  def run do
    use_stored_rates()

    decisions = Enum.flat_map(organization_ids(), &Decisions.load/1)
    features = features()

    if decisions
       |> Enum.filter(&Decisions.paid?/1)
       |> Enum.uniq_by(& &1.organization_id)
       |> length() < 2 do
      raise "Training needs paid invoices of at least two organizations, to tell how a model does in one it has not seen"
    end

    by_invoice = Evaluation.held_out(decisions, features, :invoice)
    by_organization = Evaluation.held_out(decisions, features, :organization)
    threshold = Evaluation.safe_threshold(decisions, [by_invoice, by_organization])

    # The model in use cannot score pairs without a feature it weighs.
    in_use =
      if RegressionPredictor.features() -- features == [] do
        [
          {:in_use, :none, fn _decision, pair -> RegressionPredictor.score(pair.features) end,
           RegressionPredictor.auto_match_threshold()}
        ]
      else
        []
      end

    models =
      in_use ++
        [
          {:trained, :invoice, by_invoice, threshold},
          {:trained, :organization, by_organization, threshold}
        ]

    evaluations =
      for {model, folds, score, automatic} <- models, kind <- [:all, :card, :cost, :sales] do
        thresholds = %{proposal: RecommendationThresholds.high_threshold(), automatic: automatic}

        result =
          decisions
          |> Enum.filter(&(kind in [:all, &1.kind]))
          |> Evaluation.summary(score, thresholds)

        %{model: model, folds: folds, kind: kind, result: result}
      end

    %{
      decisions: decisions,
      model: Evaluation.fit(decisions, features),
      threshold: threshold,
      evaluations: evaluations,
      worst: decisions |> Evaluation.worst([by_invoice, by_organization]) |> Enum.take(10)
    }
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

  defp organization_ids do
    # cross_tenant_reader: the ids only; each organization's decisions are read in its own scope.
    Organization
    |> Ash.Query.select([:id])
    |> Ash.Query.sort(:id)
    |> Ash.read!(scope: %Scope{actor: %SystemActor{org_id: nil, role: :cross_tenant_reader}, tenant: nil})
    |> Enum.map(& &1.id)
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
