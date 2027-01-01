defmodule Firmowid.Analysis do
  @moduledoc """
  Ash domain for financial analysis: categories, entity tagging, monthly and
  annual totals, and invoice-based tax planning.

  Tag management uses policy-authorized, organization-scoped Ash actions.
  Aggregation functions combine invoices, bank transactions and salary project
  shares using the same category allocation and currency conversion rules.
  """
  use Ash.Domain, extensions: [AshAi]

  alias Firmowid.Analysis.CategoryReview
  alias Firmowid.Analysis.CategoryTotals
  alias Firmowid.Analysis.CounterpartyCategory
  alias Firmowid.Analysis.EntityTag
  alias Firmowid.Analysis.Entry
  alias Firmowid.Analysis.EntryCategory
  alias Firmowid.Analysis.OwnAccounts
  alias Firmowid.Analysis.Services.ClientProjects
  alias Firmowid.Analysis.TagDefinition
  alias Firmowid.Analysis.Workers.CategoryWorker
  alias Firmowid.Analysis.YearSummary
  alias Firmowid.Core
  alias Firmowid.Currencies.Converter, as: Currencies
  alias Firmowid.Finances
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Timetracker

  tools do
    tool :list_analysis_tags, TagDefinition, :list_tag_definitions do
      annotations title: "List analysis project tags",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the authenticated organization's project tags with IDs and names. " <>
                    "Use these IDs as tag_definition_ids in set_analysis_entry_project_tags. " <>
                    "Tags include custom categories and project tags. Company, taxes and internal are built-in categories. " <>
                    "Tags with overhead set are company functions (e.g. marketing, HR): their shares count as company overhead."

      select [:id, :name, :color, :overhead]
    end

    tool :list_analysis_entries, Entry, :list do
      annotations title: "List analysis entries",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the entries behind the income and expense analysis for whole months, at most 12: " <>
                    "sales invoices, cost invoices, standalone bank transactions, salary and business trip transfers. " <>
                    "Each entry has its amount and currency, the month it is counted in, and amount_pln " <>
                    "as counted in the totals (negative for expenses; nil when internal or zero, i.e. not counted). " <>
                    "Both amounts are the document's, but for an issued sales invoice or a cost invoice still waiting " <>
                    "for part of its payment they are only the part paid; the rest is in the unpaid figure of the analysis screen, which " <>
                    "this tool does not return. " <>
                    "category is the industry template category (e.g. payroll, software, premises, sales), nil while " <>
                    "unclassified; category_source says who chose it: owner (confirmed), rule (salary, business trip, ZUS or tax " <>
                    "payment) or classifier, with category_probability for the classifier's choice. " <>
                    "counterparty_nip and registered_activity (PKD from public registers) describe the counterparty. " <>
                    "allocation splits amount_pln exactly as the dashboard does between projects, shared_cost " <>
                    "(company functions), company, taxes or unassigned (salaries by tracked time, several projects by the " <>
                    "weights set with set_analysis_entry_project_tags, else equally). " <>
                    "Sum amount_pln yourself for any breakdown. Results belong to the authenticated organization."
    end

    tool :list_analysis_months, YearSummary, :list_months do
      annotations title: "List analysis months",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the income, costs and result of each month of a period in PLN, exactly as the analysis screen " <>
                    "shows them for the whole company, at most 36 months. " <>
                    "month is its first day and costs are positive. closed tells whether the month has ended with at most " <>
                    "two invoices still unpaid; the screen leaves the other months out of its chart and totals, because " <>
                    "their amounts may still change. unpaid_income and unpaid_costs are the invoices waiting for payment, " <>
                    "which income and costs do not include."
    end

    tool :list_counterparty_categories, CounterpartyCategory, :read do
      annotations title: "List counterparty categories",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Confirmed industry category rules for counterparties, one per side and counterparty_key, with the category the owner confirmed and the suggestion it was confirmed from. " <>
                    "side is income or expenses. counterparty_key is the key grouping a counterparty across its entries as stored, and counterparty_name is the name at confirmation. category decides the entries of that counterparty, including new ones, ahead of the classifier. suggested_category is the suggestion kept from confirmation time and suggestion_source says what produced it (certain, jev, invoice_lines, name, learned or default); both can be nil. updated_at shows when the rule was confirmed or last changed."

      select [
        :id,
        :side,
        :counterparty_key,
        :counterparty_name,
        :category,
        :suggested_category,
        :suggestion_source,
        :inserted_at,
        :updated_at
      ]
    end

    tool :confirm_counterparty_categories, CounterpartyCategory, :confirm_counterparties do
      annotations title: "Confirm counterparty categories",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Confirm or change the industry category of counterparties when the user asks for it; pass all of them " <>
                    "in one call. It decides every entry of the counterparty on that side, past and future, ahead of the " <>
                    "classifier. Take side (section) and counterparty_name (counterparty) from list_analysis_entries of " <>
                    "this or the last year. A category belongs to one side: sales, on_site, delivery, catering, store, " <>
                    "online and other_income to income, the rest to expenses. To move one entry to a project, the " <>
                    "company or taxes use set_analysis_entry_project_tags or set_analysis_entry_category. " <>
                    "Requires at least the accountant role."
    end

    tool :forget_counterparty_categories, CounterpartyCategory, :forget_counterparties do
      annotations title: "Withdraw confirmed counterparty categories",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Withdraw the category the user confirmed for counterparties, so the suggestion applies to their entries " <>
                    "again. Take side and counterparty_name as for confirm_counterparty_categories; entries with a " <>
                    "confirmed category have category_source owner. Requires at least the accountant role."
    end

    tool :create_analysis_tag, TagDefinition, :create_category do
      annotations title: "Add an analysis category",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Add the organization's own analysis category, to assign to entries with " <>
                    "set_analysis_entry_project_tags. overhead true makes it a company function (e.g. marketing, HR), " <>
                    "whose shares count as company overhead. A project gets its category by itself: use create_project " <>
                    "for one. Check list_analysis_tags first, since names are unique. Requires at least the accountant role."

      select [:id, :name, :overhead]
    end

    tool :rename_analysis_tag, TagDefinition, :rename do
      annotations title: "Rename an analysis category",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Rename the organization's own analysis category from list_analysis_tags; its entries keep it. A " <>
                    "project's category is refused: rename the project with edit_project. Requires at least the " <>
                    "accountant role."

      select [:id, :name, :overhead]
    end

    tool :set_analysis_tag_overhead, TagDefinition, :set_overhead do
      annotations title: "Set whether an analysis category is a company function",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Set overhead of a category from list_analysis_tags: true makes it a company function, whose shares " <>
                    "count as company overhead in the whole analysis, also for past months; false makes it an " <>
                    "ordinary category or project again. Requires at least the accountant role."

      select [:id, :name, :overhead]
    end

    tool :list_entity_tags, EntityTag, :list do
      annotations title: "List project and company tags of entries",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the tags set on invoices or transactions, with who set each: a person or Firmowid. " <>
                    "kind is project (tag_definition_id joins to list_analysis_tags), company, taxes or internal, " <>
                    "which leaves the entry out of the analysis. assignment_source is manual for a tag a person " <>
                    "chose and jev for one Firmowid assigned by itself. weight is the tag's part of the entry's amount " <>
                    "relative to the entry's other tags, nil when they share it equally. resource_id is the id of the invoice or " <>
                    "transaction. Pass entity_type, and resource_ids to read only some of them; an entry missing " <>
                    "here has no tag."

      select [
        :id,
        :resource_id,
        :kind,
        :tag_definition_id,
        :weight,
        :assignment_source,
        :inserted_at,
        :updated_at
      ]
    end

    tool :list_entry_categories, EntryCategory, :read do
      annotations title: "List entry categories",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Classifier category stored for individual analysis entries, with its probability. " <>
                    "entity_type and resource_id identify the entry, matching entity_type and id in list_analysis_entries. category is the industry template category the classifier chose, probability its probability as a fraction, and probabilities maps each candidate category name to its probability, showing close alternatives. A confirmed counterparty category, a salary, ZUS or tax rule, or an internal tag overrides this stored suggestion, so compare with category_source in list_analysis_entries before treating it as the counted category. updated_at is when the classifier last stored it."

      select [
        :id,
        :entity_type,
        :resource_id,
        :category,
        :probability,
        :probabilities,
        :inserted_at,
        :updated_at
      ]
    end

    tool :set_analysis_entry_category, EntityTag, :set_entity_category do
      annotations title: "Set analysis entry category",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Replace all categories of an analysis entry with company (general company income or expense), " <>
                    "taxes, or internal (excluded from analysis totals). Use entity_type and the entry's id as resource_id " <>
                    "from list_analysis_entries. Requires at least the accountant role. " <>
                    "Salary-pinned transfers have automatic categories derived from tracked time; do not tag them manually."
    end

    tool :set_analysis_entry_project_tags, EntityTag, :set_entity_project_tags do
      annotations title: "Set analysis entry project tags",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Replace all categories of an analysis entry with the selected project tags, sharing its amount " <>
                    "equally between them or, with weights, in their proportion. weights gives one positive number per " <>
                    "tag_definition_id, in the same order: percentages, or amounts such as the gross sum of the invoice " <>
                    "items belonging to each project. The whole amount is always divided, so percentages should add up " <>
                    "to 100: ask the user who takes a missing part. A call without weights returns the entry to equal " <>
                    "parts. Use entity_type and the entry's id as resource_id from list_analysis_entries, " <>
                    "and tag_definition_ids from list_analysis_tags. An empty tag_definition_ids list removes all " <>
                    "categories, leaving the entry unassigned. Requires at least the accountant role. " <>
                    "Salary-pinned transfers have automatic categories derived from tracked time; do not tag them manually."
    end
  end

  resources do
    resource TagDefinition

    resource CounterpartyCategory

    resource EntryCategory

    resource EntityTag

    resource Entry

    resource YearSummary
  end

  authorization do
    authorize :by_default
    require_actor? true
  end

  # A month whose invoices mostly still wait for payment would show a misleading result.
  @unpaid_invoices_in_closed_month 2
  @payroll_account "60000002026"
  @tax_account "10100071222"

  @doc "Lists custom categories and tags of projects active in the selected month."
  @spec list_available_categories(Date.t(), Scope.t()) :: [TagDefinition.t()]
  def list_available_categories(month, scope) do
    active_ids =
      %{active_from: Date.beginning_of_month(month), active_to: Date.end_of_month(month)}
      |> Timetracker.list_projects!(scope: scope)
      |> MapSet.new(& &1.tag_definition_id)

    [load: :projects, scope: scope]
    |> TagDefinition.list_tag_definitions!()
    |> Enum.filter(&(&1.projects == [] or MapSet.member?(active_ids, &1.id)))
  end

  @doc """
  Computes income, expenses, and net profit for a date range.

  Invoices are assigned to the month of sale (not issue). Only truly standalone
  transactions (skipped AND not matched) and transfers pinned to a salary or a
  business trip are included to prevent double-counting. Transfers between the organization's own
  bank accounts are excluded.

  Transfers pinned to a salary are assigned to the salary month, not the
  booking date. Pinned salaries carry derived, unsaved project tags for every
  project the employee logged time on in the salary month, weighted by that
  time, or the company tag without such work.

  Entities tagged as `:internal` remain editable in entry lists but are excluded from totals.

  Returns signed totals and entity lists, plus `:income_categories`
  and `:expense_categories`. Category rows contain `:key` (`{:project, id}`,
  `:company`, `:taxes` or `:unassigned`), `:name` (nil for built-ins), `:color` and a positive
  Decimal PLN `:amount`. Each normalized entity amount is rounded to cents and
  allocated between projects by tag weight (equally unless weighted).
  Totals and categories use the same allocated amounts.

  ## Options

    * `:tag_filters` — list of tag filter tuples. When non-empty, only shares
      matching at least one filter contribute to totals and categories (OR
      semantics). Entry lists retain whole matching entities for editing.
      Supported tuples:
      * `{:company}` — entities tagged as company
      * `{:taxes}` — entities tagged as taxes
      * `{:project, tag_definition_id}` — entities tagged with a specific project tag
  """
  @spec get_organization_totals(Date.t(), Date.t(), keyword(), Scope.t()) :: map()
  def get_organization_totals(date_from, date_to, opts \\ [], scope) do
    date_from
    |> get_organization_entries(date_to, scope)
    |> entries_totals(Keyword.get(opts, :tag_filters, []))
  end

  defp entries_totals(entries, tag_filters) do
    sales_invoices =
      Enum.filter(entries.sales_invoices, &visible_entry?(&1.entity_tags, tag_filters))

    cost_invoices =
      Enum.filter(entries.cost_invoices, &visible_entry?(&1.entity_tags, tag_filters))

    transactions =
      Enum.filter(entries.transactions, &visible_entry?(&1.entity_tags, tag_filters))

    totals =
      (sales_invoices ++ cost_invoices ++ transactions)
      |> Enum.flat_map(&normalized_entity/1)
      |> CategoryTotals.aggregate(tag_filters)

    Map.merge(totals, %{
      transactions: transactions,
      sales_invoices: sales_invoices,
      cost_invoices: cost_invoices
    })
  end

  @doc """
  Returns twelve chronological monthly totals and their annual summary.

  Uses exactly the entries, tag-share filters and PLN conversion of
  `get_organization_totals/4`. Each month contains `:month`, `:totals` (PLN)
  and `:totals_by_currency` (original currency codes, without conversion).
  The annual result contains the same two totals fields, `:year` and `:months`.
  Both total shapes are `CategoryTotals.totals/0`; expenses remain negative.

  Every original currency present in the selected year's entries has a row in
  every month, with zero totals in missing months. An empty year has twelve
  zero PLN months and empty original-currency maps. No original currencies
  are added together. Entities without an effective amount remain omitted.

  Each month also has `:unpaid`: positive PLN sums of what is left to pay on the
  month's unpaid invoices (`:income` from confirmed sales invoices, `:expenses`
  from cost invoices, by sale date), which the totals omit. The totals hold what
  was already paid of an invoice paid in part. With tag filters the sums hold
  only the shares the filters select, allocated like the totals. `:closed?`
  tells whether the month has ended with at most two invoices still unpaid,
  whatever the filters, one paid in part included; until then its result is
  incomplete.

  This orchestration expects an authorized scope, like the monthly helper.
  Request callers must use `YearSummary.get/3` for authorization and input validation.
  A caller that reads several years passes the `:own_accounts` it loaded once.
  """
  @spec get_organization_yearly_totals(integer(), keyword(), Scope.t()) :: map()
  def get_organization_yearly_totals(year, opts \\ [], scope) do
    tag_filters = Keyword.get(opts, :tag_filters, [])
    unpaid_invoices = unpaid_invoices(year, tag_filters, scope)

    open_invoices =
      Enum.frequencies_by(
        unpaid_invoices.income ++ unpaid_invoices.expenses,
        &entry_month/1
      )

    current_month = Date.beginning_of_month(Date.utc_today())

    unpaid =
      Map.new(unpaid_invoices, fn {side, invoices} ->
        {side, unpaid_invoice_sums(invoices, tag_filters)}
      end)

    entries_by_month =
      year
      |> Date.new!(1, 1)
      |> get_organization_entries(Date.new!(year, 12, 31), scope, opts[:own_accounts])
      |> Map.new(fn {type, entries} -> {type, Enum.group_by(entries, &entry_month/1)} end)

    months =
      Enum.map(1..12, fn number ->
        month = Date.new!(year, number, 1)

        totals =
          entries_by_month
          |> Map.new(fn {type, months} -> {type, Map.get(months, month, [])} end)
          |> entries_totals(tag_filters)

        %{
          month: month,
          totals: Map.drop(totals, [:sales_invoices, :cost_invoices, :transactions]),
          totals_by_currency: original_currency_totals(totals, tag_filters),
          unpaid: Map.new(unpaid, fn {side, sums} -> {side, Map.get(sums, month, Decimal.new(0))} end),
          closed?:
            Date.before?(month, current_month) and
              Map.get(open_invoices, month, 0) <= @unpaid_invoices_in_closed_month
        }
      end)

    currencies = months |> Enum.flat_map(&Map.keys(&1.totals_by_currency)) |> Enum.uniq()
    empty = Map.new(currencies, &{&1, CategoryTotals.aggregate([])})

    months =
      Enum.map(months, &%{&1 | totals_by_currency: Map.merge(empty, &1.totals_by_currency)})

    %{
      year: year,
      currency: "PLN",
      months: months,
      totals: months |> Enum.map(& &1.totals) |> CategoryTotals.combine(),
      totals_by_currency:
        Map.new(currencies, fn currency ->
          {currency,
           months
           |> Enum.map(&Map.fetch!(&1.totals_by_currency, currency))
           |> CategoryTotals.combine()}
        end)
    }
  end

  @doc """
  Returns the months from `from` to `to` (first days of months) of the
  authorized year summaries with `tag_filters`, and `totals` combined from the
  closed months only, since a month still waiting for its invoices' payments
  would mislead. `own_accounts` as in `get_organization_entries/4`.
  """
  @spec period_summary({Date.t(), Date.t()}, list(), Scope.t(), OwnAccounts.t() | nil) :: %{
          currency: String.t(),
          months: [map()],
          totals: CategoryTotals.totals()
        }
  def period_summary({from, to}, tag_filters, scope, own_accounts \\ nil) do
    opts = [scope: scope, context: %{own_accounts: own_accounts || OwnAccounts.load(scope)}]

    months =
      for year <- from.year..to.year,
          month <- YearSummary.get!(year, %{tag_filters: tag_filters}, opts).months,
          Date.compare(month.month, from) != :lt and Date.compare(month.month, to) != :gt,
          do: month

    %{
      currency: "PLN",
      months: months,
      totals: months |> Enum.filter(& &1.closed?) |> Enum.map(& &1.totals) |> CategoryTotals.combine()
    }
  end

  @doc """
  Sums the seconds tracked on each project per month of the year, keyed like
  project categories (`{:project, tag_definition_id}`) with their name and color.

  Company functions (overhead tag definitions) and sessions without a project
  are left out, so the result weighs only the projects that share overhead.
  """
  @spec project_seconds_by_month(integer(), Scope.t()) :: %{Date.t() => [map()]}
  def project_seconds_by_month(year, scope) do
    seconds =
      %{
        started_from: LocalDate.start_of(Date.new!(year, 1, 1)),
        started_to: LocalDate.start_of(Date.new!(year + 1, 1, 1))
      }
      |> Timetracker.list_sessions!(load: [:duration], scope: analysis_scope(scope))
      |> Enum.reject(&(is_nil(&1.project_id) or &1.duration <= 0))
      |> Enum.group_by(
        &{Date.beginning_of_month(LocalDate.of(&1.start_datetime)), &1.project_id},
        & &1.duration
      )

    definitions =
      %{ids: seconds |> Map.keys() |> Enum.map(&elem(&1, 1)) |> Enum.uniq()}
      |> Timetracker.list_projects!(load: [:tag_definition], scope: scope)
      |> Map.new(&{&1.id, &1.tag_definition})

    seconds
    |> Enum.flat_map(fn {{month, project_id}, durations} ->
      case Map.get(definitions, project_id) do
        %TagDefinition{overhead: false} = definition ->
          [
            {month,
             %{
               key: {:project, definition.id},
               name: definition.name,
               color: definition.color,
               seconds: Enum.sum(durations)
             }}
          ]

        _overhead_or_untagged ->
          []
      end
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc """
  Classifies the analysis entries of a year, or of a range of dates, into the
  categories of an industry template.

  Uses the same entries and PLN amounts as the totals, without internal ones,
  together with the owner's confirmed counterparty categories and the
  categories the classifier stored per entry. The organization's industry is
  returned as `:industry`. Each entry carries its `entity`
  (`{entity_type, id}`), `nip` (of the invoice's counterparty, as written there),
  `counterparty_id` (of the saved counterparty the invoice is linked to),
  `transfer_names` (the counterparty's names on transfers paired with the
  invoice), `accounts` (keys of the counterparty's bank accounts) and `lines`:
  invoice line names, else the cost invoice description or the transfer title.
  See `CategoryReview.build/3` for the rest.

  With `tag_filters` each entry's amount is narrowed to the shares they select (OR, allocated
  like the totals); entries without such a share are left out. `own_accounts` as in
  `get_organization_entries/4`.
  """
  @spec get_category_review(
          integer() | Date.Range.t(),
          [tuple()],
          Scope.t(),
          OwnAccounts.t() | nil
        ) :: map()
  def get_category_review(year_or_range, tag_filters \\ [], scope, own_accounts \\ nil)

  def get_category_review(year, tag_filters, scope, own_accounts) when is_integer(year),
    do: get_category_review(Date.range(Date.new!(year, 1, 1), Date.new!(year, 12, 31)), tag_filters, scope, own_accounts)

  def get_category_review(%Date.Range{first: from, last: to}, tag_filters, scope, own_accounts) do
    entries =
      from
      |> get_organization_entries(to, scope, own_accounts)
      |> review_entries(tag_filters, scope)

    organization = Core.get_organization!(scope.tenant, scope: scope)

    CategoryReview.build(entries, CounterpartyCategory.list!(scope: scope), organization.industry)
  end

  @doc """
  Categorizes the result of `get_organization_entries/4`: maps each entry's
  `{entity_type, id}` to its `get_category_review/4` entry and the
  `CategoryReview.resolve/2` resolution. Internal entries and zero amounts
  are left out, as in the review.
  """
  @spec categorize_entries(map(), Scope.t()) :: %{
          {atom(), Ash.UUID.t()} => {CategoryReview.entry(), CategoryReview.resolution()}
        }
  def categorize_entries(entries, scope) do
    entries
    |> review_entries([], scope)
    |> CategoryReview.resolve(CounterpartyCategory.list!(scope: scope))
    |> Map.new(fn {entry, _key, resolution} -> {entry.entity, {entry, resolution}} end)
  end

  defp review_entries(entries, tag_filters, scope) do
    classified =
      Map.new(EntryCategory.list!(scope: scope), &{{&1.entity_type, &1.resource_id}, &1})

    (entries.sales_invoices ++ entries.cost_invoices ++ entries.transactions)
    |> Enum.reject(&internal?(&1.entity_tags))
    |> Enum.flat_map(fn entity ->
      for {amount, full, tags, side} <- selected_parts(entity, tag_filters),
          not Decimal.eq?(amount, 0) do
        entry = {entity_type(entity), entity.id}
        stored = Map.get(classified, entry)
        side = side || if(Decimal.negative?(amount), do: :expenses, else: :income)

        %{
          entity: entry,
          side: side,
          month: entry_month(entity),
          name: counterparty_name(entity),
          nip: counterparty_nip(entity),
          counterparty_id: counterparty_id(entity),
          transfer_names: transfer_names(entity),
          accounts: counterparty_accounts(entity),
          amount: entry_amount(amount, side),
          # What the entry would count without the filters.
          full_amount: entry_amount(full, side),
          lines: entry_lines(entity),
          number: entry_number(entity),
          date: entry_date(entity),
          salary_person: salary_person(entity),
          certain: certain_category(entity, tags, amount),
          classified: stored && stored.category,
          probability: stored && stored.probability,
          probabilities: stored && stored.probabilities
        }
      end
    end)
  end

  # A sales document that lowers income keeps its negative amount, so the review does too.
  defp entry_amount(amount, side) do
    if side == :income and Decimal.negative?(amount),
      do: Decimal.round(amount, 2),
      else: amount |> Decimal.abs() |> Decimal.round(2)
  end

  # The entity's amounts narrowed to what the filters select, then whole, both with their sign.
  defp selected_parts(entity, []) do
    for {amount, tags, side} <- normalized_entity(entity), do: {amount, amount, tags, side}
  end

  defp selected_parts(entity, tag_filters) do
    for {amount, tags, side} <- normalized_entity(entity) do
      part = CategoryTotals.selected_amount(amount, tags, tag_filters)
      {if(Decimal.negative?(amount), do: Decimal.negate(part), else: part), amount, tags, side}
    end
  end

  @doc """
  Queues classification of the year's entries without a category, or with
  `refresh` also of the classifier's earlier suggestions, when the classifier
  is configured. The job runs as `classifier_scope/1` of the scope's
  organization, so callers decide whether the scope may trigger it.
  """
  @spec classify_categories_later(integer(), boolean(), Scope.t()) ::
          {:ok, Oban.Job.t()} | {:error, :classification_unavailable | term()}
  def classify_categories_later(year, refresh, scope) do
    key = Application.get_env(:firmowid, :openai_api_key)

    # A run is unique while it waits, runs or retries, so reloads triggered by
    # its own progress never queue another. A refresh may queue behind a running
    # one, so it learns from corrections made meanwhile.
    unique_states =
      if refresh,
        do: [:available, :scheduled],
        else: [:available, :scheduled, :executing, :retryable]

    if is_binary(key) and byte_size(key) > 0 do
      %{organization_id: scope.tenant, year: year, refresh: refresh}
      |> CategoryWorker.new(
        unique: [
          period: :infinity,
          keys: [:organization_id, :year, :refresh],
          states: unique_states
        ]
      )
      |> Oban.insert()
    else
      {:error, :classification_unavailable}
    end
  end

  @doc """
  Queues classification of the current and previous year's new entries for an
  organization that already uses the analysis, i.e. has entries the classifier
  categorized or counterparty categories the owner confirmed. Entries enter the
  analysis once reconciled, so this runs after matching. First gives untagged
  sales invoices the project their client always has, see `ClientProjects`.
  """
  @spec classify_new_entries_later(Ash.UUID.t()) ::
          {:ok, Oban.Job.t() | :unused} | {:error, :classification_unavailable | term()}
  def classify_new_entries_later(organization_id) do
    scope = classifier_scope(organization_id)
    year = Date.utc_today().year

    # The previous year too: owners compare with it, and its entries still get reconciled.
    if Ash.exists?(EntryCategory, scope: scope) or Ash.exists?(CounterpartyCategory, scope: scope) do
      with :ok <- ClientProjects.assign(scope),
           {:ok, _job} <- classify_categories_later(year, false, scope),
           do: classify_categories_later(year - 1, false, scope)
    else
      {:ok, :unused}
    end
  end

  @doc "Scope of the background classifier of `organization_id`'s analysis entries."
  @spec classifier_scope(Ash.UUID.t()) :: Scope.t()
  def classifier_scope(organization_id) do
    %Scope{
      actor: %SystemActor{org_id: organization_id, role: :analysis_classifier},
      tenant: organization_id
    }
  end

  defp rate_date(%Transaction{booking_date: date}), do: date
  defp rate_date(%SalesInvoice{} = invoice), do: invoice.effective_sale_date
  defp rate_date(invoice), do: invoice.sale_date

  @doc "Returns the month the totals count an entry in: its salary month, else its booking or sale month."
  @spec entry_month(SalesInvoice.t() | CostInvoice.t() | Transaction.t()) :: Date.t()
  def entry_month(%Transaction{salary_month: %Date{} = month}), do: month
  def entry_month(%Transaction{booking_date: date}), do: Date.beginning_of_month(date)

  def entry_month(%SalesInvoice{} = invoice), do: Date.beginning_of_month(invoice.effective_sale_date)

  def entry_month(invoice), do: Date.beginning_of_month(invoice.sale_date)

  defp counterparty_name(%CostInvoice{} = invoice), do: invoice.effective_seller_display_name || "?"

  defp counterparty_name(%SalesInvoice{} = invoice), do: invoice.effective_buyer_display_name_label || "?"

  defp counterparty_name(%Transaction{} = transaction) do
    transfer_counterparty(transaction) || transaction.remittance_information_unstructured || "?"
  end

  defp transfer_counterparty(%Transaction{amount: amount} = transaction) do
    if Money.negative?(amount), do: transaction.creditor_name, else: transaction.debtor_name
  end

  # The names the bank gives an invoice's counterparty on the transfers paired with it.
  defp transfer_names(%Transaction{}), do: []

  defp transfer_names(invoice) do
    invoice.transactions |> Enum.map(&transfer_counterparty/1) |> Enum.reject(&is_nil/1)
  end

  # Keys of the counterparty's bank accounts: a transfer's, or the seller's on a cost invoice and
  # those on the transfers paired with an invoice. A sales invoice names the organization's own.
  defp counterparty_accounts(%Transaction{} = transaction), do: account_keys([transfer_account(transaction)])

  defp counterparty_accounts(%CostInvoice{} = invoice),
    do: account_keys([invoice.effective_account_number | Enum.map(invoice.transactions, &transfer_account/1)])

  defp counterparty_accounts(%SalesInvoice{} = invoice),
    do: account_keys(Enum.map(invoice.transactions, &transfer_account/1))

  defp transfer_account(%Transaction{amount: amount} = transaction) do
    if Money.negative?(amount), do: transaction.creditor_account, else: transaction.debtor_account
  end

  defp account_keys(accounts) do
    accounts |> Enum.map(&AccountNumber.key/1) |> Enum.reject(&is_nil/1) |> Enum.uniq()
  end

  @doc "Returns the NIP of an invoice's counterparty as written there, unvalidated; transactions carry none."
  @spec counterparty_nip(SalesInvoice.t() | CostInvoice.t() | Transaction.t()) :: String.t() | nil
  def counterparty_nip(%CostInvoice{} = invoice), do: invoice.effective_seller_nip
  def counterparty_nip(%SalesInvoice{} = invoice), do: invoice.effective_buyer_id
  def counterparty_nip(%Transaction{}), do: nil

  defp counterparty_id(%SalesInvoice{} = invoice), do: invoice.effective_counterparty_id
  defp counterparty_id(%CostInvoice{} = invoice), do: invoice.counterparty_id
  defp counterparty_id(%Transaction{}), do: nil

  @doc """
  Returns the category the analysis gives an invoice and where it comes from, as
  `categorize_entries/2` resolves it for the invoice's sale month, or `{nil, nil}`
  when the invoice is not part of the analysis or has no category yet.
  """
  @spec invoice_category(SalesInvoice.t() | CostInvoice.t(), Scope.t()) ::
          CategoryReview.resolution()
  def invoice_category(invoice, scope) do
    month = Date.beginning_of_month(invoice.effective_sale_date)

    month
    |> get_organization_entries(Date.end_of_month(month), scope)
    |> categorize_entries(scope)
    |> Enum.find_value({nil, nil}, fn
      {{type, id}, {_entry, resolution}} ->
        if type == entity_type(invoice) and id == invoice.id, do: resolution
    end)
  end

  @doc "Returns the analysis entity type of an entry."
  @spec entity_type(SalesInvoice.t() | CostInvoice.t() | Transaction.t()) ::
          :sales_invoice | :cost_invoice | :transaction
  def entity_type(%SalesInvoice{}), do: :sales_invoice
  def entity_type(%CostInvoice{}), do: :cost_invoice
  def entity_type(%Transaction{}), do: :transaction

  # What a document is named and dated by, for the links to it.
  defp entry_number(%CostInvoice{} = invoice), do: invoice.invoice_identifier
  defp entry_number(%SalesInvoice{} = invoice), do: invoice.invoice_number
  defp entry_number(%Transaction{}), do: nil

  defp entry_date(%CostInvoice{} = invoice), do: invoice.issue_date || invoice.sale_date

  defp entry_date(%SalesInvoice{} = invoice), do: invoice.issue_date || invoice.effective_sale_date

  defp entry_date(%Transaction{} = transaction), do: transaction.booking_date

  # Invoice lines, or the whole entry described by its description or transfer title.
  defp entry_lines(%CostInvoice{items_list: [_ | _] = items}),
    do: for(%{"name" => name} <- items, is_binary(name), do: name)

  defp entry_lines(%CostInvoice{description: description}) when is_binary(description), do: [description]

  defp entry_lines(%SalesInvoice{sales_invoice_items: items}), do: Enum.map(items, & &1.name)

  defp entry_lines(%Transaction{remittance_information_unstructured: title}) when is_binary(title), do: [title]

  defp entry_lines(_entity), do: []

  # A transfer pinned to a salary pays its user; the transfer of a deleted account stays a salary
  # of one more, unnamed person.
  defp salary_person(%Transaction{salary_month: %Date{}} = transaction), do: transaction.salary_user_id || transaction.id

  defp salary_person(_entity), do: nil

  defp certain_category(%Transaction{salary_month: %Date{}}, _tags, _amount), do: :payroll

  defp certain_category(entity, tags, amount) do
    cond do
      not Decimal.negative?(amount) -> nil
      Enum.any?(tags, &(&1.kind == :taxes)) -> :taxes
      match?(%Transaction{delegation_id: id} when id != nil, entity) -> :transport
      true -> public_levy(entity)
    end
  end

  @doc """
  Returns `:payroll` for a transfer to the payer's ZUS contribution account and
  `:taxes` for one to its tax micro-account, `nil` for anything else.

  Every payer has its own ZUS account (60000002026 at digits 3-13) and tax
  micro-account (10100071222), so a transfer to one is certain.
  """
  @spec public_levy(SalesInvoice.t() | CostInvoice.t() | Transaction.t()) ::
          :payroll | :taxes | nil
  def public_levy(%Transaction{creditor_account: account}) do
    case AccountNumber.key(account) do
      <<_check::binary-size(2), @payroll_account, _rest::binary-size(13)>> -> :payroll
      <<_check::binary-size(2), @tax_account, _rest::binary-size(13)>> -> :taxes
      _other -> nil
    end
  end

  def public_levy(_invoice), do: nil

  @doc """
  Returns the NBP part (digits 3-13) that the accounts of `public_levy/1`'s kind
  hold, to narrow a query before the recognition.
  """
  @spec public_levy_account(:payroll | :taxes) :: String.t()
  def public_levy_account(:payroll), do: @payroll_account
  def public_levy_account(:taxes), do: @tax_account

  # Issued invoices still waiting for a payment, by sale date; a refund is income. An invoice paid in
  # part counts only what is left, as its own page says; what was paid is income (`received_income/1`)
  # or a cost (`paid_cost/1`), unless it moved between the company's own accounts, which is neither.
  # Filtered sums need the invoices' tags.
  defp unpaid_invoices(year, tag_filters, scope) do
    analysis_scope = analysis_scope(scope)

    args = %{
      date_from: Date.new!(year, 1, 1),
      date_to: Date.new!(year, 12, 31),
      date_field: :sale_date,
      reconciliation: :pending
    }

    sales_invoices =
      args
      |> Invoicing.list_sales_invoices!(
        load: [:effective_amount_due, :outstanding_amount, :effective_sale_date],
        query: [filter: [is_confirmed: true]],
        scope: analysis_scope
      )
      |> Enum.reject(&refunded_standalone_correction?/1)
      |> Enum.map(&%{&1 | effective_amount_due: &1.outstanding_amount})
      |> with_tags(tag_filters, scope)

    {refunds, costs} =
      args
      |> Map.put(:merge_corrections, true)
      |> Invoicing.list_cost_invoices!(
        load: [
          :effective_amount,
          :effective_paid_before_issue,
          :outstanding_amount,
          :unpaid_rest,
          :transactions
        ],
        scope: analysis_scope
      )
      |> Enum.flat_map(&known_cost/1)
      |> Enum.flat_map(&unpaid_cost/1)
      |> Enum.split_with(&Money.positive?(&1.effective_amount))

    %{
      income: sales_invoices ++ with_tags(refunds, tag_filters, scope),
      expenses: with_tags(costs, tag_filters, scope)
    }
  end

  defp with_tags(invoices, [], _scope), do: invoices

  defp with_tags(invoices, _tag_filters, scope), do: Ash.load!(invoices, [entity_tags: :tag_definition], scope: scope)

  # Without filters the invoices carry no tags, so the whole amount counts.
  defp unpaid_invoice_sums(invoices, tag_filters) do
    invoices
    |> Enum.group_by(&entry_month/1)
    |> Map.new(fn {month, invoices} ->
      {month,
       invoices
       |> Enum.flat_map(&normalized_entity(if(tag_filters == [], do: Map.put(&1, :entity_tags, []), else: &1)))
       |> Enum.reduce(Decimal.new(0), fn {amount, tags, _side}, sum ->
         amount |> CategoryTotals.selected_amount(tags, tag_filters) |> Decimal.add(sum)
       end)}
    end)
  end

  # A negative standalone correction is not a receivable: the organization owes the buyer, so it
  # neither awaits payment nor keeps its month open.
  defp refunded_standalone_correction?(%SalesInvoice{} = invoice) do
    SalesInvoice.standalone_correction?(invoice) and Money.negative?(invoice.effective_amount_due)
  end

  defp original_currency_totals(entries, filters) do
    (entries.sales_invoices ++ entries.cost_invoices ++ entries.transactions)
    |> Enum.flat_map(fn entity ->
      case get_amount_and_currency(entity) do
        {:ok, amount} ->
          [
            {Atom.to_string(Money.to_currency_code(amount)),
             {Money.to_decimal(amount), entity.entity_tags, category_side(entity)}}
          ]

        :skip ->
          []
      end
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {currency, entities} ->
      {currency, CategoryTotals.aggregate(entities, filters)}
    end)
  end

  @doc """
  Lists the same analysis-relevant entries as the totals, without currency conversion or UI filters.

  A caller that lists several periods in one go loads the organization's `own_accounts`
  once and passes them; otherwise they are read here.
  """
  @spec get_organization_entries(Date.t(), Date.t(), Scope.t(), OwnAccounts.t() | nil) :: map()
  def get_organization_entries(date_from, date_to, scope, own_accounts \\ nil) do
    analysis_scope = analysis_scope(scope)
    own_accounts = own_accounts || OwnAccounts.load(scope)

    sales_invoices =
      %{date_from: date_from, date_to: date_to, date_field: :sale_date}
      |> Invoicing.list_sales_invoices!(
        load: [
          :effective_buyer_display_name_label,
          :effective_buyer_id,
          :effective_counterparty_id,
          :effective_amount_due,
          :outstanding_amount,
          :reconciliation_status,
          :is_confirmed,
          :effective_sale_date,
          :sales_invoice_items,
          :transactions,
          :expected_transactions
        ],
        scope: analysis_scope
      )
      |> Enum.filter(&analysis_relevant_invoice?(&1, own_accounts))
      |> Enum.flat_map(&received_income/1)

    cost_invoices =
      %{date_from: date_from, date_to: date_to, date_field: :sale_date, merge_corrections: true}
      |> Invoicing.list_cost_invoices!(
        load: [
          :transactions,
          :effective_seller_display_name,
          :effective_seller_nip,
          :effective_account_number,
          :effective_sale_date,
          :effective_amount,
          :effective_paid_before_issue,
          :outstanding_amount,
          :unpaid_rest
        ],
        scope: analysis_scope
      )
      |> Enum.flat_map(&known_cost/1)
      |> Enum.filter(&analysis_relevant_invoice?(&1, own_accounts))
      |> Enum.flat_map(&paid_cost/1)

    skipped_transactions =
      %{date_from: date_from, date_to: date_to, reconciliation: :skipped}
      |> Finances.list_transactions!(scope: analysis_scope)
      |> Enum.reject(&OwnAccounts.transfer?(&1, own_accounts))

    delegation_transactions =
      Finances.list_transactions!(
        %{date_from: date_from, date_to: date_to, delegation_assigned: true},
        scope: analysis_scope
      )

    salary_transactions =
      %{salary_assigned: true}
      |> Finances.list_transactions!(scope: analysis_scope)
      |> Enum.filter(&(&1.salary_month in Date.range(date_from, date_to)))

    salary_tags = salary_project_tags(salary_transactions, scope)

    # Stored tags are read as the caller.
    %{
      transactions:
        Ash.load!(skipped_transactions ++ delegation_transactions, [entity_tags: :tag_definition], scope: scope) ++
          Enum.map(salary_transactions, &%{&1 | entity_tags: Map.fetch!(salary_tags, &1.id)}),
      sales_invoices: Ash.load!(sales_invoices, [entity_tags: :tag_definition], scope: scope),
      cost_invoices: Ash.load!(cost_invoices, [entity_tags: :tag_definition], scope: scope)
    }
  end

  # A relevant invoice still pending was paid in part: only what came is income, what is left is in
  # `unpaid_invoices/3`. One whose rest was skipped is not pending, so it counts whole, and so does
  # a draft, whose rest `unpaid_invoices/3` does not list.
  defp received_income(%SalesInvoice{reconciliation_status: :pending, is_confirmed: true} = invoice) do
    received = Money.sub!(invoice.effective_amount_due, invoice.outstanding_amount)

    if Money.zero?(received),
      do: [],
      else: [%{invoice | effective_amount_due: received}]
  end

  defp received_income(%SalesInvoice{} = invoice), do: [invoice]

  # The same for costs. What was paid is all but the rest, so it also holds what the seller says was
  # paid before the issue, which counts without a transfer too.
  defp paid_cost(%CostInvoice{skip_invoicing: false} = invoice) do
    if partly_paid?(invoice) do
      paid = Money.add!(invoice.effective_amount, invoice.outstanding_amount)
      if Money.zero?(paid), do: [], else: [%{invoice | effective_amount: paid}]
    else
      [invoice]
    end
  end

  defp paid_cost(%CostInvoice{} = invoice), do: [invoice]

  defp unpaid_cost(%CostInvoice{} = invoice) do
    cond do
      not partly_paid?(invoice) -> [invoice]
      Money.zero?(invoice.outstanding_amount) -> []
      true -> [%{invoice | effective_amount: Money.negate!(invoice.outstanding_amount)}]
    end
  end

  # Also one paid whole before the issue that has no transfer yet.
  defp partly_paid?(%CostInvoice{} = invoice), do: invoice.unpaid_rest != nil or only_paid_before_issue?(invoice)

  # The seller says that the invoice, or a part of it, was paid before the issue, and no transfer is linked.
  defp only_paid_before_issue?(%CostInvoice{transactions: transactions} = invoice) do
    transactions == [] and Money.negative?(invoice.effective_amount) and
      Decimal.positive?(invoice.effective_paid_before_issue)
  end

  # An overpaid invoice states neither a cost nor an income (FIR-698), but its corrections do.
  defp known_cost(%CostInvoice{} = invoice) do
    corrections = Money.sub!(invoice.effective_amount, invoice.amount)

    cond do
      not CostInvoice.overpaid_earlier?(invoice) -> [invoice]
      Money.zero?(corrections) -> []
      true -> [%{invoice | effective_amount: corrections}]
    end
  end

  # Each sales document counts what it asks for after its settlement, so an advance and the
  # invoice that deducts it count once. All but those of `may_lower_income?/1` count as a
  # positive amount, as they always have.
  defp get_amount_and_currency(%SalesInvoice{effective_amount_due: %Money{} = amount} = invoice) do
    if may_lower_income?(invoice),
      do: {:ok, amount},
      else: {:ok, Money.abs(amount)}
  end

  defp get_amount_and_currency(%SalesInvoice{}), do: :skip

  # Positive only for a refund, such as a settlement invoice whose advances exceed it.
  defp get_amount_and_currency(%CostInvoice{effective_amount: %Money{} = amount}) do
    {:ok, amount}
  end

  defp get_amount_and_currency(%CostInvoice{}), do: :skip

  defp get_amount_and_currency(%Transaction{} = entity) do
    {:ok, entity.amount}
  end

  # Converted at the rate of the entry's date, so past months keep their amounts.
  defp normalized_entity(entity) do
    case get_amount_and_currency(entity) do
      :skip ->
        []

      {:ok, amount} ->
        normalized_amount =
          Currencies.normalize_amount_to_pln(
            Money.to_decimal(amount),
            amount |> Money.to_currency_code() |> Atom.to_string(),
            Enum.min([rate_date(entity), Date.utc_today()], Date)
          )

        [{normalized_amount, entity.entity_tags, category_side(entity)}]
    end
  end

  # A document that may lower income belongs to it whatever its sign, so a negative one does not
  # raise expenses. Every other entity's side follows the sign of its amount.
  defp category_side(%SalesInvoice{} = invoice) do
    if may_lower_income?(invoice), do: :income
  end

  defp category_side(_entity), do: nil

  # The sales documents that keep their sign: a negative standalone correction, and a settlement
  # invoice whose advances exceed it, are money owed back to the buyer.
  defp may_lower_income?(%SalesInvoice{ksef_invoice_kind: :settlement}), do: true

  defp may_lower_income?(%SalesInvoice{} = invoice), do: SalesInvoice.standalone_correction?(invoice)

  defp analysis_relevant_invoice?(%{skip_invoicing: true}, _own_accounts), do: true

  # Paid on issue: its payment counts once, through the invoice, while the payout that fulfils the
  # expectation is matched and never counted on its own.
  defp analysis_relevant_invoice?(%{expected_transactions: [_ | _]}, _own_accounts), do: true

  defp analysis_relevant_invoice?(%CostInvoice{transactions: []} = invoice, _own_accounts),
    do: only_paid_before_issue?(invoice)

  defp analysis_relevant_invoice?(%{transactions: transactions}, own_accounts) when is_list(transactions) do
    Enum.any?(transactions, &(not OwnAccounts.transfer?(&1, own_accounts)))
  end

  defp analysis_relevant_invoice?(_, _own_accounts), do: false

  @doc """
  Project tags of transfers pinned to a salary, keyed by transaction ID, derived
  from the time tracked in the salary month like the totals; never stored.
  """
  @spec salary_project_tags([Transaction.t()], Scope.t()) :: %{String.t() => [EntityTag.t()]}
  def salary_project_tags([], _scope), do: %{}

  def salary_project_tags(transactions, scope) do
    seconds_by_salary =
      transactions
      |> Enum.map(& &1.salary_month)
      |> Enum.uniq()
      |> Enum.flat_map(fn month ->
        Timetracker.list_sessions!(
          %{month: month.month, year: month.year},
          load: [:duration, :member],
          query: [
            filter: [
              member: [
                user_id: [in: for(%{salary_user_id: id} when id != nil <- transactions, do: id)]
              ]
            ]
          ],
          scope: analysis_scope(scope)
        )
      end)
      |> Enum.reject(&(is_nil(&1.project_id) or &1.duration <= 0))
      |> Enum.group_by(&{&1.member.user_id, Date.beginning_of_month(LocalDate.of(&1.start_datetime))})
      |> Map.new(fn {salary, sessions} ->
        {salary,
         sessions
         |> Enum.group_by(& &1.project_id, & &1.duration)
         |> Map.new(fn {id, d} -> {id, Enum.sum(d)} end)}
      end)

    tag_definitions_by_project =
      %{ids: seconds_by_salary |> Map.values() |> Enum.flat_map(&Map.keys/1) |> Enum.uniq()}
      |> Timetracker.list_projects!(load: [:tag_definition], scope: scope)
      |> Map.new(&{&1.id, &1.tag_definition})

    Map.new(transactions, fn transaction ->
      salary = {transaction.salary_user_id, transaction.salary_month}

      tags =
        for {project_id, seconds} <- Map.get(seconds_by_salary, salary, %{}),
            definition = Map.get(tag_definitions_by_project, project_id),
            definition != nil do
          %EntityTag{
            kind: :project,
            tag_definition_id: definition.id,
            tag_definition: definition,
            weight: Decimal.new(seconds)
          }
        end

      {transaction.id, if(tags == [], do: [%EntityTag{kind: :company}], else: tags)}
    end)
  end

  defp analysis_scope(%Scope{tenant: tenant}) do
    %Scope{actor: %SystemActor{org_id: tenant, role: :analysis_reader}, tenant: tenant}
  end

  defp internal?(tags), do: Enum.any?(tags, &(&1.kind == :internal))

  defp visible_entry?(tags, filters), do: internal?(tags) or matches_tag_filters?(tags, filters)

  defp matches_tag_filters?(_tags, []), do: true

  defp matches_tag_filters?(tags, filters) do
    Enum.any?(filters, fn
      {:company} ->
        Enum.any?(
          tags,
          &(&1.kind == :company or
              match?(%{kind: :project, tag_definition: %{overhead: true}}, &1))
        )

      {:taxes} ->
        Enum.any?(tags, &(&1.kind == :taxes))

      {:project, tag_def_id} ->
        Enum.any?(tags, &(&1.kind == :project and &1.tag_definition_id == tag_def_id))
    end)
  end
end
