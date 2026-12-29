defmodule Firmowid.LLM do
  @moduledoc """
  Which model each AI feature uses and how its requests travel through OpenRouter.

  Every feature names its model in `config :firmowid, Firmowid.LLM, features: [...]`, so moving
  a feature to another model, of any vendor OpenRouter serves, changes only that configuration.
  When the model fails, OpenRouter tries the feature's fallbacks in order. `routing` holds the
  provider preferences of every request: only the providers that the Data Processing Terms list
  as sub-processors, none that keeps data for training.
  """

  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core.Organization
  alias Firmowid.Core.Terms
  alias Firmowid.LLM.Telemetry
  alias Firmowid.SystemActor

  require Ash.Query

  @typedoc "An AI feature with its own entry in the configuration."
  @type feature ::
          :assistant
          | :welcome_assistant
          | :basic_assistant
          | :cost_description
          | :counterparty_cleanup
          | :counterparty_website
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
  Whether the AI features may send the organization's data: only once its owner has accepted
  the legal texts that bind it (`Firmowid.Core.Terms.accepted?/1`), which name OpenRouter. The
  app, the API and MCP keep the others out (`Firmowid.Core.Terms.suspended?/1`), but background
  jobs still run for them, so a feature they reach asks here first and leaves its work for a
  later run.
  """
  @spec allowed?(Ash.UUID.t()) :: boolean()
  def allowed?(organization_id) do
    organization =
      Organization
      |> Ash.Query.filter(id == ^organization_id)
      |> Ash.Query.load([:terms_accepted?, :previous_terms_accepted?])
      |> Ash.read_one!(actor: %SystemActor{org_id: nil, role: :cross_tenant_reader})

    # A job may outlive its organization.
    organization != nil and Terms.accepted?(organization)
  end

  @doc """
  The assistant's model and request options in `scope`: the most capable model on the plans
  with `:advanced_assistant`, and on the other plans a stronger model in the welcome period
  than after it. Raises for a company that has not accepted the legal texts that bind it
  (`Firmowid.Core.Terms.accepted?/1`), which name OpenRouter and Anthropic: only a superuser
  can still start a turn there.
  """
  @spec assistant_choice(Firmowid.Scope.t()) :: {String.t(), keyword()}
  def assistant_choice(%{actor: %{member: %{organization: organization}}, tenant: _tenant}) do
    true = Terms.accepted?(organization)
    feature = assistant_feature(organization)
    {model(feature), request_options(feature)}
  end

  defp assistant_feature(%{billing_plan: plan, in_welcome_period?: welcome?}) when is_boolean(welcome?) do
    cond do
      PlanCatalog.includes?(plan, :advanced_assistant) -> :assistant
      welcome? -> :welcome_assistant
      true -> :basic_assistant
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
