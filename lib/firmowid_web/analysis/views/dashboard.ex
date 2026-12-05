defmodule FirmowidWeb.Analysis.Views.Dashboard do
  @moduledoc """
  Analysis of the company's money in two views: the summary of where every 100 zł of
  income went by category, and the trends month by month for the whole company or one
  project.

  Views share the selected period, any run of months, built from the authorized
  year summaries; a trends month opens the summary narrowed to it. Entries are
  assigned to projects in invoicing; tax estimates stay separate from realized
  totals. Each view can start an assistant conversation about what it shows, and
  suggests questions about its figures. A counterparty's confirmed category can be
  undone from the toast that follows it, so a mistaken click is not final.
  """
  use FirmowidWeb, :live_view

  import FirmowidWeb.DesignSystem.Components.MonthPicker, only: [month_range_picker: 1]
  import FirmowidWeb.Infrastructure.Flags, only: [flag_enabled?: 2]

  alias Firmowid.Analysis
  alias Firmowid.Analysis.CategoryReview
  alias Firmowid.Analysis.CounterpartyCategory
  alias Firmowid.Analysis.IndustryTemplate
  alias Firmowid.Analysis.ProjectProfitability
  alias Firmowid.Analysis.TagDefinition
  alias Firmowid.Core.UserRole
  alias FirmowidWeb.Analysis.Components.AskAssistant
  alias FirmowidWeb.Analysis.Components.FinancialOverview
  alias FirmowidWeb.Analysis.Components.FirstReview
  alias FirmowidWeb.Analysis.Components.MonthlyResults
  alias FirmowidWeb.Analysis.Components.PeriodDetails
  alias FirmowidWeb.Analysis.Components.ProjectSwitcher
  alias FirmowidWeb.Analysis.Utilities.Navigation
  alias FirmowidWeb.Analysis.Utilities.Periods
  alias FirmowidWeb.Assistant.Utilities.Navigation, as: AssistantNavigation
  alias FirmowidWeb.Core.Toast

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.ash_scope

    # Employees and sales invoicing cannot read the invoices and transactions the dashboard aggregates.
    if flag_enabled?(:analysis_dashboard, socket.assigns) and
         UserRole.at_least?(scope.actor.member.role, :invoicing) do
      if connected?(socket) do
        Phoenix.PubSub.subscribe(Firmowid.PubSub, "analysis-classification:#{scope.tenant}")
      end

      {:ok,
       assign(socket,
         tag_definitions: TagDefinition.list_tag_definitions!(scope: scope),
         first_review: nil,
         first_review_offered: false,
         classified_meanwhile: false,
         page_title: pgettext("main navigation", "Analysis"),
         # What each category confirmation replaced, by the token its toast's undo sends back.
         category_undos: %{}
       )}
    else
      {:ok, redirect(socket, to: ~p"/")}
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    view = Navigation.parse_view(params)

    # Only the trends show one project; the summary's categories need the whole company.
    tag_filters =
      if view.view == :trends,
        do:
          params
          |> Navigation.parse_tag_filters(socket.assigns.tag_definitions)
          |> Enum.filter(&match?({:project, _id}, &1))
          |> Enum.take(1),
        else: []

    socket =
      socket
      |> assign(params: view, tag_filters: tag_filters)
      |> load_view()
      |> offer_first_review()

    {:noreply, socket}
  end

  @impl true
  def handle_event("confirm-category", %{"key" => key, "side" => side} = params, socket) when is_binary(key) do
    with %{} = group <-
           Enum.find(
             review_groups(socket.assigns),
             &(&1.key == key and Atom.to_string(&1.side) == side and
                 to_string(&1.suggestion) == params["suggestion"] and
                 to_string(&1.source) == params["source"])
           ),
         category when category != nil <-
           Enum.find(
             IndustryTemplate.all_categories(group.side),
             &(Atom.to_string(&1) == params["category"])
           ) do
      confirm_category(socket, group, category)
    else
      nil -> {:noreply, socket}
    end
  end

  # From a confirmation's toast. The token only names what this page remembered, so a
  # forged one changes nothing.
  def handle_event("undo-category", %{"token" => token}, socket) do
    case Map.pop(socket.assigns.category_undos, token) do
      {nil, _undos} -> {:noreply, socket}
      {undo, undos} -> undo_category(assign(socket, :category_undos, undos), undo)
    end
  end

  # The first review goes through the counterparties to check when it starts, so their order stays put
  # while the owner's choices refresh the suggestions; it resumes where it was left in the same period.
  def handle_event("first-review-open", _params, socket) do
    if review_groups(socket.assigns) == [] do
      {:noreply, socket}
    else
      period = socket.assigns.params.period
      fresh = %{steps: nil, index: 0, period: period}

      first_review =
        case socket.assigns.first_review do
          %{steps: [_ | _] = steps, index: index, period: ^period} = state ->
            if index < length(steps), do: state, else: fresh

          _not_started_or_other_period ->
            fresh
        end

      {:noreply, assign(socket, first_review: Map.put(first_review, :open, true))}
    end
  end

  def handle_event("first-review-start", _params, %{assigns: %{first_review: %{steps: nil}}} = socket) do
    case review_groups(socket.assigns) do
      [] ->
        {:noreply, socket}

      _groups ->
        steps = CategoryReview.to_check(socket.assigns.review, FirstReview.size())
        {:noreply, update(socket, :first_review, &%{&1 | steps: steps, index: 0})}
    end
  end

  def handle_event(
        "first-review-step",
        %{"index" => index},
        %{assigns: %{first_review: %{steps: [_ | _] = steps}}} = socket
      )
      when is_integer(index) do
    {:noreply, update(socket, :first_review, &%{&1 | index: index |> max(0) |> min(length(steps))})}
  end

  def handle_event("first-review-close", _params, %{assigns: %{first_review: %{}}} = socket) do
    socket = update(socket, :first_review, &%{&1 | open: false})

    if socket.assigns.classified_meanwhile,
      do: {:noreply, socket |> assign(classified_meanwhile: false) |> load_view()},
      else: {:noreply, socket}
  end

  def handle_event("first-review-" <> _step, _params, socket), do: {:noreply, socket}

  def handle_event("select-period", %{"from" => from, "to" => to}, socket) when is_binary(from) and is_binary(to) do
    with {:ok, from} <- Date.from_iso8601(from),
         {:ok, to} <- Date.from_iso8601(to) do
      {from, to} =
        Enum.min_max_by([Date.beginning_of_month(from), Date.beginning_of_month(to)], & &1, Date)

      {:noreply, push_patch(socket, to: build_path(socket, period: {from, to}, month: nil))}
    else
      _invalid -> {:noreply, socket}
    end
  end

  def handle_event("select-period", _params, socket), do: {:noreply, socket}

  # A trends month of the whole company opens the summary narrowed to it.
  def handle_event("select-month", %{"month" => month}, %{assigns: %{params: %{view: :trends}, tag_filters: []}} = socket)
      when is_binary(month) do
    case Date.from_iso8601(month) do
      {:ok, month} ->
        month = Date.beginning_of_month(month)

        if month in closed_months(socket.assigns.summary),
          do: {:noreply, push_patch(socket, to: month_path(socket.assigns.params.period).(month))},
          else: {:noreply, socket}

      _invalid ->
        {:noreply, socket}
    end
  end

  def handle_event("select-month", _params, socket), do: {:noreply, socket}

  @impl true
  # Reloading the whole view takes seconds and would hold up the owner's clicks in the first
  # review, whose choices reload its categories anyway; the summary catches up when it closes.
  def handle_info(:analysis_classification_updated, socket) do
    if first_review_shown?(socket.assigns),
      do: {:noreply, assign(socket, classified_meanwhile: true)},
      else: {:noreply, load_view(socket)}
  end

  # Open in the summary of the period it started in; a link elsewhere leaves it open but hidden.
  defp first_review_shown?(%{params: %{view: :dashboard, period: period}, first_review: %{open: true, period: period}}),
    do: true

  defp first_review_shown?(_assigns), do: false

  defp can_tag?(assigns) do
    flag_enabled?(:analysis_dashboard, assigns) and
      assigns.ash_scope.actor.member.role in [:admin, :accountant]
  end

  # Category confirmations are confined to the dashboard's period details, including forged events.
  defp review_groups(%{params: %{view: :dashboard}, review: %{} = review} = assigns) do
    if can_tag?(assigns), do: review.groups, else: []
  end

  defp review_groups(_assigns), do: []

  defp confirm_category(socket, group, category) do
    previous = counterparty_rules(group, socket.assigns.ash_scope)

    # Each of the counterparty's names gets the rule, so a period showing only one applies it too.
    result =
      Enum.reduce_while(group.names, nil, fn name, _result ->
        %{
          side: group.side,
          counterparty_key: CategoryReview.key(name),
          counterparty_name: name,
          category: category,
          suggested_category: group.suggestion,
          suggestion_source: group.source
        }
        |> CounterpartyCategory.confirm(scope: socket.assigns.ash_scope)
        |> case do
          {:ok, rule} -> {:cont, {:ok, rule}}
          error -> {:halt, error}
        end
      end)

    # A corrected suggestion teaches the classifier, so its other suggestions are refreshed.
    if category != group.suggestion, do: refresh_suggestions(socket)

    socket = load_review(socket)

    case result do
      {:ok, _rule} ->
        token = Ecto.UUID.generate()
        # The undo needs the counterparty, not the entries the review kept with it.
        undo = %{group: Map.delete(group, :entries), category: category, previous: previous}
        undo_toast(token, "#{group.name}: #{PeriodDetails.category_label(category)}")

        {:noreply, update(socket, :category_undos, &Map.put(&1, token, undo))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not update categories."))}
    end
  end

  # Puts back the rules the confirmation replaced and forgets the ones it added, so the
  # counterparty's earlier category, or its suggestion, applies again.
  defp undo_category(socket, %{group: group, category: category, previous: previous}) do
    scope = socket.assigns.ash_scope
    previous = Map.new(previous, &{&1.counterparty_key, &1})

    result =
      group
      |> counterparty_rules(scope)
      |> Enum.reduce_while(:ok, fn rule, :ok ->
        case restore_rule(rule, Map.get(previous, rule.counterparty_key), scope) do
          {:error, _} = error -> {:halt, error}
          _restored -> {:cont, :ok}
        end
      end)

    # The classifier learned from the undone correction, so it relearns without it.
    if category != group.suggestion, do: refresh_suggestions(socket)

    socket = load_review(socket)

    case result do
      :ok ->
        {:noreply, socket}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, gettext("Could not update categories."))}
    end
  end

  # A name without a rule before the confirmation loses the one it got.
  defp restore_rule(rule, nil, scope), do: CounterpartyCategory.forget(rule, scope: scope)

  defp restore_rule(_rule, before, scope) do
    before
    |> Map.take([
      :side,
      :counterparty_key,
      :counterparty_name,
      :category,
      :suggested_category,
      :suggestion_source
    ])
    |> CounterpartyCategory.confirm(scope: scope)
  end

  # The owner's rules for the group's names, as one confirmation writes them.
  defp counterparty_rules(group, scope) do
    keys = MapSet.new(group.names, &CategoryReview.key/1)
    rules = CounterpartyCategory.list!(scope: scope)
    Enum.filter(rules, &(&1.side == group.side and &1.counterparty_key in keys))
  end

  defp refresh_suggestions(socket) do
    for year <- years(socket.assigns.params.period),
        do: Analysis.classify_categories_later(year, true, socket.assigns.ash_scope)
  end

  # Shown for 10 seconds, like the inbox's removal, so a mistaken click can still be
  # taken back; its undo comes back through `undo-category`.
  defp undo_toast(token, message) do
    LiveToast.send_toast(:info, message,
      duration: 10_000,
      action: fn assigns ->
        assigns = assign(assigns, :token, token)

        ~H"""
        <Toast.undo_action on_click={JS.push("undo-category", value: %{token: @token})} />
        """
      end
    )
  end

  defp load_view(%{assigns: %{params: %{view: :trends} = params, tag_filters: tag_filters, ash_scope: scope}} = socket) do
    assign(socket,
      summary: Analysis.period_summary(params.period, tag_filters, scope),
      review: nil
    )
  end

  defp load_view(%{assigns: %{params: params, ash_scope: scope}} = socket) do
    summary = Analysis.period_summary(params.period, [], scope)

    socket
    |> assign(summary: summary, previous: previous(details_months(params, summary), scope))
    |> load_review()
  end

  # What the summary compares with: a month with the month before, more months with the
  # same months a year earlier, so seasons match. Without income then there is nothing to compare.
  defp previous([], _scope), do: nil

  defp previous(months, scope) do
    shift = if length(months) == 1, do: -1, else: -12

    {from, to} =
      period =
      {Date.shift(List.first(months), month: shift), Date.shift(List.last(months), month: shift)}

    totals = Analysis.period_summary(period, [], scope).totals

    if Decimal.positive?(totals.total_income) do
      review = Analysis.get_category_review(Date.range(from, Date.end_of_month(to)), scope)

      %{
        period: period,
        income: totals.total_income,
        result: totals.net_profit,
        groups: CategoryReview.period(review, Navigation.months(period), [])
      }
    end
  end

  # The owner's first visit, before they chose any category, opens the categories and the
  # counterparties to check. Nothing records it: until their first choice, each visit offers it again.
  defp offer_first_review(%{assigns: %{first_review_offered: false, params: %{view: :dashboard}}} = socket) do
    %{review: review, ash_scope: scope, params: %{period: period}} = socket.assigns
    socket = assign(socket, first_review_offered: true)

    if scope.actor.member.role == :admin and review.rules == %{} and
         review_groups(socket.assigns) != [],
       do: assign(socket, first_review: %{open: true, steps: nil, index: 0, period: period}),
       else: socket
  end

  defp offer_first_review(socket), do: socket

  # Entries without a category are classified in the background for members who may store categories.
  defp load_review(socket) do
    %{params: %{period: {from, to} = period}, ash_scope: scope} = socket.assigns
    review = Analysis.get_category_review(Date.range(from, Date.end_of_month(to)), scope)

    # A unique conflict returns the existing job, so reopening the view queues nothing new.
    # The previous year follows, so it is ready when the owner first looks back.
    if review.unclassified != [] and can_tag?(socket.assigns) do
      for year <- Enum.uniq(years(period) ++ [Date.utc_today().year - 1]),
          do: Analysis.classify_categories_later(year, false, scope)
    end

    assign(socket, :review, review)
  end

  # The whole company's projects with their own income and costs; one project's trends have none.
  defp projects(summary, []),
    do: ProjectProfitability.from_year_summary(%{summary | months: closed(summary)}, %{}).annual.projects

  defp projects(_summary, _tag_filters), do: []

  defp closed(summary), do: Enum.filter(summary.months, & &1.closed?)

  defp closed_months(summary), do: summary |> closed() |> Enum.map(& &1.month)

  defp years({from, to}), do: Enum.to_list(from.year..to.year)

  defp build_path(socket, overrides) do
    {tag_filters, overrides} = Keyword.pop(overrides, :tag_filters, socket.assigns.tag_filters)

    socket.assigns.params
    |> Map.merge(Map.new(overrides))
    |> Navigation.view_path(tag_filters)
  end

  defp view_for(params, :dashboard), do: %{view: :dashboard, period: params.period, month: nil}
  defp view_for(params, :trends), do: %{view: :trends, period: params.period}

  defp month_path(period), do: &Navigation.view_path(%{view: :dashboard, period: period, month: &1}, [])

  defp project_options(params, tag_filters, definitions) do
    company = %{
      name: gettext("Whole company"),
      patch: Navigation.view_path(view_for(params, :trends), []),
      selected?: tag_filters == []
    }

    projects =
      for definition <- Enum.sort_by(definitions, &String.downcase(&1.name)),
          not definition.overhead do
        key = {:project, definition.id}

        %{
          name: definition.name,
          patch: Navigation.view_path(view_for(params, :trends), [key]),
          selected?: tag_filters == [key]
        }
      end

    [company | projects]
  end

  # What the assistant is asked about: the view on screen, its period and month or project.
  defp assistant_context(params, summary, tag_filters, definitions) do
    {view, title} =
      case params.view do
        :dashboard -> {"summary", pgettext("analysis view", "Summary")}
        :trends -> {"trends", pgettext("analysis view", "Trends")}
      end

    month = if params.view == :dashboard, do: selected_month(params, summary)
    project_id = Enum.find_value(tag_filters, fn {:project, id} -> id end)

    shown =
      cond do
        params.view == :dashboard -> details_title(params, summary)
        project_id -> "#{Periods.label(params.period)} · #{slice_name(tag_filters, definitions)}"
        true -> Periods.label(params.period)
      end

    %{
      view: view,
      from: Date.to_iso8601(elem(params.period, 0)),
      to: Date.to_iso8601(elem(params.period, 1)),
      month: month && Date.to_iso8601(month),
      project_id: project_id,
      # The conversation keeps at most 200 characters of it; a long project name must not fail the ask.
      title: String.slice(gettext("%{view}: %{period}", view: title, period: shown), 0, 200)
    }
  end

  # A month that is not closed has no result to show, so a link to one shows the whole period.
  defp selected_month(%{month: %Date{} = month}, summary) do
    if month in closed_months(summary), do: month
  end

  defp selected_month(_params, _summary), do: nil

  defp details_months(params, summary) do
    case selected_month(params, summary) do
      nil -> closed_months(summary)
      month -> [month]
    end
  end

  # A month compares with the period's other closed months, its usual baseline.
  defp compared_months(params, summary) do
    case selected_month(params, summary) do
      nil -> []
      month -> closed_months(summary) -- [month]
    end
  end

  # The details cover only closed months, so their title names those.
  defp details_title(params, summary) do
    closed = closed_months(summary)

    cond do
      month = selected_month(params, summary) ->
        Periods.month_name(month, "LLLL y")

      closed == [] or closed == Enum.map(summary.months, & &1.month) ->
        Periods.label(params.period)

      true ->
        Periods.label({List.first(closed), List.last(closed)})
    end
  end

  # The picker holds only ranges; a single month or a calendar year is shown as its label instead,
  # so two clicks start a new range.
  defp range({%Date{month: 1, year: year}, %Date{month: 12, year: year}}), do: nil
  defp range({from, to}) when from != to, do: {from, to}
  defp range(_month), do: nil

  defp slice_name(filters, definitions) do
    Enum.map_join(filters, ", ", fn
      {:project, id} -> definitions |> Enum.find(&(&1.id == id)) |> Map.fetch!(:name)
      {:company} -> gettext("Company")
      {:taxes} -> gettext("Taxes")
    end)
  end

  attr :label, :string, required: true

  slot :option, required: true do
    attr :id, :string, required: true
    attr :patch, :string, required: true
    attr :active, :boolean, required: true
  end

  # Figma's segmented control: the views of the analysis, one of them active.
  defp view_switch(assigns) do
    ~H"""
    <nav
      aria-label={@label}
      class="flex h-9 items-center gap-0.5 overflow-hidden rounded-sm border border-grey-200"
    >
      <FirmowidUI.Components.Link.link
        :for={option <- @option}
        kind="unstyled"
        id={option.id}
        patch={option.patch}
        aria-current={option.active && "page"}
        class={[
          "flex h-full items-center px-3 text-sm/none font-medium whitespace-nowrap transition-colors",
          if(option.active,
            do: "bg-grey-200 text-grey-900",
            else: "text-grey-700 hover:text-grey-900"
          )
        ]}
      >
        {render_slot(option)}
      </FirmowidUI.Components.Link.link>
    </nav>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="analysis-dashboard" class="mx-auto flex w-full max-w-7xl flex-col gap-6 py-4">
      <div class="flex flex-col gap-6">
        <header class="flex flex-wrap items-end justify-between gap-4">
          <h1 class="text-3xl/[1.3] font-bold text-grey-900">
            {pgettext("main navigation", "Analysis")}
          </h1>
          <AskAssistant.button
            :if={AssistantNavigation.available?(@current_org)}
            id="analysis-ask-assistant"
            context={assistant_context(@params, @summary, @tag_filters, @tag_definitions)}
          />
        </header>
        <div class="flex flex-wrap items-center justify-between gap-4">
          <div class="flex flex-wrap items-center gap-4">
            <.month_range_picker
              id="analysis-period-picker"
              selected={range(@params.period)}
              label={Periods.label(@params.period)}
              clear_label={gettext("This year")}
              aria-label={gettext("Period")}
              data-position="bottom left"
            />
            <.view_switch label={gettext("Analysis views")}>
              <:option
                id="analysis-overview"
                patch={Navigation.view_path(view_for(@params, :dashboard), [])}
                active={@params.view == :dashboard}
              >
                {pgettext("analysis view", "Summary")}
              </:option>
              <:option
                id="analysis-trends-tab"
                patch={Navigation.view_path(view_for(@params, :trends), @tag_filters)}
                active={@params.view == :trends}
              >
                {pgettext("analysis view", "Trends")}
              </:option>
            </.view_switch>
          </div>
          <ProjectSwitcher.switcher
            :if={@params.view == :trends}
            id="analysis-project-switcher"
            label={
              if @tag_filters == [],
                do: gettext("Whole company"),
                else: slice_name(@tag_filters, @tag_definitions)
            }
            options={project_options(@params, @tag_filters, @tag_definitions)}
          />
          <FirmowidUI.Components.Button.button
            :if={@params.view == :dashboard and review_groups(assigns) != []}
            id="analysis-first-review-open"
            type="button"
            variant="tertiary"
            size="big"
            phx-click="first-review-open"
          >
            <Lucideicons.list_checks aria-hidden="true" />
            {gettext("Check categories")}
          </FirmowidUI.Components.Button.button>
        </div>
      </div>
      <PeriodDetails.details
        :if={@params.view == :dashboard}
        title={details_title(@params, @summary)}
        title_shown={details_title(@params, @summary) != Periods.label(@params.period)}
        previous={@previous}
        whole_period={
          selected_month(@params, @summary) &&
            Navigation.view_path(view_for(@params, :dashboard), [])
        }
        months={Enum.filter(@summary.months, &(&1.month in details_months(@params, @summary)))}
        groups={
          @review &&
            CategoryReview.period(
              @review,
              details_months(@params, @summary),
              compared_months(@params, @summary)
            )
        }
        industry={@review && @review.industry}
        can_edit={can_tag?(assigns)}
        assistant={
          if AssistantNavigation.available?(@current_org),
            do: assistant_context(@params, @summary, @tag_filters, @tag_definitions)
        }
      />
      <FirstReview.review
        :if={first_review_shown?(assigns)}
        review={@review}
        steps={@first_review.steps}
        index={@first_review.index}
        period={Periods.label(@params.period)}
      />
      <%= if @params.view == :trends do %>
        <FinancialOverview.overview
          summary={@summary}
          tag_filters={@tag_filters}
        />
        <AskAssistant.tiles
          :if={AssistantNavigation.available?(@current_org)}
          id="analysis-trends-questions"
          context={assistant_context(@params, @summary, @tag_filters, @tag_definitions)}
          questions={AskAssistant.trends(@summary.months, projects(@summary, @tag_filters))}
        />
        <MonthlyResults.table
          months={@summary.months}
          totals={@summary.totals}
          month_path={@tag_filters == [] && month_path(@params.period)}
        />
      <% end %>
    </div>
    """
  end
end
