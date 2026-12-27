defmodule Firmowid.Billing.PlanCatalog do
  @moduledoc """
  Shared source of truth for billing plan rules: the price of each plan, the
  limits and the features it includes, as the pricing page offers them.

  `:no_plan` is not an offer. It marks an organization whose access is blocked
  (see the `:access_block` calculation on `Firmowid.Core.User`).
  """

  @type plan :: :no_plan | :free | :mini | :przedsiebiorca | :firma
  @type offered_plan :: :free | :mini | :przedsiebiorca | :firma
  @type money_amount :: Decimal.t()
  @type billing_period :: :monthly | :yearly
  @type limited :: :users | :bank_institutions | :active_projects
  @type limit :: non_neg_integer() | :unlimited

  @typedoc """
  What only some plans include. `:mcp` is the MCP server (ChatGPT, Claude and other
  clients), `:assistant` the in-app assistant, as many questions a month as
  `monthly_assistant_questions` allows (`welcome_monthly_assistant_questions` in the
  organization's welcome period), `:advanced_assistant` the assistant on the most
  capable model (`Firmowid.LLM`), `:ksef_invoice_emails` the emails about new purchase
  invoices in KSeF, `:unbranded_invoices` the setting that leaves Firmowid's logo and link
  off the company's invoices, `:payment_reminders` the emails reminding clients about the
  company's overdue invoices, `:expected_invoices` adding invoices planned for a later day; the
  ones already added stay usable in every plan.
  """
  @type feature ::
          :mcp
          | :assistant
          | :advanced_assistant
          | :leave_requests
          | :ksef_invoice_emails
          | :employee_contracts
          | :delegations
          | :unbranded_invoices
          | :payment_reminders
          | :expected_invoices

  @type plan_rules :: %{
          plan: plan(),
          monthly_price_pln: money_amount(),
          yearly_price_pln: money_amount(),
          limits: %{required(limited()) => limit()},
          features: [feature()],
          monthly_ocr_documents: limit(),
          monthly_assistant_questions: limit(),
          welcome_monthly_assistant_questions: limit()
        }

  @typedoc """
  What an organization uses of each limited thing. `bank_institutions` and
  `active_projects` are `nil` for months frozen before they were counted.
  """
  @type usage :: %{
          users: non_neg_integer(),
          bank_institutions: non_neg_integer() | nil,
          active_projects: non_neg_integer() | nil
        }

  @plans [:no_plan, :free, :mini, :przedsiebiorca, :firma]

  # Cheapest first, so the first plan that covers the usage is the cheapest one.
  @offered_plans [:free, :mini, :przedsiebiorca, :firma]

  @limited [:users, :bank_institutions, :active_projects]

  @free_features [:mcp, :assistant]

  @mini_features [
    :ksef_invoice_emails,
    :unbranded_invoices,
    :payment_reminders,
    :expected_invoices | @free_features
  ]

  @przedsiebiorca_features [
    :advanced_assistant,
    :leave_requests,
    :employee_contracts | @mini_features
  ]

  @free_accountants 2

  @vat_percent 23

  @doc """
  Returns all supported billing plans in stable order.
  """
  @spec plans() :: [plan()]
  def plans, do: @plans

  @doc "Returns the plans that include `feature`."
  @spec plans_including(feature()) :: [plan()]
  def plans_including(feature), do: Enum.filter(@plans, &includes?(&1, feature))

  @doc """
  Returns the plans that cost money, cheapest first: the ones a subscription or a
  trial can carry.
  """
  @spec paid_plans() :: [offered_plan()]
  def paid_plans, do: Enum.reject(@offered_plans, &Decimal.eq?(plan!(&1).monthly_price_pln, 0))

  @doc """
  Returns the billing periods a plan can be paid for.
  """
  @spec billing_periods() :: [billing_period()]
  def billing_periods, do: [:monthly, :yearly]

  @doc """
  Returns structured billing rules for a single plan.
  """
  @spec plan!(plan()) :: plan_rules()
  def plan!(:no_plan) do
    %{
      plan: :no_plan,
      monthly_price_pln: decimal("0"),
      yearly_price_pln: decimal("0"),
      limits: %{users: 0, bank_institutions: 0, active_projects: 0},
      features: [],
      monthly_ocr_documents: 0,
      monthly_assistant_questions: 0,
      welcome_monthly_assistant_questions: 0
    }
  end

  def plan!(:free) do
    %{
      plan: :free,
      monthly_price_pln: decimal("0"),
      yearly_price_pln: decimal("0"),
      limits: %{users: 2, bank_institutions: 1, active_projects: 3},
      features: @free_features,
      monthly_ocr_documents: 10,
      monthly_assistant_questions: 5,
      welcome_monthly_assistant_questions: 10
    }
  end

  def plan!(:mini) do
    %{
      plan: :mini,
      monthly_price_pln: decimal("9"),
      yearly_price_pln: decimal("84"),
      limits: %{users: 3, bank_institutions: 2, active_projects: 10},
      features: @mini_features,
      monthly_ocr_documents: 25,
      monthly_assistant_questions: 25,
      welcome_monthly_assistant_questions: 25
    }
  end

  def plan!(:przedsiebiorca) do
    %{
      plan: :przedsiebiorca,
      monthly_price_pln: decimal("29"),
      yearly_price_pln: decimal("276"),
      limits: %{users: 5, bank_institutions: 3, active_projects: :unlimited},
      features: @przedsiebiorca_features,
      monthly_ocr_documents: 50,
      monthly_assistant_questions: :unlimited,
      welcome_monthly_assistant_questions: :unlimited
    }
  end

  def plan!(:firma) do
    %{
      plan: :firma,
      monthly_price_pln: decimal("149"),
      yearly_price_pln: decimal("1428"),
      limits: %{users: :unlimited, bank_institutions: :unlimited, active_projects: :unlimited},
      features: [:delegations | @przedsiebiorca_features],
      monthly_ocr_documents: :unlimited,
      monthly_assistant_questions: :unlimited,
      welcome_monthly_assistant_questions: :unlimited
    }
  end

  @doc """
  Returns what a plan costs for a billing period with 23% VAT added, rounded to
  the grosz. Catalog prices are net.
  """
  @spec gross_price_pln(plan(), billing_period()) :: money_amount()
  def gross_price_pln(plan, billing_period), do: plan |> net_price_pln(billing_period) |> with_vat()

  @doc """
  Returns the net price of a plan for a billing period.
  """
  @spec net_price_pln(plan(), billing_period()) :: money_amount()
  def net_price_pln(plan, :monthly), do: plan!(plan).monthly_price_pln
  def net_price_pln(plan, :yearly), do: plan!(plan).yearly_price_pln

  @doc "Returns the net of a gross amount, not rounded."
  @spec without_vat(money_amount()) :: money_amount()
  def without_vat(gross), do: Decimal.div(gross, vat_factor())

  # Catalog prices are net; VAT is added and rounded to the grosz.
  defp with_vat(net), do: net |> Decimal.mult(vat_factor()) |> Decimal.round(2)

  defp vat_factor, do: Decimal.div(Decimal.new(100 + @vat_percent), 100)

  @doc """
  Returns all plan rules keyed by plan identifier.
  """
  @spec all() :: %{required(plan()) => plan_rules()}
  def all do
    Map.new(@plans, &{&1, plan!(&1)})
  end

  @doc """
  Returns the things the plans limit, in the order they are named to people.
  """
  @spec limited() :: [limited()]
  def limited, do: @limited

  @doc "Whether the plan includes the feature."
  @spec includes?(plan(), feature()) :: boolean()
  def includes?(plan, feature), do: feature in plan!(plan).features

  @doc "Returns the cheapest offered plan that includes the feature."
  @spec plan_with(feature()) :: offered_plan()
  def plan_with(feature), do: Enum.find(@offered_plans, &includes?(&1, feature))

  @doc """
  Returns how many people with the accountant role take no user seat in a company,
  so inviting an accounting office costs the company none. Any further one takes a
  seat: the role has full access to invoices, so without this bound it would get
  regular employees around the limit.
  """
  @spec free_accountants() :: pos_integer()
  def free_accountants, do: @free_accountants

  @doc """
  Maps the usage facts of a billing snapshot to the things the plans limit.

  The owner counts as a user, as on the pricing page, and the first
  `free_accountants/0` accountants do not. Months frozen before accountants were
  counted have `nil` of them and count everyone. A bank counts once, however many
  of its accounts are synchronized.
  """
  @spec usage(%{
          required(:active_non_owner_users_count) => non_neg_integer(),
          required(:active_accountants_count) => non_neg_integer() | nil,
          optional(atom()) => term()
        }) :: usage()
  def usage(%{active_non_owner_users_count: non_owner_users, active_accountants_count: accountants} = facts) do
    %{
      users: non_owner_users - min(accountants || 0, @free_accountants) + 1,
      bank_institutions: Map.get(facts, :synced_bank_institutions_count),
      active_projects: Map.get(facts, :active_projects_count)
    }
  end

  @doc """
  Returns the cheapest offered plan whose limits cover the usage.
  """
  @spec fitting_plan(usage()) :: offered_plan()
  def fitting_plan(usage) do
    Enum.find(@offered_plans, &(exceeded(usage, &1) == []))
  end

  @doc """
  Returns the limited things whose usage is above what the plan includes, in
  the order of `limited/0`.
  """
  @spec exceeded(usage(), plan()) :: [limited()]
  def exceeded(usage, plan) do
    limits = plan!(plan).limits

    Enum.reject(@limited, &within?(usage[&1], limits[&1]))
  end

  defp within?(_count, :unlimited), do: true
  defp within?(nil, _limit), do: true
  defp within?(count, limit), do: count <= limit

  defp decimal(value), do: Decimal.new(value)
end
