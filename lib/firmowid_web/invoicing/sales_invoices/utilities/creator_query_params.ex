defmodule FirmowidWeb.Invoicing.SalesInvoices.Utilities.CreatorQueryParams do
  @moduledoc """
  Canonical parser and encoder for the sales invoice creator URL state.
  """

  @creator_param_keys ~w(szkic_kreatora krok)

  @doc """
  Returns the allowlisted user-facing param keys for creator routes.
  """
  @spec param_keys() :: [String.t()]
  def param_keys, do: @creator_param_keys

  @doc """
  Builds canonical creator route params for a draft step.
  """
  @spec draft_step_params(String.t(), integer()) :: map()
  def draft_step_params(creator_draft_id, step_number) when is_binary(creator_draft_id) and is_integer(step_number) do
    %{szkic_kreatora: creator_draft_id, krok: step_number}
  end

  @doc """
  Normalizes raw creator route params into canonical string-keyed params.
  """
  @spec normalize_return_params(map()) :: {:ok, map()} | :error
  def normalize_return_params(params) when is_map(params) do
    with true <- Enum.all?(Map.keys(params), &(&1 in @creator_param_keys)),
         {:ok, creator_draft_id} <- parse_creator_draft_id(params),
         {:ok, step_number} <- parse_creator_step_number(params) do
      {:ok, %{"szkic_kreatora" => creator_draft_id, "krok" => Integer.to_string(step_number)}}
    else
      _error -> :error
    end
  end

  defp parse_creator_draft_id(%{"szkic_kreatora" => creator_draft_id})
       when is_binary(creator_draft_id) and creator_draft_id != "", do: {:ok, creator_draft_id}

  defp parse_creator_draft_id(_params), do: :error

  defp parse_creator_step_number(%{"krok" => raw_step_number}) when is_binary(raw_step_number) do
    case Integer.parse(raw_step_number) do
      {step_number, ""} when step_number in 1..4 -> {:ok, step_number}
      _error -> :error
    end
  end

  defp parse_creator_step_number(_params), do: :error
end
