defmodule FirmowidWeb.Admin.Views.Organizations do
  @moduledoc """
  Superuser billing organizations list with live usage preview.
  """

  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Billing.Month
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Billing.SnapshotCalculator
  alias Firmowid.Core
  alias Firmowid.Ksef
  alias FirmowidWeb.Admin.Components.SettlementComponents
  alias FirmowidWeb.Admin.Utilities.Navigation
  alias FirmowidWeb.Billing.Utilities.Worksheet

  @page_limit 25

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
    only_over_limit? = Navigation.parse_only_over_limit?(parsed)
    current_month = Month.current()

    page =
      list_organizations_page(socket.assigns.current_user,
        search: search,
        plan_filter: plan_filter
      )

    rows = build_rows(page.results, current_month, only_over_limit?, ksef_statuses(page.results))

    socket =
      socket
      |> assign(:params, parsed)
      |> assign(:search, search)
      |> assign(:plan_filter, plan_filter)
      |> assign(:only_over_limit?, only_over_limit?)
      |> assign(:current_month, current_month)
      |> assign(:form, to_form(%{"tylko_nadwyzki" => only_over_limit?}))
      |> assign(:rows, rows)
      |> assign(:keyset, next_keyset(page))
      |> assign(:more?, page.more?)

    {:noreply, socket}
  end

  @impl true
  def handle_event("search", %{"szukaj" => search}, socket) do
    params = Map.put(socket.assigns.params, "szukaj", String.trim(search))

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
      if socket.assigns.only_over_limit? do
        Map.delete(socket.assigns.params, "tylko_nadwyzki")
      else
        Map.put(socket.assigns.params, "tylko_nadwyzki", "1")
      end

    {:noreply, push_patch(socket, to: Navigation.settlements_path(params))}
  end

  def handle_event("show_more", _params, socket) do
    page =
      list_organizations_page(
        socket.assigns.current_user,
        search: socket.assigns.search,
        plan_filter: socket.assigns.plan_filter,
        keyset: socket.assigns.keyset
      )

    rows =
      build_rows(
        page.results,
        socket.assigns.current_month,
        socket.assigns.only_over_limit?,
        ksef_statuses(page.results)
      )

    {:noreply,
     socket
     |> assign(:rows, socket.assigns.rows ++ rows)
     |> assign(:keyset, next_keyset(page))
     |> assign(:more?, page.more?)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex w-full max-w-7xl flex-col gap-3 pb-4">
      <div class="sticky top-navbar z-10 flex flex-col gap-6 bg-grey-100 py-4">
        <div class="flex items-center justify-between gap-4">
          <form class="flex gap-4" phx-submit="search">
            <div class="flex h-11 w-90 items-center gap-2 rounded-lg border border-grey-200 bg-grey-100 p-1 focus-within:ring-2">
              <Lucideicons.search class="size-6 shrink-0 text-grey-500" />
              <.input
                type="text"
                name="szukaj"
                value={@search}
                placeholder={gettext("Search organizations")}
                phx-change="search"
                phx-debounce="300"
                input_class="h-full bg-transparent! border-none py-0 px-1 text-sm"
                class="w-full border-transparent focus:border-none focus:ring-0 focus:outline-hidden"
              />
            </div>
          </form>
        </div>

        <div class="flex flex-wrap items-center justify-between gap-4">
          <div class="flex flex-wrap items-center gap-6">
            <div class="flex items-center gap-3">
              <span class="text-sm font-normal text-grey-700/70">{gettext("Filters:")}</span>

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
          </div>
          <.switch
            class="ml-auto flex-row-reverse gap-4 select-none"
            label={gettext("Only over the limit")}
            field={@form[:tylko_nadwyzki]}
            phx-click="toggle_over_limit"
          />
        </div>
      </div>

      <%= if Enum.empty?(@rows) do %>
        <p class="text-sm/snug text-grey-700">
          <%= if @search != "" or not is_nil(@plan_filter) or @only_over_limit? do %>
            {gettext("No organizations found for the selected filters.")}
          <% else %>
            {gettext("No organizations to display.")}
          <% end %>
        </p>
      <% else %>
        <div class="hidden gap-x-6 px-4 text-sm/snug text-grey-700 lg:grid lg:grid-cols-[minmax(0,2fr)_minmax(0,1fr)_minmax(0,1fr)_minmax(0,1.4fr)_auto]">
          <p>{gettext("Organization")}</p>
          <p>{gettext("Plan")}</p>
          <p>{gettext("Since")}</p>
          <p>{gettext("Usage")}</p>
          <span />
        </div>

        <div id="organizations-list" class="grid gap-2">
          <div
            :for={row <- @rows}
            :key={row.org.id}
            class="grid items-center gap-x-6 gap-y-2 rounded-sm bg-white p-4 lg:grid-cols-[minmax(0,2fr)_minmax(0,1fr)_minmax(0,1fr)_minmax(0,1.4fr)_auto]"
          >
            <div class="min-w-0 space-y-1">
              <div class="flex flex-row flex-wrap items-center gap-2">
                <.link
                  kind="unstyled"
                  navigate={Navigation.settlement_path(row.org.id, %{"miesiac" => @current_month})}
                  class="text-base/snug font-medium hover:underline"
                >{short_org_name(row.org.name)}</.link>
                <SettlementComponents.billing_status_badge
                  :if={row.org.in_welcome_period?}
                  status={:welcome_period}
                />
                <.ksef_status_badge status={row.ksef_status} />
              </div>
              <p class="text-sm/snug text-grey-500">NIP: {row.org.nip}</p>
            </div>

            <div class="space-y-1 text-sm/snug">
              <p class="font-medium">{row.worksheet.selected_plan_label}</p>
              <p class="text-grey-700">
                {gettext("%{amount} / mo.", amount: row.worksheet.monthly_price_text)}
              </p>
            </div>

            <div class="space-y-1 text-sm/snug">
              <p>{format_date(row.started_on)}</p>
              <p class="text-grey-700">
                {ngettext("%{count} day", "%{count} days", row.age_days)}
              </p>
            </div>

            <div class="space-y-1 text-sm/snug">
              <div
                :for={usage <- row.worksheet.usage_rows}
                class="flex items-center justify-between gap-4"
              >
                <span class="text-grey-700">{usage.label}</span>
                <span class={usage_value_styles(usage)}>
                  {over_limit_prefix(usage)}{usage.total_text}
                </span>
              </div>
              <div class="flex items-center justify-between gap-4">
                <span class={fitting_plan_label_styles(row.worksheet)}>{gettext("Fits the plan")}</span>
                <span class={fitting_plan_name_styles(row.worksheet)}>
                  {row.worksheet.fitting_plan_label}
                </span>
              </div>
            </div>

            <.link
              kind="unstyled"
              navigate={Navigation.settlement_path(row.org.id, %{"miesiac" => @current_month})}
              class="justify-self-end text-grey-500 hover:text-grey-700"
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

        <.button
          :if={@more?}
          variant="ghost"
          size="small"
          phx-click="show_more"
          class="mt-4 w-full self-center"
        >
          {gettext("Show more")}
        </.button>
      <% end %>
    </div>
    """
  end

  defp list_organizations_page(current_user, opts) do
    search = Keyword.get(opts, :search, "")
    plan_filter = opts[:plan_filter]
    keyset = opts[:keyset]

    page_opts =
      Enum.reject([limit: @page_limit, after: keyset], fn {_key, val} -> is_nil(val) end)

    %{search: search, billing_plan: plan_filter}
    |> Core.query_to_list_organizations()
    |> Ash.Query.load([:in_welcome_period?])
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.read!(actor: current_user, page: page_opts)
  end

  defp filter_over_limit(rows, false), do: rows
  defp filter_over_limit(rows, true), do: Enum.filter(rows, & &1.over_limit?)

  defp build_rows(organizations, current_month, only_over_limit?, ksef_statuses) do
    organizations
    |> Enum.map(&build_row(&1, current_month, ksef_statuses))
    |> filter_over_limit(only_over_limit?)
  end

  defp build_row(org, current_month, ksef_statuses) do
    usage_source = SnapshotCalculator.build_snapshot_attrs!(org, current_month)
    worksheet = Worksheet.build(usage_source)
    started_on = DateTime.to_date(org.inserted_at)

    %{
      org: org,
      worksheet: worksheet,
      started_on: started_on,
      age_days: max(Date.diff(Date.utc_today(), started_on), 0),
      over_limit?: worksheet.over_limit?,
      ksef_status: Map.get(ksef_statuses, org.id, :not_connected)
    }
  end

  defp ksef_statuses(organizations), do: Ksef.connection_statuses(Enum.map(organizations, & &1.id))

  defp usage_value_styles(%{over_limit: over_limit}) when over_limit > 0, do: "font-medium text-rust-700"

  defp usage_value_styles(_usage), do: "font-medium"

  # Over the limit the whole line stands out; otherwise only the plan name does.
  defp fitting_plan_label_styles(%{over_limit?: true}), do: "font-medium text-rust-700"
  defp fitting_plan_label_styles(_worksheet), do: "text-grey-700"

  defp fitting_plan_name_styles(%{over_limit?: true}), do: "font-medium text-rust-700"
  defp fitting_plan_name_styles(_worksheet), do: "font-medium"

  defp over_limit_prefix(%{over_limit: over_limit}) when over_limit > 0, do: "(+#{over_limit}) "
  defp over_limit_prefix(_usage), do: ""

  # The connected and broken-off states call for attention; without a credential the
  # row keeps plain text, because that is the default state of new organizations.
  attr :status, :atom, required: true, values: [:connected, :connecting, :expired, :not_connected]

  def ksef_status_badge(assigns) do
    ~H"""
    <span class={ksef_status_badge_styles(@status)}>{ksef_status_badge_label(@status)}</span>
    """
  end

  # The exact msgids are the connections feature's own labels: one concept, one term.
  defp ksef_status_badge_label(:connected), do: gettext("Connected to KSeF")
  defp ksef_status_badge_label(:connecting), do: gettext("Connecting to KSeF")
  defp ksef_status_badge_label(:expired), do: gettext("The KSeF connection has expired")
  defp ksef_status_badge_label(:not_connected), do: gettext("No connection to KSeF")

  defp ksef_status_badge_styles(:connected) do
    "inline-flex items-center rounded-full bg-teal-100 px-3 py-1 text-sm/tight text-teal-700"
  end

  defp ksef_status_badge_styles(:connecting) do
    "inline-flex items-center rounded-full bg-grey-200 px-3 py-1 text-sm/tight text-grey-900"
  end

  defp ksef_status_badge_styles(:expired) do
    "inline-flex items-center rounded-full bg-rust-100 px-3 py-1 text-sm/tight text-rust-700"
  end

  defp ksef_status_badge_styles(:not_connected), do: "text-sm/snug text-grey-500"

  # sobelow_skip ["DOS.Regex"]
  # Patterns come from the @legal_form_abbreviations literals, not user input.
  defp short_org_name(name) do
    Enum.reduce(@legal_form_abbreviations, name, fn {full, short}, acc ->
      String.replace(acc, Regex.compile!(full, "iu"), short)
    end)
  end

  defp format_date(%Date{} = date), do: Calendar.strftime(date, "%d.%m.%Y")

  defp next_keyset(%{results: []}), do: nil

  defp next_keyset(%{results: results}) do
    results |> List.last() |> Map.get(:__metadata__) |> Map.get(:keyset)
  end
end
