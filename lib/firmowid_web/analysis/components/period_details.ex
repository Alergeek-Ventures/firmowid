defmodule FirmowidWeb.Analysis.Components.PeriodDetails do
  @moduledoc """
  The selected period of the analysis (a month, several months or the year):
  what is left of every 100 zł of income as a strip of the largest
  costs (and the same for the last three months of a longer period), then
  questions for the assistant about these figures, then costs and income by template
  category with their monthly trend and amount out of every 100 zł of income. A single
  month compares each category with its usual monthly amount. Unpaid invoices are
  mentioned beside the totals they are missing from. A category's counterparties are
  hidden until the category is expanded. With `can_edit`, a counterparty row opens the
  categories of the organization's industry to confirm or move it to.
  Sends `confirm-category` (with the group's `side`, `key`, `suggestion` and
  `source`, and the chosen `category`).
  """
  use FirmowidWeb, :html

  import FirmowidWeb.Analysis.Utilities.Amounts, only: [whole_money: 1]
  import FirmowidWeb.DesignSystem.Components.EmptyState, only: [empty_state: 1]
  import FirmowidWeb.DesignSystem.Components.FigmaIcon, only: [figma_icon: 1]
  import FirmowidWeb.DesignSystem.Components.Menu, only: [dropdown_panel_styles: 0]

  alias Firmowid.Analysis.IndustryTemplate
  alias Firmowid.Cldr.Number
  alias FirmowidWeb.Analysis.Components.AskAssistant
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation
  alias Phoenix.LiveView.Rendered

  @categories_at_once 4
  @documents_at_once 3
  @notable_change Decimal.new("0.1")
  @material_share Decimal.new("0.02")

  attr :title, :string, required: true, doc: "the months the summary covers"

  attr :title_shown, :boolean,
    default: true,
    doc: "whether the title is shown; otherwise it keeps its place, so the page does not jump"

  attr :whole_period, :string,
    default: nil,
    doc: "path of the whole period's summary, shown as a link when the title names one of its months"

  attr :filter, :map,
    default: nil,
    doc:
      "`%{name, clear}` when the figures count only the selected filters: their names and the path of the whole company"

  attr :month_open, :boolean,
    default: false,
    doc: "whether the title's month has not closed yet, so its figures may still change"

  attr :nothing, :boolean,
    default: false,
    doc: "whether the shown months hold nothing of the filters, so an empty state replaces the figures"

  attr :elsewhere, :map,
    default: nil,
    doc: "`%{name, path}` of the open month that holds entries of the filters, which the empty state points to"

  attr :months, :list,
    required: true,
    doc: "the period's months of the `YearSummary.get/3` result"

  attr :previous, :map,
    default: nil,
    doc: "the period compared with, as `%{period, income, result, groups}` with its `CategoryReview.period/3` groups"

  attr :groups, :list,
    required: true,
    doc: "`CategoryReview.period/3` groups of the shown months"

  attr :industry, :atom,
    default: nil,
    doc: "organization's industry, for the categories a counterparty can move to"

  attr :can_edit, :boolean,
    default: false,
    doc: "whether the member may confirm counterparty categories"

  attr :assistant, :map,
    default: nil,
    doc: "the assistant context of `AskAssistant.button/1`; nil when the plan has no assistant"

  attr :return_to, :string, required: true, doc: "the analysis address its documents lead back to"

  attr :open_documents, :any,
    required: true,
    doc: "`{side, key}` of the counterparty whose menu lists all its documents, else nil"

  @doc "Renders what is left of the period's income and its costs and income by category."
  @spec details(map()) :: Rendered.t()
  def details(assigns) do
    %{months: months, groups: groups} = assigns
    income = sum(months, & &1.totals.total_income)
    result = sum(months, & &1.totals.net_profit)
    dates = Enum.map(months, & &1.month)
    expenses_total = months |> sum(& &1.totals.total_expenses) |> Decimal.abs()

    assigns =
      assign(assigns,
        expenses:
          groups
          |> column(:expenses, expenses_total, sum(months, &unpaid(&1, :expenses)), income, dates)
          |> with_documents(dates),
        income:
          groups
          |> column(:income, income, sum(months, &unpaid(&1, :income)), income, dates)
          |> with_documents(dates)
      )

    # Every amount out of 100 zł is rounded once, so the strip and the rows agree.
    {costs, kept} = per_100_of(assigns.expenses.categories, income, result)
    {incomes, _kept} = per_100_of(assigns.income.categories, income, Decimal.new(0))

    story = story(costs, kept, income)

    assigns =
      assign(assigns,
        expenses: %{assigns.expenses | categories: costs},
        income: %{assigns.income | categories: incomes},
        story: story,
        questions:
          if(months == [],
            do: [],
            else:
              AskAssistant.summary(%{
                costs: Enum.map(costs, &Map.put(&1, :label, label(&1.key, false))),
                kept: story && story.kept,
                spent: story && story.spent,
                income: income,
                unpaid_income: assigns.income.unpaid,
                months: months
              })
          ),
        comparisons:
          Enum.reject(
            [
              previous(assigns.expenses.categories, assigns.previous),
              recent(assigns.expenses.categories, months)
            ],
            &is_nil/1
          )
      )

    ~H"""
    <section
      id="analysis-period"
      aria-labelledby="analysis-period-title"
      class="@container flex flex-col gap-6"
    >
      <div class="flex flex-col gap-4">
        <div class="flex flex-col gap-1">
          <header class={[
            "flex flex-wrap items-baseline gap-x-4 gap-y-1",
            !@title_shown && "invisible"
          ]}>
            <h2 id="analysis-period-title" class="text-sm/[1.35] text-grey-600">
              {if @filter,
                do: gettext("%{period} · only: %{filter}", period: @title, filter: @filter.name),
                else: @title}
            </h2>
            <FirmowidUI.Components.Link.link
              :if={@whole_period}
              kind="unstyled"
              id="analysis-whole-period"
              patch={@whole_period}
              class="text-sm/[1.35] text-grey-700 underline active:text-grey-900"
            >
              {gettext("Show the whole period")}
            </FirmowidUI.Components.Link.link>
            <.company_link :if={@filter} id="analysis-clear-filter" path={@filter.clear} />
          </header>
          <p :if={@month_open} id="analysis-month-open" class="text-sm/[1.35] text-grey-600">
            {gettext("The month has not closed yet — amounts may change.")}
          </p>
          <.sentence :if={@story} story={@story} />
        </div>
        <p :if={@months == [] and !@nothing} id="analysis-period-open" class="text-sm text-grey-700">
          {gettext("No month of this period is closed yet.")}
        </p>
        <.story :if={@story} story={@story} comparisons={@comparisons} />
      </div>
      <.nothing :if={@nothing} filter={@filter} elsewhere={@elsewhere} />
      <AskAssistant.tiles
        :if={@assistant && !@nothing && !(empty?(@expenses) and empty?(@income))}
        id="analysis-period-questions"
        context={@assistant}
        questions={@questions}
      />
      <div
        :if={@months != [] and !@nothing}
        class="grid grid-cols-[minmax(0,1fr)] gap-8 pt-4 @5xl:grid-cols-2"
      >
        <.column
          id="analysis-period-expenses"
          title={gettext("Costs")}
          column={@expenses}
          filter={@filter}
          industry={@industry}
          can_edit={@can_edit}
          return_to={@return_to}
          open_documents={@open_documents}
        />
        <.column
          id="analysis-period-income"
          title={gettext("Income")}
          column={@income}
          filter={@filter}
          industry={@industry}
          can_edit={@can_edit}
          return_to={@return_to}
          open_documents={@open_documents}
        />
      </div>
    </section>
    """
  end

  attr :filter, :map, required: true, doc: "`%{name, clear}` of the filters that hold nothing"

  attr :elsewhere, :map,
    default: nil,
    doc: "`%{name, path}` of the open month that holds entries of the filters, when the shown months hold none"

  @doc "Renders the empty state of a filter that holds nothing in the months shown."
  @spec nothing(map()) :: Rendered.t()
  def nothing(assigns) do
    ~H"""
    <.nothing_here
      id="analysis-period-nothing"
      title={gettext("No entries with the category %{filter}", filter: @filter.name)}
    >
      {if @elsewhere,
        do: gettext("Entries with this category are only in a month that has not closed yet."),
        else:
          gettext(
            "Mark invoices or transactions with the category %{filter} and they will appear here.",
            filter: @filter.name
          )}
      <FirmowidUI.Components.Link.link
        :if={@elsewhere}
        kind="unstyled"
        id="analysis-nothing-elsewhere"
        patch={@elsewhere.path}
        class="mt-2 block text-xs/[1.4] font-medium text-grey-600 underline hover:text-grey-700"
      >
        {gettext("Show %{month}", month: @elsewhere.name)}
      </FirmowidUI.Components.Link.link>
    </.nothing_here>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  slot :inner_block, required: true

  # The empty state of the Projects page: the same frame, spacing and text, with the folder icon.
  defp nothing_here(assigns) do
    ~H"""
    <.empty_state
      id={@id}
      size="small"
      title={@title}
      class="gap-4! py-16! [&>div>p]:leading-[normal]"
    >
      <:icon><.figma_icon name="projekty" class="text-grey-400" /></:icon>
      <p class="text-sm/[1.35] text-grey-600">{render_slot(@inner_block)}</p>
    </.empty_state>
    """
  end

  attr :id, :string, default: nil
  attr :path, :string, required: true

  # The way back from a filter to the whole company, small like "See in analysis" on a transaction.
  defp company_link(assigns) do
    ~H"""
    <FirmowidUI.Components.Link.link
      kind="unstyled"
      id={@id}
      patch={@path}
      class="text-xs/[1.4] font-medium text-grey-600 underline hover:text-grey-700"
    >
      {gettext("Show the whole company")}
    </FirmowidUI.Components.Link.link>
    """
  end

  @doc """
  Where every 100 zł of the `months`' income went, as the strip of `details/1` shows it:
  its `segments` (the largest costs, the rest and what stayed, each with its `label`,
  `per_100`, `share` and `tone`), what `kept` out of every 100 zł, or nil after a loss, and
  what was `spent`. Nil without income or costs. Used where the strip is drawn outside the
  page, as in `Firmowid.Analysis.IntroductionEmail`, so both show the same numbers.
  """
  @spec story_of([map()], [map()]) :: map() | nil
  def story_of(months, groups) do
    income = sum(months, & &1.totals.total_income)
    result = sum(months, & &1.totals.net_profit)
    zero = Decimal.new(0)
    expenses = column(groups, :expenses, zero, zero, income, Enum.map(months, & &1.month))
    {costs, kept} = per_100_of(expenses.categories, income, result)

    story(costs, kept, income)
  end

  attr :story, :map, required: true

  # Where every 100 zł of income went, in one sentence. The amount takes the colour of what
  # stayed in the strip, or of a loss.
  defp sentence(assigns) do
    {sentence, amount, tone} =
      if assigns.story.kept,
        do:
          {gettext("Of every %{hundred} of income, %{amount} stayed.",
             hundred: whole_money(100),
             amount: "__AMOUNT__"
           ), assigns.story.kept, "bg-teal-600 text-teal-50"},
        else:
          {gettext("For every %{hundred} of income, %{amount} went out.",
             hundred: whole_money(100),
             amount: "__AMOUNT__"
           ), assigns.story.spent, "bg-brick-700 text-white"}

    [before, rest] = String.split(sentence, "__AMOUNT__", parts: 2)
    assigns = assign(assigns, before: before, amount: whole_money(amount), rest: rest, tone: tone)

    ~H"""
    <p class="text-xl/[1.3] font-medium text-balance text-grey-900 @xl:text-2xl/[1.3]">
      {@before}<span class={["rounded-sm box-decoration-clone px-2 whitespace-nowrap", @tone]}>{@amount}</span>{@rest}
    </p>
    """
  end

  attr :story, :map, required: true
  attr :comparisons, :list, required: true

  # One strip of where every 100 zł of income went and what stayed, with the other periods below.
  # Hovering a legend entry dims every other part, in the strip and in the other periods'.
  defp story(assigns) do
    slots =
      assigns.story.segments
      |> Enum.with_index()
      |> Map.new(fn {segment, i} -> {segment.key, i} end)

    assigns = assign(assigns, :slots, slots)

    ~H"""
    <div id="analysis-period-story" class="group/story contents">
      <.strip segments={@story.segments} slots={@slots} class="h-12 rounded-sm" />
      <ul class="flex flex-wrap gap-x-6 gap-y-2 text-sm/[1.35]">
        <li
          :for={segment <- @story.segments}
          data-legend={@slots[segment.key]}
          class={[
            "flex min-w-0 items-center gap-1.5 transition-opacity duration-150",
            dim_styles(@slots[segment.key])
          ]}
        >
          <span class="flex items-center gap-2">
            <span
              class={["size-2 shrink-0 rounded-xs", tone_styles(segment.tone)]}
              aria-hidden="true"
            />
            <span class={[
              "font-medium whitespace-nowrap tabular-nums",
              if(segment.key == :kept, do: "text-teal-700", else: "text-grey-900")
            ]}>
              {whole_money(segment.per_100)}
            </span>
          </span>
          <span class="min-w-0 truncate text-grey-600">{segment.label}</span>
        </li>
      </ul>
      <div
        :for={comparison <- @comparisons}
        class="flex items-center gap-4 text-sm/[1.35] text-grey-600"
      >
        <span class="shrink-0" title={comparison.months}>{comparison.label}</span>
        <.strip segments={comparison.segments} slots={@slots} class="h-2 min-w-0 flex-1 rounded-xs" />
        <span class="shrink-0 tabular-nums">
          <span :if={comparison.kept}>
            {gettext("%{amount} stayed", amount: whole_money(comparison.kept))}
          </span>
          <span :if={!comparison.kept and comparison.spent > 100} class="text-brick-700">
            {gettext("loss %{amount}", amount: whole_money(comparison.spent - 100))}
          </span>
        </span>
      </div>
    </div>
    """
  end

  attr :segments, :list, required: true
  attr :slots, :map, required: true, doc: "each part's place in the legend, by key"
  attr :class, :string, required: true

  defp strip(assigns) do
    ~H"""
    <div class={["flex gap-0.5 overflow-hidden", @class]} aria-hidden="true">
      <span
        :for={segment <- @segments}
        :if={segment.share > 0}
        class={[
          "min-w-1 transition-opacity duration-150",
          tone_styles(segment.tone),
          dim_styles(@slots[segment.key])
        ]}
        style={"flex: #{segment.share} 1 0"}
      />
    </div>
    """
  end

  # Dims a part while another legend entry is hovered. The strip has at most five parts (the
  # three largest costs, the rest and what stayed); a part missing from the legend always dims.
  defp dim_styles(0), do: "group-has-[[data-legend]:not([data-legend='0']):hover]/story:opacity-25"

  defp dim_styles(1), do: "group-has-[[data-legend]:not([data-legend='1']):hover]/story:opacity-25"

  defp dim_styles(2), do: "group-has-[[data-legend]:not([data-legend='2']):hover]/story:opacity-25"

  defp dim_styles(3), do: "group-has-[[data-legend]:not([data-legend='3']):hover]/story:opacity-25"

  defp dim_styles(4), do: "group-has-[[data-legend]:not([data-legend='4']):hover]/story:opacity-25"

  defp dim_styles(nil), do: "group-has-[[data-legend]:hover]/story:opacity-25"

  attr :id, :string, required: true
  attr :title, :string, required: true, doc: "the months the summary covers"

  attr :title_shown, :boolean,
    default: true,
    doc: "whether the title is shown; otherwise it keeps its place, so the page does not jump"

  attr :whole_period, :string,
    default: nil,
    doc: "path of the whole period's summary, shown as a link when the title names one of its months"

  attr :column, :map, required: true
  attr :filter, :map, default: nil
  attr :industry, :atom, required: true
  attr :can_edit, :boolean, required: true
  attr :return_to, :string, required: true
  attr :open_documents, :any, required: true

  defp column(assigns) do
    ~H"""
    <section id={@id} aria-labelledby={"#{@id}-title"} class="flex min-w-0 flex-col gap-3">
      <header class="flex items-center justify-between gap-3 text-lg/[1.3] font-medium text-grey-900">
        <h3 id={"#{@id}-title"}>{@title}</h3>
        <span class="tabular-nums">{whole_money(@column.total)}</span>
      </header>
      <.nothing_here
        :if={empty?(@column)}
        id={"#{@id}-nothing"}
        title={
          if @column.side == :income,
            do: pgettext("analysis column", "No income"),
            else: pgettext("analysis column", "No costs")
        }
      >
        {empty_column_text(@column.side, @filter)}
      </.nothing_here>
      <.level
        :if={!empty?(@column)}
        id={"#{@id}-categories"}
        categories={@column.categories}
        section={@id}
        column={@column}
        industry={@industry}
        can_edit={@can_edit}
        return_to={@return_to}
        open_documents={@open_documents}
      />
      <p :if={Decimal.positive?(@column.unpaid)} class="text-sm/[1.35] text-grey-600">
        {gettext("Not included: unpaid invoices %{amount}", amount: whole_money(@column.unpaid))}
      </p>
    </section>
    """
  end

  defp empty?(column), do: column.categories == [] and Decimal.eq?(column.total, 0)

  defp empty_column_text(:income, nil), do: gettext("There is no income in this period.")
  defp empty_column_text(:expenses, nil), do: gettext("There are no costs in this period.")

  defp empty_column_text(:income, filter),
    do: gettext("There is no income with the category %{filter} in this period.", filter: filter.name)

  defp empty_column_text(:expenses, filter),
    do: gettext("There are no costs with the category %{filter} in this period.", filter: filter.name)

  attr :id, :string, required: true
  attr :categories, :list, required: true
  attr :column, :map, required: true
  attr :industry, :atom, required: true
  attr :can_edit, :boolean, required: true
  attr :section, :string, required: true, doc: "the column's id, prefixing its categories' ids"
  attr :nested, :boolean, default: false
  attr :parent, :string, default: nil, doc: "the id of the contents a nested level leads back to"
  attr :return_to, :string, required: true
  attr :open_documents, :any, required: true

  # At most four categories at once: the largest and the rest, which zooms in on its
  # categories in their place; a nested level leads back.
  defp level(assigns) do
    {shown, rest} =
      if length(assigns.categories) <= @categories_at_once,
        do: {assigns.categories, []},
        else: Enum.split(assigns.categories, @categories_at_once - 1)

    # The browser keeps a toggled zoom across server renders by id; new rest categories reset it.
    zoom = :erlang.phash2(Enum.map(rest, & &1.key))

    assigns =
      assign(assigns,
        shown: shown,
        rest: rest,
        rest_tone: {assigns.column.side, @categories_at_once},
        here: "#{assigns.id}-here-#{zoom}",
        next: "#{assigns.id}-next-#{zoom}"
      )

    ~H"""
    <div id={@id} class="flex flex-col gap-2" hidden={@nested}>
      <div id={@here} class="contents">
        <FirmowidUI.Components.Button.button
          :if={@nested}
          type="button"
          variant="unstyled"
          class="group flex cursor-pointer items-center gap-1 self-start text-sm text-grey-700 min-block-6"
          phx-click={
            JS.toggle_attribute({"hidden", ""}, to: "##{@parent}")
            |> JS.toggle_attribute({"hidden", ""}, to: "##{@id}")
            |> JS.focus(to: "##{@parent}-rest button")
          }
        >
          <.figma_icon name="chevron_left" class="size-4 text-grey-500" />
          <span class="underline-offset-[.2em] pointer-fine:group-hover:underline">{gettext("Back")}</span>
        </FirmowidUI.Components.Button.button>
        <.category
          :for={category <- @shown}
          id={"#{@section}-#{category.key || "unassigned"}"}
          category={category}
          column={@column}
          industry={@industry}
          can_edit={@can_edit}
          return_to={@return_to}
          open_documents={@open_documents}
        />
        <div
          :if={@rest != []}
          id={"#{@here}-rest"}
          class="rounded-sm bg-white"
        >
          <h4>
            <FirmowidUI.Components.Button.button
              type="button"
              variant="unstyled"
              class="group flex w-full cursor-pointer items-center gap-4 px-4 py-3 text-start"
              aria-controls={@next}
              phx-click={
                JS.toggle_attribute({"hidden", ""}, to: "##{@here}")
                |> JS.toggle_attribute({"hidden", ""}, to: "##{@next}")
                |> JS.focus_first(to: "##{@next}")
              }
            >
              <span
                class={["size-2 shrink-0 rounded-xs", tone_styles(@rest_tone)]}
                aria-hidden="true"
              />
              <span class="flex min-w-0 flex-1 flex-col gap-0.5">
                <span class="flex items-center gap-1 text-sm/[1.3] font-medium text-grey-900">
                  <span class={["min-w-0 truncate", underline_styles(@column.side)]}>
                    {ngettext(
                      "The rest · %{count} category",
                      "The rest · %{count} categories",
                      length(@rest)
                    )}
                  </span>
                  <.figma_icon name="chevron_right" class="size-4 text-grey-500" />
                </span>
                <span class="truncate text-sm/[1.35] text-grey-600 tabular-nums">
                  {[
                    per_100_caption(sum_per_100(@rest)),
                    Enum.map_join(@rest, ", ", &label(&1.key, @can_edit))
                  ]
                  |> Enum.reject(&is_nil/1)
                  |> Enum.join(" · ")}
                </span>
              </span>
              <span class="min-w-20 shrink-0 text-end text-sm/[1.3] font-medium text-grey-900 tabular-nums">
                {whole_money(sum(@rest, & &1.amount))}
              </span>
            </FirmowidUI.Components.Button.button>
          </h4>
        </div>
      </div>
      <.level
        :if={@rest != []}
        id={@next}
        categories={@rest}
        parent={@here}
        section={@section}
        column={@column}
        industry={@industry}
        can_edit={@can_edit}
        return_to={@return_to}
        open_documents={@open_documents}
        nested
      />
    </div>
    """
  end

  attr :id, :string, required: true
  attr :category, :map, required: true
  attr :column, :map, required: true
  attr :industry, :atom, required: true
  attr :can_edit, :boolean, required: true
  attr :return_to, :string, required: true
  attr :open_documents, :any, required: true

  # The category alone; its counterparties expand from its header.
  defp category(assigns) do
    more = assigns.category.groups
    # As with zooming, other counterparties to expand get a fresh, collapsed list.
    more_id = "#{assigns.id}-more-#{:erlang.phash2(Enum.map(more, & &1.key))}"
    assigns = assign(assigns, more: more, more_id: more_id)

    ~H"""
    <div
      id={@id}
      class="flex flex-col rounded-sm bg-white"
    >
      <h4>
        <FirmowidUI.Components.Button.button
          type="button"
          variant="unstyled"
          id={"#{@more_id}-toggle"}
          disabled={@more == []}
          class="group flex w-full cursor-pointer items-center gap-4 px-4 py-3 text-start disabled:cursor-default"
          aria-expanded={@more != [] && "false"}
          aria-controls={@more != [] && @more_id}
          phx-click={
            JS.toggle_attribute({"data-open", ""}, to: "##{@more_id}")
            |> JS.toggle_attribute({"aria-expanded", "true", "false"})
          }
        >
          <span
            class={["size-2 shrink-0 rounded-xs", tone_styles(@category.tone)]}
            aria-hidden="true"
          />
          <span class="flex min-w-0 flex-1 flex-col gap-0.5">
            <span class="flex items-center gap-1 text-sm/[1.3] font-medium text-grey-900">
              <span class={[
                "min-w-0 truncate",
                underline_styles(@column.side)
              ]}>
                {label(@category.key, @can_edit)}
              </span>
              <.figma_icon
                :if={@more != []}
                name="chevron_down"
                class="size-4 text-grey-500 group-aria-expanded:rotate-180 motion-safe:transition-transform motion-safe:duration-200 motion-safe:ease-out"
              />
            </span>
            <span class="text-sm/[1.35] text-grey-600 tabular-nums">
              {per_100_caption(@category.per_100)}
              <span :if={@category.average}>· {usual_caption(
                @category.amount,
                @category.average,
                @column.total
              )}</span>
            </span>
          </span>
          <.sparkline
            :if={length(@category.monthly) >= 3}
            values={@category.monthly}
            side={@column.side}
          />
          <span class="min-w-20 shrink-0 text-end text-sm/[1.3] font-medium text-grey-900 tabular-nums">
            {whole_money(@category.amount)}
          </span>
        </FirmowidUI.Components.Button.button>
      </h4>
      <%!-- Collapsed rows keep their place at zero height, so opening and closing both slide;
      visibility hides them from assistive technology once the slide ends. --%>
      <div
        :if={@more != []}
        id={@more_id}
        class="invisible grid grid-rows-[0fr] opacity-0 data-open:visible data-open:grid-rows-[1fr] data-open:opacity-100 motion-safe:transition-[grid-template-rows,opacity,visibility] motion-safe:duration-250 motion-safe:ease-out"
      >
        <ul class="flex min-h-0 flex-col overflow-hidden ps-8 pe-2">
          <.counterparty
            :for={group <- @more}
            group={group}
            industry={@industry}
            can_edit={@can_edit}
            return_to={@return_to}
            open_documents={@open_documents}
          />
          <li class="h-2 shrink-0" aria-hidden="true" />
        </ul>
      </div>
    </div>
    """
  end

  attr :values, :list, required: true
  attr :side, :atom, required: true

  # The category's amount in each month of the period, scaled to its own largest month.
  defp sparkline(assigns) do
    max = assigns.values |> Enum.max(Decimal) |> Decimal.max(Decimal.new(1))
    step = 96 / (length(assigns.values) - 1)

    points =
      assigns.values
      |> Enum.with_index()
      |> Enum.map_join(" ", fn {value, index} ->
        y = 30 - Decimal.to_float(Decimal.div(value, max)) * 28
        "#{Float.round(index * step, 1)},#{Float.round(y, 1)}"
      end)

    assigns = assign(assigns, points: points)

    ~H"""
    <svg
      viewBox="0 0 96 32"
      preserveAspectRatio="none"
      class="hidden h-7 w-20 shrink-0 overflow-visible @md:block"
      aria-hidden="true"
    >
      <polygon points={"0,32 #{@points} 96,32"} class={sparkline_fill_styles(@side)} />
      <polyline
        points={@points}
        fill="none"
        stroke-width="1.5"
        stroke-linejoin="round"
        vector-effect="non-scaling-stroke"
        class={sparkline_stroke_styles(@side)}
      />
    </svg>
    """
  end

  # A hovered category name is underlined in its ledger side's dark colour, drawn from the left.
  defp underline_styles(:expenses), do: [underline_base_styles(), "after:bg-rust-700"]
  defp underline_styles(:income), do: [underline_base_styles(), "after:bg-teal-700"]

  # A rounded line under the name that grows from the left; its width animates, so the
  # rounded ends keep their shape.
  defp underline_base_styles,
    do:
      "relative pb-1 after:absolute after:start-0 after:bottom-0.5 after:h-0.5 after:w-0 after:rounded-full after:content-[''] motion-safe:after:transition-[width] motion-safe:after:duration-300 motion-safe:after:ease-out pointer-fine:group-enabled:group-hover:after:w-full"

  defp sparkline_fill_styles(:expenses), do: "fill-rust-100"
  defp sparkline_fill_styles(:income), do: "fill-teal-100"
  defp sparkline_stroke_styles(:expenses), do: "stroke-rust-700"
  defp sparkline_stroke_styles(:income), do: "stroke-teal-700"

  defp label(nil, true), do: gettext("Needs your choice")
  defp label(nil, false), do: gettext("Uncategorized")
  defp label(key, _can_edit), do: category_label(key)

  attr :group, :map, required: true
  attr :industry, :atom, required: true
  attr :can_edit, :boolean, required: true
  attr :return_to, :string, required: true
  attr :open_documents, :any, required: true

  # Salaries paid through payroll are certain, so their row only names how many people.
  defp counterparty(%{group: %{people: people}} = assigns) when people != nil do
    ~H"""
    <li class="flex h-8 items-center gap-4 px-2 text-sm/[1.35] text-grey-700">
      <span class="min-w-0 flex-1 truncate">
        {ngettext("Payroll · %{count} person", "Payroll · %{count} people", @group.people)}
      </span>
      <span class="shrink-0 tabular-nums">{whole_money(@group.amount)}</span>
    </li>
    """
  end

  defp counterparty(%{can_edit: false} = assigns) do
    ~H"""
    <li class="flex h-8 items-center gap-4 px-2 text-sm/[1.35] text-grey-700">
      <span class="min-w-0 flex-1 truncate">{@group.name}</span>
      <span class="shrink-0 tabular-nums">{whole_money(@group.amount)}</span>
    </li>
    """
  end

  # The whole row opens the categories; the chosen one is confirmed right away. Arrow keys
  # move between categories and closing the menu returns focus to the row. On touch
  # screens its rows are full tap targets.
  defp counterparty(assigns) do
    assigns =
      assign(
        assigns,
        :id,
        "analysis-counterparty-#{assigns.group.side}-#{:erlang.phash2({assigns.group.key, assigns.group.suggestion, assigns.group.source})}"
      )

    ~H"""
    <li>
      <FirmowidUI.Components.Button.button
        id={"#{@id}-trigger"}
        type="button"
        variant="unstyled"
        aria-haspopup="menu"
        aria-expanded="false"
        phx-click={
          JS.push_focus(to: "##{@id}-trigger")
          # Ahead of the popover's own focus, so the category keeps it over the documents above.
          |> JS.focus_first(to: "##{@id}-options")
          |> show_popover("#{@id}-menu")
        }
        class="flex h-8 w-full cursor-pointer items-center gap-4 rounded-sm px-2 text-start text-sm/[1.35] text-grey-700 active:bg-grey-200 aria-expanded:bg-grey-100 pointer-fine:hover:bg-grey-100"
      >
        <span class="flex min-w-0 flex-1 items-center gap-1.5">
          <span class={name_styles(@group.status)}>{@group.name}</span>
          <Lucideicons.check
            :if={@group.status == :confirmed}
            class="size-4 shrink-0 text-moss-700"
            aria-label={gettext("Confirmed")}
          />
        </span>
        <span class="shrink-0 tabular-nums">{whole_money(@group.amount)}</span>
      </FirmowidUI.Components.Button.button>
      <%!-- Fixed, so the collapsing list around the row, which hides its overflow, does not shrink the menu. --%>
      <.popover
        id={"#{@id}-menu"}
        reference_id={"#{@id}-trigger"}
        placement="bottom-start"
        strategy="fixed"
        class="fixed"
      >
        <div class={[
          "flex max-h-(--popover-available-height) flex-col overflow-y-auto overscroll-contain inline-[min(24rem,calc(100vw-2rem))] pointer-fine:w-72",
          dropdown_panel_styles()
        ]}>
          <.documents
            :if={@group.documents != []}
            id={@id}
            group={@group}
            return_to={@return_to}
            all?={@open_documents == {to_string(@group.side), @group.key}}
          />
          <p class="px-3 pt-2 pb-1 text-caps-sm/[1.3] font-medium text-grey-600 uppercase">
            {if @group.documents == [],
              do: gettext("Category for: %{name}", name: @group.name),
              else: gettext("Category")}
          </p>
          <p id={"#{@id}-reason"} class="px-3 pb-2 text-sm/[1.35] text-grey-600">{reason(@group)}</p>
          <div class="pt-1 pb-0.75" aria-hidden="true"><div class="h-px bg-grey-200" /></div>
          <div
            id={"#{@id}-options"}
            role="menu"
            aria-label={@group.name}
            aria-describedby={"#{@id}-reason"}
            phx-hook="ListboxKeys"
            class="flex flex-col"
          >
            <FirmowidUI.Components.Button.button
              :for={category <- category_options(@industry, @group)}
              type="button"
              variant="unstyled"
              role="menuitemradio"
              aria-checked={to_string(category == (@group.category || @group.suggestion))}
              phx-click={
                JS.push("confirm-category",
                  value: %{
                    side: @group.side,
                    key: @group.key,
                    suggestion: to_string(@group.suggestion),
                    source: to_string(@group.source),
                    category: category
                  }
                )
                |> hide_popover("#{@id}-menu")
              }
              class="flex min-h-11 w-full cursor-pointer items-center justify-between gap-2 rounded-sm px-3 text-start text-base text-black hover:bg-grey-200 active:bg-grey-300 pointer-fine:min-h-9 pointer-fine:text-sm/[1.35]"
            >
              {category_label(category)}
              <.figma_icon
                :if={category == (@group.category || @group.suggestion)}
                name="check"
                class="size-4"
              />
            </FirmowidUI.Components.Button.button>
          </div>
        </div>
      </.popover>
    </li>
    """
  end

  attr :id, :string, required: true
  attr :group, :map, required: true
  attr :return_to, :string, required: true
  attr :all?, :boolean, required: true

  # The documents behind the counterparty's amount, each a link to its page that leads back to this
  # analysis (`powrot_do`): the three largest, the rest only once asked for, so the page does not
  # carry every counterparty's whole list.
  defp documents(assigns) do
    documents = assigns.group.documents
    shown = if assigns.all?, do: documents, else: Enum.take(documents, @documents_at_once)

    assigns =
      assign(assigns,
        shown: Enum.with_index(shown),
        at_once: @documents_at_once,
        count: length(documents),
        more?: length(shown) < length(documents)
      )

    ~H"""
    <p
      id={"#{@id}-documents-title"}
      class="px-3 pt-2 pb-1 text-caps-sm/[1.3] font-medium text-grey-600 uppercase"
    >
      {gettext("Documents")}
    </p>
    <ul
      id={"#{@id}-documents"}
      aria-labelledby={"#{@id}-documents-title"}
      class="flex shrink-0 flex-col"
    >
      <li :for={{document, index} <- @shown}>
        <%!-- The first one revealed takes the focus of the button that leaves. --%>
        <.document
          id={"#{@id}-document-#{index}"}
          document={document}
          return_to={@return_to}
          focus?={@all? and index == @at_once}
        />
      </li>
    </ul>
    <FirmowidUI.Components.Button.button
      :if={@more?}
      id={"#{@id}-show-all"}
      type="button"
      variant="unstyled"
      phx-click={JS.push("show-all-documents", value: %{side: @group.side, key: @group.key})}
      class="mx-3 mt-1 mb-2 cursor-pointer self-start text-xs/[1.4] font-medium text-grey-600 underline hover:text-grey-700"
    >
      {gettext("Show all (%{count})", count: @count)}
    </FirmowidUI.Components.Button.button>
    <div class="pt-1 pb-0.75" aria-hidden="true"><div class="h-px bg-grey-200" /></div>
    """
  end

  attr :id, :string, required: true
  attr :document, :map, required: true
  attr :return_to, :string, required: true
  attr :focus?, :boolean, required: true

  defp document(assigns) do
    {type, id} = assigns.document.entity

    assigns =
      assign(assigns,
        path: document_path(type, id, assigns.return_to),
        title: document_title(assigns.document, type),
        caption: "#{document_type(type)} · #{Firmowid.Cldr.Date.to_string!(assigns.document.date, format: "dd.MM.y")}"
      )

    ~H"""
    <FirmowidUI.Components.Link.link
      id={@id}
      kind="unstyled"
      navigate={@path}
      phx-mounted={@focus? && JS.focus()}
      class="group flex min-h-11 w-full cursor-pointer items-center gap-2 rounded-sm px-3 py-1.5 text-start text-grey-900 hover:bg-grey-200 active:bg-grey-300"
    >
      <span class="flex min-w-0 flex-1 flex-col">
        <span class="flex items-baseline justify-between gap-3 text-sm/[1.35]">
          <span class="min-w-0 truncate">{@title}</span>
          <span class="shrink-0 text-grey-600 tabular-nums">{whole_money(@document.amount)}</span>
        </span>
        <span class="flex items-baseline justify-between gap-3 text-xs/[1.4] text-grey-600">
          <span class="min-w-0 truncate">{@caption}</span>
          <span
            :if={not Decimal.eq?(@document.amount, @document.full_amount)}
            class="shrink-0 whitespace-nowrap tabular-nums"
          >
            {gettext("Part of %{amount}", amount: whole_money(@document.full_amount))}
          </span>
        </span>
      </span>
      <.figma_icon name="chevron_right" class="size-4 shrink-0" />
    </FirmowidUI.Components.Link.link>
    """
  end

  defp document_path(:cost_invoice, id, return_to), do: InvoicingNavigation.cost_invoice_show_path(id, return_to)

  defp document_path(:sales_invoice, id, return_to), do: InvoicingNavigation.sales_invoice_show_path(id, return_to)

  defp document_path(:transaction, id, return_to), do: InvoicingNavigation.transaction_show_path(id, return_to)

  defp document_type(:cost_invoice), do: gettext("Cost invoice")
  defp document_type(:sales_invoice), do: gettext("Sales invoice")
  defp document_type(:transaction), do: gettext("Bank transaction")

  defp document_title(%{number: number}, _type) when is_binary(number) and number != "", do: number

  defp document_title(%{date: date}, :transaction), do: gettext("Transfer %{date}", date: Date.to_iso8601(date))

  defp document_title(_document, type), do: document_type(type)

  # Counterparties sit under their confirmed category, else under the suggestion, largest first.
  defp column(nil, side, total, unpaid, revenue, _dates),
    do: %{side: side, total: total, unpaid: unpaid, revenue: revenue, categories: []}

  defp column(groups, side, total, unpaid, revenue, dates) do
    categories =
      groups
      |> Enum.filter(&(&1.side == side))
      |> Enum.group_by(&(&1.category || &1.suggestion))
      |> Enum.map(fn {key, groups} ->
        %{
          key: key,
          amount: sum(groups, & &1.amount),
          average: if(hd(groups).average, do: sum(groups, & &1.average)),
          monthly: Enum.map(dates, fn date -> sum(groups, &Map.get(&1.months, date, Decimal.new(0))) end),
          groups:
            groups
            |> Enum.filter(&Decimal.positive?(&1.amount))
            |> Enum.sort_by(& &1.amount, {:desc, Decimal})
        }
      end)
      |> Enum.filter(&Decimal.positive?(&1.amount))
      |> Enum.sort_by(& &1.amount, {:desc, Decimal})
      |> Enum.with_index(&Map.put(&1, :tone, {side, &2}))

    %{side: side, total: total, unpaid: unpaid, revenue: revenue, categories: categories}
  end

  # Gives each counterparty its entries in the months shown, the largest first, for its menu.
  defp with_documents(column, dates) do
    categories =
      Enum.map(column.categories, fn category ->
        groups =
          Enum.map(category.groups, fn group ->
            documents =
              group.entries
              |> Enum.filter(&(&1.month in dates))
              |> Enum.sort_by(& &1.amount, {:desc, Decimal})

            Map.put(group, :documents, documents)
          end)

        %{category | groups: groups}
      end)

    %{column | categories: categories}
  end

  # The strip shows the largest costs (all of them when they fit), the rest, and what stayed.
  defp story([], _kept, _income), do: nil

  defp story(categories, kept, income) do
    if Decimal.positive?(income) do
      {top, rest} =
        if length(categories) <= @categories_at_once,
          do: {categories, []},
          else: Enum.split(categories, @categories_at_once - 1)

      segments =
        Enum.map(top, &segment(&1.key, label(&1.key, false), &1.amount, &1.per_100, &1.tone)) ++
          if(rest == [],
            do: [],
            else: [
              segment(
                :rest,
                ngettext(
                  "The rest · %{count} category",
                  "The rest · %{count} categories",
                  length(rest)
                ),
                sum(rest, & &1.amount),
                sum_per_100(rest),
                {:expenses, @categories_at_once}
              )
            ]
          ) ++
          if(kept,
            do: [
              segment(
                :kept,
                gettext("stays in the company"),
                kept.amount,
                kept.per_100,
                :kept
              )
            ],
            else: []
          )

      spent =
        categories
        |> sum(& &1.amount)
        |> Decimal.mult(100)
        |> Decimal.div(income)
        |> Decimal.round(0)
        |> Decimal.to_integer()

      %{segments: segments, kept: kept && kept.per_100, spent: spent}
    end
  end

  defp segment(key, label, amount, per_100, tone),
    do: %{key: key, label: label, per_100: per_100, share: Decimal.to_float(amount), tone: tone}

  # The period compared with, a month before or the same months a year earlier, in the
  # period's order and colours; its categories the period lacks join the rest.
  defp previous(_categories, nil), do: nil

  defp previous(categories, previous) do
    amounts =
      for {key, groups} <-
            previous.groups
            |> Enum.filter(&(&1.side == :expenses))
            |> Enum.group_by(&(&1.category || &1.suggestion)),
          into: %{},
          do: {key, sum(groups, & &1.amount)}

    keys = MapSet.new(categories, & &1.key)

    costs =
      Enum.map(categories, &%{&1 | amount: Map.get(amounts, &1.key, Decimal.new(0))}) ++
        for {key, amount} <- amounts,
            key not in keys,
            Decimal.positive?(amount),
            do: %{key: key, amount: amount, tone: {:expenses, @categories_at_once}}

    {label, months} =
      case previous.period do
        {month, month} ->
          {gettext("Previous mo."), "#{month_name(month)} #{month.year}"}

        {from, to} ->
          {gettext("Year before"), gettext("%{from} – %{to}", from: month_name(from), to: "#{month_name(to)} #{to.year}")}
      end

    comparison(label, months, costs, previous.income, previous.result)
  end

  # A longer period also shows its last three months, the company's latest shape, in the
  # period's order and colours so each part matches its row.
  defp recent(categories, [_, _, _, _ | _] = months) do
    recent = Enum.take(months, -3)
    dates = Enum.map(recent, & &1.month)

    costs =
      Enum.map(categories, fn category ->
        %{
          category
          | amount: category.monthly |> Enum.take(-3) |> Enum.reduce(Decimal.new(0), &Decimal.add/2)
        }
      end)

    comparison(
      gettext("Last 3 mo."),
      gettext("%{from} – %{to}",
        from: month_name(List.first(dates)),
        to: month_name(List.last(dates))
      ),
      costs,
      sum(recent, & &1.totals.total_income),
      sum(recent, & &1.totals.net_profit)
    )
  end

  defp recent(_categories, _months), do: nil

  # A thin strip of where every 100 zł of another period's income went; `months` names them.
  defp comparison(label, months, costs, income, result) do
    with true <- Decimal.positive?(income),
         {costs, kept} = per_100_of(costs, income, result),
         %{} = story <- story(costs, kept, income) do
      %{
        label: label,
        months: months,
        segments: story.segments,
        kept: story.kept,
        spent: story.spent
      }
    else
      _nothing -> nil
    end
  end

  # Gives each category its whole złoty out of every 100 of income, and returns what stayed
  # the same way. While something stays, costs and result add up to exactly 100, so the
  # rounding remainders go to the largest fractions; otherwise each is rounded alone.
  defp per_100_of(categories, income, result) do
    if Decimal.positive?(income) do
      kept? = Decimal.positive?(result)
      amounts = Enum.map(categories, & &1.amount) ++ if(kept?, do: [result], else: [])
      numbers = per_100(amounts, income, kept?)

      categories =
        categories
        |> Enum.zip(numbers)
        |> Enum.map(fn {category, n} -> Map.put(category, :per_100, n) end)

      {categories, if(kept?, do: %{amount: result, per_100: List.last(numbers)})}
    else
      {Enum.map(categories, &Map.put(&1, :per_100, nil)), nil}
    end
  end

  defp per_100(amounts, income, exact?) do
    raw = Enum.map(amounts, &Decimal.to_float(Decimal.div(Decimal.mult(&1, 100), income)))

    if exact? do
      floors = Enum.map(raw, &floor/1)

      bumped =
        raw
        |> Enum.with_index()
        |> Enum.sort_by(fn {value, _index} -> floor(value) - value end)
        |> Enum.take(max(100 - Enum.sum(floors), 0))
        |> MapSet.new(&elem(&1, 1))

      floors |> Enum.with_index() |> Enum.map(fn {n, i} -> if i in bumped, do: n + 1, else: n end)
    else
      Enum.map(raw, &round/1)
    end
  end

  # Without income nothing has a share of it.
  defp sum_per_100(categories) do
    if Enum.all?(categories, & &1.per_100), do: categories |> Enum.map(& &1.per_100) |> Enum.sum()
  end

  defp per_100_caption(nil), do: nil

  defp per_100_caption(per_100), do: gettext("%{amount} of every 100", amount: whole_money(per_100))

  # The three largest of a side are shades of its colour; the rest share the palest.
  defp tone_styles({:expenses, index}), do: Enum.at(~w(bg-rust-800 bg-rust-600 bg-rust-400), index, "bg-rust-200")

  defp tone_styles({:income, index}), do: Enum.at(~w(bg-teal-800 bg-teal-600 bg-teal-400), index, "bg-teal-200")

  defp tone_styles(:kept), do: "bg-teal-600"

  defp month_name(date), do: date |> Firmowid.Cldr.Date.to_string!(format: "LLL") |> String.capitalize()

  defp unpaid(%{unpaid: unpaid}, side), do: Map.fetch!(unpaid, side)

  # Deviations small relative to the category or to the whole column are noise.
  defp usual_caption(amount, average, total) do
    difference = amount |> Decimal.sub(average) |> Decimal.abs()
    change = if Decimal.positive?(average), do: amount |> Decimal.div(average) |> Decimal.sub(1)

    cond do
      change == nil ->
        gettext("not seen in other months")

      Decimal.lt?(Decimal.abs(change), @notable_change) or
          Decimal.lt?(difference, Decimal.mult(total, @material_share)) ->
        gettext("usually %{amount}", amount: whole_money(average))

      true ->
        gettext("usually %{amount} (%{change})",
          amount: whole_money(average),
          change: Number.to_string!(change, format: "+#,##0%;-#,##0%")
        )
    end
  end

  defp reason(%{status: :confirmed}), do: gettext("Your choice")
  defp reason(%{source: :certain}), do: gettext("Salary, ZUS or tax payment")

  defp reason(%{source: :jev, reason: [line | _]}), do: gettext("From the document: %{text}", text: line)

  defp reason(%{source: :jev}), do: gettext("Chosen from the counterparty's name")
  defp reason(_group), do: gettext("No suggestion yet; choose a category")

  defp category_options(industry, group) do
    options = IndustryTemplate.categories(industry, group.side)
    selected = group.category || group.suggestion
    if selected == nil or selected in options, do: options, else: options ++ [selected]
  end

  defp name_styles(:confirmed), do: "min-w-0 truncate text-grey-900"
  defp name_styles(_status), do: "min-w-0 truncate"

  defp sum(rows, fun), do: Enum.reduce(rows, Decimal.new(0), &Decimal.add(fun.(&1), &2))

  @doc "Names a template category."
  @spec category_label(IndustryTemplate.category()) :: String.t()
  def category_label(:goods), do: gettext("Goods and supplies")
  def category_label(:subcontractors), do: gettext("Subcontractors")
  def category_label(:payroll), do: gettext("Salaries and social security")
  def category_label(:premises), do: gettext("Premises and utilities")
  def category_label(:software), do: gettext("Software and IT")
  def category_label(:marketing), do: gettext("Marketing")
  def category_label(:services), do: gettext("External services")
  def category_label(:fees), do: gettext("Fees and commissions")
  def category_label(:transport), do: gettext("Transport and fuel")
  def category_label(:equipment), do: gettext("Equipment and office supplies")
  def category_label(:taxes), do: gettext("Taxes")
  def category_label(:other), do: gettext("Other costs")
  def category_label(:sales), do: gettext("Sales")
  def category_label(:on_site), do: gettext("On-site sales")
  def category_label(:delivery), do: gettext("Delivery platforms")
  def category_label(:catering), do: gettext("Catering and events")
  def category_label(:store), do: gettext("In-store sales")
  def category_label(:online), do: gettext("Online sales")
  def category_label(:other_income), do: gettext("Other income")
end
