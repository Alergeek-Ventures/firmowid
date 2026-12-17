defmodule Firmowid.LLM do
  @moduledoc """
  Which model each AI feature uses and how its requests travel through OpenRouter.

  Every feature names its model in `config :firmowid, Firmowid.LLM, features: [...]`, so moving
  a feature to another model, of any vendor OpenRouter serves, changes only that configuration.
  When the model fails, OpenRouter tries the feature's fallbacks in order. `routing` holds the
  provider preferences of every request: only the providers that the Data Processing Terms list
  as sub-processors, none that keeps data for training.
  """

  alias Firmowid.LLM.Telemetry

  @typedoc "An AI feature with its own entry in the configuration."
  @type feature ::
          :assistant
          | :cost_description
          | :counterparty_cleanup
          | :counterparty_website
          | :history_reconciliation
          | :item_suggestions
          | :seller_name

  @doc "The ReqLLM model specification of `feature`."
  @spec model(feature()) :: String.t()
  def model(feature), do: "openrouter:" <> Keyword.fetch!(feature_config(feature), :model)

  @doc """
  The ReqLLM options of a request of `feature`: its fallbacks, the routing, the cost,
  and the telemetry that reports the request as `feature`, attributed to
  `attribution` (see `Firmowid.LLM.Telemetry`).
  """
  @spec request_options(feature(), Telemetry.attribution()) :: keyword()
  def request_options(feature, attribution \\ %{}) do
    feature_config = feature_config(feature)

    [
      provider_options: [
        openrouter_models: [
          Keyword.fetch!(feature_config, :model) | Keyword.get(feature_config, :fallbacks, [])
        ],
        openrouter_provider: Keyword.fetch!(config(), :routing),
        # OpenRouter reports what the request cost, including on our own provider keys.
        openrouter_usage: %{include: true}
      ],
      telemetry: Telemetry.marker(feature, attribution)
    ]
  end

  @doc """
  The assistant's model and request options in `scope`: Claude through OpenRouter once the
  company has accepted the current legal texts, which name OpenRouter and Anthropic, and the
  previous direct OpenAI model until then. Once the version is in effect a company without
  acceptance is suspended, so the OpenAI branch can go.
  """
  @spec assistant_choice(Firmowid.Scope.t()) :: {String.t(), keyword()}
  def assistant_choice(%{actor: %{member: %{organization: %{terms_accepted?: accepted?}}}, tenant: _tenant})
      when is_boolean(accepted?) do
    if accepted? do
      {model(:assistant), request_options(:assistant)}
    else
      {"openai:gpt-6-luna", [provider_options: [store: false]]}
    end
  end

  defp feature_config(feature), do: config() |> Keyword.fetch!(:features) |> Keyword.fetch!(feature)

  @doc """
  Drops the organization's data from a ReqLLM error: the request body, which holds
  the whole prompt, and the model's answer a failed validation keeps. The errors of
  AI features reach logs, Sentry and Oban.
  """
  @spec without_data(term()) :: term()
  def without_data(%ReqLLM.Error.API.Request{} = error), do: %{error | request_body: nil}
  def without_data(%ReqLLM.Error.Validation.Error{} = error), do: %{error | context: []}
  def without_data(error), do: error

  defp config, do: Application.fetch_env!(:firmowid, __MODULE__)
end
