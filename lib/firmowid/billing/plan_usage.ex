defmodule Firmowid.Billing.PlanUsage do
  @moduledoc """
  What the organization's plan includes and how much of it is used now, as the subscription
  settings show it. Reads only Firmowid's own data, never Stripe.
  """
  use Ash.Resource,
    domain: Firmowid.Billing,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Assistant
  alias Firmowid.Billing.Month
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Billing.SnapshotCalculator
  alias Firmowid.Blobs
  alias Firmowid.Checks.ActorRole
  alias Firmowid.Core

  actions do
    action :current, :map do
      description "Return the organization's plan, what it uses this month and what every plan offers."
      allow_nil? false

      constraints fields: [
                    plan: [type: :string, allow_nil?: false],
                    in_welcome_period: [type: :boolean, allow_nil?: false],
                    usage: [type: :map, allow_nil?: false],
                    limits: [type: :map, allow_nil?: false],
                    over_limit: [type: {:array, :string}, allow_nil?: false],
                    plans: [type: {:array, :map}, allow_nil?: false]
                  ]

      run fn _input, context ->
        opts = Ash.Context.to_opts(context)

        organization =
          Core.get_organization!(context.tenant, Keyword.put(opts, :load, [:in_welcome_period?]))

        usage =
          organization
          |> SnapshotCalculator.build_snapshot_attrs!(Month.current())
          |> PlanCatalog.usage()
          |> Map.merge(%{
            ocr_documents: Blobs.count_ocr_documents(opts),
            assistant_questions: Assistant.count_questions_this_month(opts)
          })

        limits =
          organization.billing_plan
          |> PlanCatalog.plan!()
          |> limits(organization.in_welcome_period?)

        {:ok,
         %{
           plan: to_string(organization.billing_plan),
           in_welcome_period: organization.in_welcome_period?,
           usage: usage,
           limits: limits,
           over_limit:
             for(
               {thing, limit} when is_integer(limit) <- limits,
               usage[thing] > limit,
               do: to_string(thing)
             ),
           plans: Enum.map([:free | PlanCatalog.paid_plans()], &offer/1)
         }}
      end
    end
  end

  policies do
    policy action(:current) do
      authorize_if {ActorRole, role: :admin}
    end
  end

  defp limits(rules, welcome_period?) do
    questions =
      if welcome_period?,
        do: rules.welcome_monthly_assistant_questions,
        else: rules.monthly_assistant_questions

    Map.merge(rules.limits, %{
      ocr_documents: rules.monthly_ocr_documents,
      assistant_questions: questions
    })
  end

  defp offer(plan) do
    rules = PlanCatalog.plan!(plan)

    %{
      plan: plan,
      monthly_price_net_pln: rules.monthly_price_pln,
      yearly_price_net_pln: rules.yearly_price_pln,
      features: rules.features,
      limits: limits(rules, false)
    }
  end
end
