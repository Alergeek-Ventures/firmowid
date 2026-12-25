defmodule Firmowid.Billing do
  @moduledoc """
  Ash domain for billing catalogs, monthly organization snapshots and the subscriptions
  organizations buy through Stripe.
  """

  use Ash.Domain, extensions: [AshAi]

  alias Firmowid.Billing.PlanUsage
  alias Firmowid.Billing.Snapshot
  alias Firmowid.Billing.Subscription
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  tools do
    tool :get_plan_usage, PlanUsage, :current do
      annotations title: "Get the plan and its usage",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Get the company's current plan, what it includes, how much of each limit is used now and what the other plans offer. " <>
                    "plan is free, mini, przedsiebiorca (shown as Przedsiębiorca), firma (shown as Firma) or no_plan, " <>
                    "which means access is blocked. usage and limits share their keys: users with the owner " <>
                    "(the 2 people with the accountant role who are in the company the longest take no seat and do " <>
                    "not count), bank_institutions with a synchronized account, active_projects, and this month's ocr_documents " <>
                    "(uploaded files read automatically; invoices from KSeF, issued ones and typed ones do not " <>
                    "count) and assistant_questions. A limit is a number or unlimited, and over_limit names the " <>
                    "exceeded ones. Prices are net PLN. No plan limits how many invoices are issued or received. " <>
                    "Payment dates, the card and Firmowid's own invoices are only in the subscription settings."
    end

    tool :list_billing_snapshots, Snapshot, :list do
      annotations title: "List billing snapshots",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List this organization's frozen monthly billing snapshots: the plan it had that month and the " <>
                    "usage counted when the month froze. month is the first day of the frozen month and " <>
                    "frozen_at when it was frozen, so the newest snapshot is a past month, never the current " <>
                    "one. active_non_owner_users_count excludes the owner, active_accountants_count is how many of " <>
                    "those have the accountant role (the plan counts only those above 2; nil for months frozen " <>
                    "before they were counted), synced_bank_accounts_count counts " <>
                    "synchronized bank accounts, synced_bank_institutions_count the distinct banks behind them, " <>
                    "and active_projects_count projects not archived; the last two are nil for months frozen " <>
                    "before they were counted. billing_plan is the plan in force that month. Only admins can " <>
                    "read snapshots."

      select [
        :id,
        :month,
        :billing_plan,
        :manual_external_invoices_count,
        :synced_bank_accounts_count,
        :synced_bank_institutions_count,
        :active_non_owner_users_count,
        :active_accountants_count,
        :active_projects_count,
        :frozen_at,
        :inserted_at,
        :updated_at
      ]
    end
  end

  resources do
    resource Snapshot do
      define :list_billing_snapshots_global, action: :read_global
      define :get_billing_snapshot, action: :read, get_by: [:id]
      define :get_billing_snapshot_for_month, action: :by_month, args: [:month]
      define :create_billing_snapshot, action: :create
    end

    resource PlanUsage do
      define :get_plan_usage, action: :current
    end

    resource Subscription do
      define :start_subscription, action: :start
      define :complete_subscription_checkout, action: :complete_checkout, args: [:session_id]
      define :open_subscription_portal, action: :open_portal
      define :get_subscription_details, action: :details
      define :subscription_trial_available?, action: :trial_available?
      define :open_subscription_dashboard, action: :open_dashboard
    end
  end

  authorization do
    authorize :by_default
    require_actor? true
  end

  @doc """
  Returns the scope of the `:billing` system actor, which applies Stripe's subscription
  events to `organization_id`.
  """
  @spec scope(Ash.UUID.t()) :: Scope.t()
  def scope(organization_id) do
    Scope.new!(%SystemActor{org_id: organization_id, role: :billing}, organization_id)
  end

  @doc """
  Returns the id of the organization that sells Firmowid, or `nil` on a self-hosted instance,
  where nobody does.
  """
  @spec seller_organization_id() :: Ash.UUID.t() | nil
  def seller_organization_id do
    :firmowid |> Application.get_env(:billing, []) |> Keyword.get(:seller_organization_id)
  end

  @doc """
  Whether the organization can buy a plan and be a customer at Stripe: somebody sells Firmowid
  here, and it is not the organization itself.
  """
  @spec can_buy_plan?(%{:id => Ash.UUID.t(), optional(atom()) => term()}) :: boolean()
  def can_buy_plan?(organization) do
    seller_id = seller_organization_id()
    seller_id != nil and organization.id != seller_id
  end
end
