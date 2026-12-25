defmodule FirmowidWeb.Admin.Views.Organizations do
  @moduledoc """
  Superuser list of customer organizations: who they are, how far they got with
  Firmowid, where they stand with billing and when someone last signed in.
  """

  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Billing.Month
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core
  alias Firmowid.Ksef
  alias FirmowidWeb.Admin.Components.AdminTabs
  alias FirmowidWeb.Admin.Components.SettlementComponents
  alias FirmowidWeb.Admin.Utilities.Navigation
  alias FirmowidWeb.Admin.Utilities.OrganizationOverview
  alias FirmowidWeb.Billing.Utilities.Worksheet

  @timezone "Europe/Warsaw"

  @legal_form_abbreviations [
    {"spółka komandytowo-akcyjna", "S.K.A."},
    {"spółka z ograniczoną odpowiedzialnością", "sp. z o.o."},
    {"spółka komandytowa", "sp. k."},
    {"spółka partnerska", "sp. p."},
    {"spółka jawna", "sp. j."},
    {"spółka akcyjna", "S.A."},
    {"spółka cywilna", "s.c."}
  ]

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, gettext("Superadmin panel"))}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    parsed = Navigation.list_params(params)
    search = Navigation.parse_search(parsed)
    plan_filter = Navigation.parse_plan(parsed)
    current_month = Month.current()
    now = DateTime.utc_now()

    filters = %{
      only_over_limit?: Navigation.parse_only_over_limit?(parsed),
      steps: Navigation.parse_steps(parsed),
      billing_stage: Navigation.parse_billing_stage(parsed),
      sign_in: Navigation.parse_sign_in(parsed)
    }

    organizations = list_organizations(socket.assigns.current_user, search, plan_filter)
    overviews = OrganizationOverview.load_all!(organizations, socket.assigns.current_user)
    ksef_statuses = Ksef.connection_statuses(Enum.map(organizations, & &1.id))

    rows =
      organizations
      |> Enum.map(&build_row(&1, overviews[&1.id], ksef_statuses, now))
      |> Enum.filter(&matches_filters?(&1, filters, now))
      |> sort_rows(Navigation.parse_sort(parsed))

    socket =
      socket
      |> assign(:params, parsed)
      |> assign(:search, search)
      |> assign(:plan_filter, plan_filter)
      |> assign(:filters, filters)
      |> assign(:now, now)
      |> assign(:current_month, current_month)
      |> assign(:form, to_form(%{"tylko_nadwyzki" => filters.only_over_limit?}))
      |> assign(:filter_form, to_form(Map.take(parsed, ~w(rozliczenie logowanie sortuj))))
      |> assign(:total_count, length(organizations))
      |> assign(:rows, rows)

    {:noreply, socket}
  end

  @impl true
  def handle_event("search", %{"szukaj" => search}, socket) do
    params = Map.put(socket.assigns.params, "szukaj", String.trim(search))

    {:noreply, push_patch(socket, to: Navigation.settlements_path(params))}
  end

  def handle_event("filter", filters, socket) do
    params =
      Map.merge(
        socket.assigns.params,
        Map.take(filters, ~w(rozliczenie logowanie sortuj))
      )

    {:noreply, push_patch(socket, to: Navigation.settlements_path(params))}
  end

  def handle_event("cycle_step", %{"krok" => key}, socket) do
    params = Navigation.cycle_step(socket.assigns.params, key)

    {:noreply, push_patch(socket, to: Navigation.settlements_path(params))}
  end

  def handle_event("filter_plan", %{"plan" => plan}, socket) do
    next_filter =
      case {socket.assigns.plan_filter, Navigation.parse_plan(%{"plan" => plan})} do
        {current, current} -> nil
        {_current, parsed} -> parsed
      end

    params =
      case next_filter do
        nil -> Map.delete(socket.assigns.params, "plan")
        value -> Map.put(socket.assigns.params, "plan", Atom.to_string(value))
      end

    {:noreply, push_patch(socket, to: Navigation.settlements_path(params))}
  end

  def handle_event("toggle_over_limit", _params, socket) do
    params =
      if socket.assigns.filters.only_over_limit? do
        Map.delete(socket.assigns.params, "tylko_nadwyzki")
      else
        Map.put(socket.assigns.params, "tylko_nadwyzki", "1")
      end

    {:noreply, push_patch(socket, to: Navigation.settlements_path(params))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex w-full max-w-7xl flex-col pb-4">
      <div class="z-10 flex flex-col gap-4 bg-grey-100 py-4 lg:sticky lg:top-navbar">
        <AdminTabs.admin_tabs active={:organizations} />
        <div class="flex flex-wrap items-center justify-between gap-4">
          <form class="w-full sm:w-90" phx-submit="search">
            <.search_field
              name="szukaj"
              value={@search}
              size="medium"
              placeholder={gettext("Search organizations")}
              phx-change="search"
              phx-debounce="300"
            />
          </form>
          <.switch
            class="ml-auto flex-row-reverse gap-4 select-none"
            label={gettext("Only over the limit")}
            field={@form[:tylko_nadwyzki]}
            phx-click="toggle_over_limit"
          />
        </div>

        <.form
          for={@filter_form}
          id="organization-filters"
          phx-change="filter"
          class="grid gap-3 sm:grid-cols-3"
        >
          <.input
            field={@filter_form[:rozliczenie]}
            type="select"
            label={gettext("Billing")}
            options={[
              {gettext("All"), ""}
              | Enum.map(Navigation.billing_stage_values(), fn {value, stage} ->
                  {billing_stage_filter_label(stage), value}
                end)
            ]}
          />
          <.input
            field={@filter_form[:logowanie]}
            type="select"
            label={gettext("Last sign-in")}
            options={[
              {gettext("Any time"), ""}
              | Enum.map(Navigation.sign_in_values(), fn {value, filter} ->
                  {sign_in_filter_label(filter), value}
                end)
            ]}
          />
          <.input
            field={@filter_form[:sortuj]}
            type="select"
            label={gettext("Order")}
            options={
              Enum.map(Navigation.sort_values(), fn {value, sort} -> {sort_label(sort), value} end)
            }
          />
        </.form>

        <div class="flex flex-wrap items-center gap-x-8 gap-y-3">
          <div id="step-filters" class="flex items-center gap-3">
            <span class="text-sm text-grey-700">{gettext("Steps:")}</span>
            <div class="flex flex-wrap items-center gap-2">
              <.button
                :for={{key, step} <- Navigation.step_values()}
                type="button"
                variant="filter"
                data-active={is_map_key(@filters.steps, step)}
                phx-click="cycle_step"
                phx-value-krok={key}
              >
                {step_filter_label(step, @filters.steps[step])}
              </.button>
            </div>
          </div>
          <div class="flex items-center gap-3">
            <span class="text-sm text-grey-700">{gettext("Plan:")}</span>
            <div class="flex flex-wrap items-center gap-2">
              <.button
                :for={plan <- PlanCatalog.plans()}
                type="button"
                variant="filter"
                data-active={@plan_filter == plan}
                phx-click="filter_plan"
                phx-value-plan={Atom.to_string(plan)}
              >
                {Worksheet.plan_label(plan)}
              </.button>
            </div>
          </div>
          <p class="ms-auto text-sm text-grey-700 tabular-nums">
            {gettext("%{shown} of %{total} organizations", shown: length(@rows), total: @total_count)}
          </p>
        </div>
      </div>

      <.empty_state
        :if={@rows == []}
        size="small"
        title={
          if @total_count > 0 or @search != "" or not is_nil(@plan_filter),
            do: gettext("No organizations found for the selected filters."),
            else: gettext("No organizations to display.")
        }
      />

      <div :if={@rows != []} class="rounded-sm bg-white">
        <div class={[
          "hidden gap-x-8 border-b border-grey-200 py-3 ps-4 pe-12 text-xs font-medium text-grey-700 lg:grid",
          columns_styles()
        ]}>
          <p>{gettext("Organization and owner")}</p>
          <p>{gettext("Steps")}</p>
          <p>{gettext("Billing")}</p>
          <p>{gettext("Last sign-in")}</p>
        </div>

        <div id="organizations-list" class="divide-y divide-grey-200">
          <div
            :for={row <- @rows}
            :key={row.org.id}
            id={"organization-#{row.org.id}"}
            class={[
              "relative grid grid-cols-2 items-start gap-x-8 gap-y-3 py-3 ps-4 pe-12 text-sm",
              columns_styles()
            ]}
          >
            <div class="col-span-2 flex min-w-0 items-start gap-3 lg:col-span-1">
              <SettlementComponents.org_logo logo={row.overview.logo} name={row.org.display_name} />
              <div class="min-w-0">
                <p class="flex flex-wrap items-baseline gap-x-2">
                  <.link
                    kind="unstyled"
                    navigate={Navigation.settlement_path(row.org.id, %{"miesiac" => @current_month})}
                    class="font-medium text-grey-900 hover:underline"
                  >{short_org_name(row.org.name)}</.link>
                  <span class="text-grey-600 tabular-nums">NIP {row.org.nip}</span>
                </p>
                <p class="truncate text-grey-700" title={owner_line(row.overview.owner)}>
                  {owner_name(row.overview.owner)}<span :if={row.overview.owner}> · <.link
                    kind="unstyled"
                    mailto={to_string(row.overview.owner.email)}
                    class="hover:text-grey-900 hover:underline"
                  >{row.overview.owner.email}</.link></span>
                </p>
              </div>
            </div>

            <div class="col-span-2 flex min-w-0 flex-col gap-1 lg:col-span-1">
              <.column_label>{gettext("Steps")}</.column_label>
              <SettlementComponents.steps_icons id={"steps-#{row.org.id}"} steps={row.steps} />
            </div>

            <div class="flex min-w-0 flex-col gap-1">
              <.column_label>{gettext("Billing")}</.column_label>
              <div>
                <p>
                  <span class="font-medium text-grey-900">{row.worksheet.selected_plan_label}</span>
                  <span class="text-grey-700 tabular-nums">
                    · {gettext("%{amount} / mo.", amount: row.worksheet.monthly_price_text)}
                  </span>
                </p>
                <p
                  :if={row.billing_note}
                  class={["tabular-nums", billing_note_styles(elem(row.billing_note, 0))]}
                >
                  {elem(row.billing_note, 1)}
                </p>
              </div>
            </div>

            <div class="flex min-w-0 flex-col gap-1">
              <.column_label>{gettext("Last sign-in")}</.column_label>
              <div>
                <%= if row.overview.last_sign_in do %>
                  <p class="text-grey-900 tabular-nums">
                    {format_datetime(row.overview.last_sign_in.last_signed_in_at)}
                  </p>
                  <p class="text-grey-700">
                    {days_ago(row.overview.last_sign_in.last_signed_in_at, @now)} · {sign_in_person(
                      row.overview
                    )}
                  </p>
                <% else %>
                  <p class="text-grey-700">{gettext("None recorded")}</p>
                <% end %>
              </div>
            </div>

            <.link
              kind="unstyled"
              navigate={Navigation.settlement_path(row.org.id, %{"miesiac" => @current_month})}
              class="absolute inset-e-3 inset-bs-3 flex size-6 items-center justify-center rounded-sm text-grey-500 transition-colors hover:bg-grey-100 hover:text-grey-900"
              aria-label={
                gettext("Open settlement for %{organization}",
                  organization: short_org_name(row.org.name)
                )
              }
            >
              <Lucideicons.chevron_right class="size-4" />
            </.link>
          </div>
        </div>
      </div>
    </div>
    """
  end

  slot :inner_block, required: true

  # The header row names the columns on wide screens; stacked rows name each section.
  defp column_label(assigns) do
    ~H"""
    <p class="text-xs font-medium text-grey-700 lg:hidden">{render_slot(@inner_block)}</p>
    """
  end

  # Every organization, not a page: the step, billing and sign-in filters need all
  # rows, and there are few enough customers to read them on each visit.
  defp list_organizations(current_user, search, plan_filter) do
    Core.list_organizations!(%{search: search, billing_plan: plan_filter},
      actor: current_user,
      load: [
        :in_welcome_period?,
        :welcome_period_ends_at,
        :plan_granted?,
        :synced_bank_institutions_count,
        :active_non_owner_users_count,
        :active_accountants_count,
        :active_projects_count
      ],
      query: [sort: [inserted_at: :desc, id: :desc]]
    )
  end

  defp build_row(org, overview, ksef_statuses, now) do
    worksheet = Worksheet.build(org)
    ksef_status = Map.get(ksef_statuses, org.id, :not_connected)

    row = %{
      org: org,
      worksheet: worksheet,
      overview: overview,
      steps: OrganizationOverview.steps(ksef_status, overview, now),
      billing_source: OrganizationOverview.billing_source(org),
      over_limit?: worksheet.over_limit?,
      last_sign_in_at: OrganizationOverview.last_sign_in_at(overview)
    }

    Map.put(row, :billing_note, billing_note(row))
  end

  defp matches_filters?(row, filters, now) do
    (not filters.only_over_limit? or row.over_limit?) and
      Enum.all?(filters.steps, fn {step, has?} -> row.steps[step] == :done == has? end) and
      matches_billing_stage?(row, filters.billing_stage) and
      matches_sign_in?(row.last_sign_in_at, filters.sign_in, now)
  end

  defp matches_billing_stage?(_row, nil), do: true
  defp matches_billing_stage?(row, :welcome_period), do: row.org.in_welcome_period?
  defp matches_billing_stage?(row, source), do: row.billing_source == source

  defp matches_sign_in?(_last_sign_in_at, nil, _now), do: true
  defp matches_sign_in?(nil, :older_or_never, _now), do: true
  defp matches_sign_in?(nil, _filter, _now), do: false
  defp matches_sign_in?(at, :last_7_days, now), do: DateTime.diff(now, at, :day) < 7
  defp matches_sign_in?(at, :last_30_days, now), do: DateTime.diff(now, at, :day) < 30
  defp matches_sign_in?(at, :older_or_never, now), do: DateTime.diff(now, at, :day) >= 30

  defp sort_rows(rows, :registration), do: rows

  # Organizations nobody signed in to go last.
  defp sort_rows(rows, :last_sign_in) do
    {signed_in, never} = Enum.split_with(rows, & &1.last_sign_in_at)
    Enum.sort_by(signed_in, & &1.last_sign_in_at, {:desc, DateTime}) ++ never
  end

  defp columns_styles do
    "lg:grid-cols-[minmax(0,1.5fr)_9rem_minmax(0,1.1fr)_minmax(0,0.9fr)]"
  end

  # The chip names what the list shows now, so its two active states cannot be confused.
  defp step_filter_label(step, nil), do: SettlementComponents.step_label(step)
  defp step_filter_label(:bank, true), do: gettext("With a bank")
  defp step_filter_label(:bank, false), do: gettext("Without a bank")
  defp step_filter_label(:ksef, true), do: gettext("With KSeF")
  defp step_filter_label(:ksef, false), do: gettext("Without KSeF")
  defp step_filter_label(:activity, true), do: gettext("With activity")
  defp step_filter_label(:activity, false), do: gettext("Without activity")

  defp billing_stage_filter_label(:welcome_period), do: gettext("Welcome period")
  defp billing_stage_filter_label(source), do: billing_source_label(source)

  defp billing_source_label(source), do: SettlementComponents.billing_source_label(source)

  # The one billing fact worth a second line, most pressing first; the detail page has
  # the rest.
  defp billing_note(%{over_limit?: true} = row) do
    {:alert, gettext("Over the limit, fits the %{plan} plan", plan: row.worksheet.fitting_plan_label)}
  end

  defp billing_note(%{org: %{plan_limit_decision_on: %Date{} = date}}) do
    {:alert, gettext("Must choose a plan from %{date}", date: format_date(date))}
  end

  defp billing_note(%{billing_source: source}) when source in [:stripe, :granted, :blocked] do
    {:muted, billing_source_label(source)}
  end

  defp billing_note(%{org: %{in_welcome_period?: true} = org}) do
    {:muted, gettext("Welcome period until %{date}", date: format_date(org.welcome_period_ends_at))}
  end

  defp billing_note(_row), do: nil

  defp billing_note_styles(:alert), do: "font-medium text-rust-700"
  defp billing_note_styles(:muted), do: "text-grey-700"

  defp sign_in_filter_label(:last_7_days), do: gettext("In the last 7 days")
  defp sign_in_filter_label(:last_30_days), do: gettext("In the last 30 days")
  defp sign_in_filter_label(:older_or_never), do: gettext("Over 30 days ago or never")

  defp sort_label(:registration), do: gettext("Newest registrations first")
  defp sort_label(:last_sign_in), do: gettext("Latest sign-ins first")

  defp owner_name(%{member: %{name: name}}) when is_binary(name) and name != "", do: name
  defp owner_name(_owner), do: gettext("Owner without a name")

  defp owner_line(nil), do: owner_name(nil)
  defp owner_line(owner), do: "#{owner_name(owner)} · #{owner.email}"

  defp sign_in_person(%{last_sign_in: %{id: id}, owner: %{id: id}}), do: gettext("owner")

  defp sign_in_person(%{last_sign_in: user}) do
    case user.member do
      %{name: name} when is_binary(name) and name != "" -> name
      _member -> user.email
    end
  end

  defp days_ago(datetime, now) do
    case DateTime.diff(now, datetime, :day) do
      0 -> gettext("today")
      days -> ngettext("%{count} day ago", "%{count} days ago", days)
    end
  end

  # sobelow_skip ["DOS.Regex"]
  # Patterns come from the @legal_form_abbreviations literals, not user input.
  defp short_org_name(name) do
    Enum.reduce(@legal_form_abbreviations, name, fn {full, short}, acc ->
      String.replace(acc, Regex.compile!(full, "iu"), short)
    end)
  end

  defp format_date(%Date{} = date), do: Calendar.strftime(date, "%d.%m.%Y")

  defp format_date(%DateTime{} = datetime), do: datetime |> DateTime.shift_zone!(@timezone) |> format_date_only()

  defp format_date_only(datetime), do: Calendar.strftime(datetime, "%d.%m.%Y")

  defp format_datetime(datetime) do
    datetime |> DateTime.shift_zone!(@timezone) |> Calendar.strftime("%d.%m.%Y, %H:%M")
  end
end
