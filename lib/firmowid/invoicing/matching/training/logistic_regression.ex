defmodule Firmowid.Invoicing.Matching.Training.LogisticRegression do
  @moduledoc """
  Fits the weights of a logistic regression with an L2 penalty by Newton's method.

  The problem is convex and has a dozen weights, so it converges to the one optimum in a few steps:
  the same decisions always give the same model, without a learning rate or a seed.
  """

  @enforce_keys [:features, :weights, :bias]
  defstruct [:features, :weights, :bias]

  @type t :: %__MODULE__{features: [atom()], weights: [float()], bias: float()}

  # The usual strength (scikit-learn's default). It keeps a feature seen a few times from getting an
  # extreme weight.
  @penalty 1.0

  @max_steps 50
  @tolerance 1.0e-8

  @doc "Fits a model to pairs of a feature vector, in the order of `features`, and whether it is a match."
  @spec fit([{[float()], boolean()}], [atom()]) :: t()
  def fit(rows, features) do
    if rows |> Enum.uniq_by(fn {_vector, match?} -> match? end) |> length() < 2 do
      raise "Too few decisions: a part of them to train on has no matches or no wrong pairs"
    end

    size = length(features) + 1
    x = Nx.tensor(Enum.map(rows, fn {vector, _match?} -> vector ++ [1.0] end), type: :f64)

    y =
      Nx.tensor(Enum.map(rows, fn {_vector, match?} -> [if(match?, do: 1.0, else: 0.0)] end),
        type: :f64
      )

    # The bias, the last column, is not penalized.
    penalty = Nx.tensor(List.duplicate([@penalty], size - 1) ++ [[0.0]], type: :f64)

    solution =
      descend(x, y, penalty, Nx.broadcast(Nx.tensor(0.0, type: :f64), {size, 1}), @max_steps)

    {weights, [bias]} = solution |> Nx.to_flat_list() |> Enum.split(size - 1)

    %__MODULE__{features: features, weights: weights, bias: bias}
  end

  defp descend(_x, _y, _penalty, _weights, 0), do: raise("The matching model did not converge")

  defp descend(x, y, penalty, weights, steps) do
    probability = x |> Nx.dot(weights) |> Nx.sigmoid()
    transposed = Nx.transpose(x)

    gradient =
      transposed |> Nx.dot(Nx.subtract(probability, y)) |> Nx.add(Nx.multiply(penalty, weights))

    curvature = Nx.multiply(probability, Nx.subtract(1.0, probability))

    hessian =
      transposed
      |> Nx.dot(Nx.multiply(x, curvature))
      |> Nx.add(Nx.make_diagonal(Nx.flatten(penalty)))

    step = Nx.LinAlg.solve(hessian, gradient)
    weights = Nx.subtract(weights, step)

    if step |> Nx.abs() |> Nx.reduce_max() |> Nx.to_number() < @tolerance,
      do: weights,
      else: descend(x, y, penalty, weights, steps - 1)
  end

  @doc "The probability that a pair with these features is a match."
  @spec probability(t(), struct()) :: float()
  def probability(%__MODULE__{} = model, features) do
    model.features
    |> Enum.zip_reduce(model.weights, model.bias, fn feature, weight, sum ->
      sum + weight * Map.fetch!(features, feature)
    end)
    |> sigmoid()
  end

  defp sigmoid(value), do: 1.0 / (1.0 + :math.exp(-max(-500.0, min(500.0, value))))
end
