defmodule Firmowid.Invoicing.Matching.RegressionPredictor do
  @moduledoc """
  Frozen logistic-regression model for invoice↔transaction matching.

  Its weights are in `model.json` beside this module, by the names of the features in
  `ParametrizedResult`. `mix matching.train --write` writes that file, so it is not edited by hand;
  the matching-training skill tells when and how to retrain.
  """

  alias Firmowid.Invoicing.Matching.ParametrizedResult

  @model_path Path.join(__DIR__, "model.json")
  @external_resource @model_path

  @model @model_path |> File.read!() |> JSON.decode!()

  @features Enum.map(@model["coefficients"], &String.to_atom(&1["feature"]))

  @coefficients Nx.tensor(Enum.map(@model["coefficients"], & &1["weight"]), type: {:f, 32})

  @bias @model["bias"]

  @auto_match_threshold @model["auto_match_threshold"]

  @doc "The features the model weighs, in the order of its weights."
  @spec features() :: [atom()]
  def features, do: @features

  @doc "Returns the match probability (0.0 to 1.0) of a pair's features."
  @spec score(%ParametrizedResult{}) :: float()
  def score(%ParametrizedResult{} = features) do
    @features
    |> Enum.map(&Map.fetch!(features, &1))
    |> Nx.tensor(type: {:f, 32})
    |> Nx.dot(@coefficients)
    |> Nx.add(@bias)
    |> Nx.sigmoid()
    |> Nx.to_number()
  end

  @doc "Whether the score is high enough to link a pair without asking (see also `Certainty`)."
  @spec confident_match?(float()) :: boolean()
  def confident_match?(score), do: score >= @auto_match_threshold

  @doc "The score from which `confident_match?/1` holds."
  @spec auto_match_threshold() :: float()
  def auto_match_threshold, do: @auto_match_threshold
end
