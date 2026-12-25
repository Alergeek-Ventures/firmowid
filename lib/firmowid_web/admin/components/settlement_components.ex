defmodule FirmowidWeb.Admin.Components.SettlementComponents do
  @moduledoc """
  Presentational components for the admin settlement LiveView, and the step icons the
  organizations list shares with it.
  """

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.MonthPicker
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Billing.PlanCatalog
  alias FirmowidWeb.Admin.Utilities.Navigation
  alias FirmowidWeb.Admin.Utilities.OrganizationOverview
  alias FirmowidWeb.Billing.Utilities.Worksheet
  alias FirmowidWeb.Invoicing.Components.InvoicePage

  @timezone "Europe/Warsaw"

  @doc """
  Renders the organization's logo, or its initials when it has none, as a square like the
  organization switcher's. The original file loads through its presigned URL: the picture's
  small copies are served only within the signed-in organization.
  """
  attr :logo, :any, required: true, doc: "the logo blob with `:url` loaded, or nil"
  attr :name, :string, required: true
  attr :class, :any, default: "size-8 text-xs"

  def org_logo(assigns) do
    ~H"""
    <img
      :if={@logo}
      src={@logo.url}
      alt=""
      class={["shrink-0 rounded-sm bg-white object-contain", @class]}
    />
    <span
      :if={!@logo}
      aria-hidden="true"
      class={[
        "flex shrink-0 items-center justify-center rounded-sm bg-grey-200 leading-none font-semibold text-grey-700",
        @class
      ]}
    >
      {initials(@name)}
    </span>
    """
  end

  defp initials(name) do
    name
    |> String.split(~r/[\s\-–]+/u, trim: true)
    |> Enum.filter(&String.match?(&1, ~r/^\p{L}/u))
    |> Enum.take(2)
    |> Enum.map_join(&String.first/1)
    |> String.upcase()
  end

  @doc """
  Renders the page header like other record pages: the way back, the organization's short
  name, its NIP and steps, and signing in as the owner.
  """
  attr :selected_org, :map, required: true
  attr :steps, :list, required: true
  attr :logo, :any, required: true

  def page_header(assigns) do
    ~H"""
    <div class="relative">
      <%!-- On wide screens the way back sits in the page margin, so the header lines up
      with the panels below; on narrower ones it takes its own line above. --%>
      <.back
        navigate={Navigation.settlements_path()}
        icon_only
        class="mb-4 lg:absolute lg:top-4 lg:right-full lg:mr-1 lg:mb-0"
      />
      <div class="flex flex-wrap items-center gap-x-6 gap-y-4">
        <div class="flex min-w-0 flex-1 basis-72 items-center gap-4">
          <.org_logo logo={@logo} name={@selected_org.display_name} class="size-14 text-base" />
          <div class="min-w-0">
            <h1 class="text-2xl font-medium wrap-break-word text-grey-900">
              {@selected_org.display_name}
            </h1>
            <div class="mbs-2 flex flex-wrap items-center gap-x-4 gap-y-2 text-sm text-grey-700">
              <span class="tabular-nums">NIP {@selected_org.nip}</span>
              <.steps_icons id="organization-steps" steps={@steps} />
            </div>
          </div>
        </div>
        <%!-- A blocked owner (see the User `:access_block` calculation) cannot be signed in. --%>
        <.form
          :if={@selected_org.billing_plan != :no_plan}
          for={%{}}
          id="impersonation-form"
          action={Navigation.impersonation_path(@selected_org.id)}
          method="post"
        >
          <.button type="submit" variant="outline">{gettext("Sign in as owner")}</.button>
        </.form>
      </div>
    </div>
    """
  end

  @doc """
  Renders who the organization is and how far it got with Firmowid: the setup steps
  (first steps, KSeF, synced bank accounts) and how much it uses (invoices, users, the
  AI assistant). The progress describes today, whichever billing month is selected.
  """
  attr :selected_org, :map, required: true
  attr :progress, :map, required: true

  def organization_panel(assigns) do
    ~H"""
    <section
      id="organization-details"
      class="flex flex-col gap-6 rounded-lg bg-white p-6 shadow-card"
    >
      <dl class="grid gap-x-12 gap-y-5 sm:grid-cols-2">
        <.detail label={gettext("Company name")}>{@selected_org.name}</.detail>
        <.detail label={gettext("Registered")}>
          {format_local_datetime(@selected_org.inserted_at)}
        </.detail>
        <.detail label={gettext("Owner")}>{owner_display_name(@selected_org.owner)}</.detail>
        <.detail label={gettext("Owner email")}>
          <.link
            :if={@selected_org.owner.email}
            kind="unstyled"
            mailto={to_string(@selected_org.owner.email)}
            class="break-all hover:underline"
          >{@selected_org.owner.email}</.link>
        </.detail>
        <.detail label={gettext("E-mail for replies to invoices")}>
          <span class="break-all">{present_text(@selected_org.invoice_email)}</span>
        </.detail>
      </dl>

      <div id="organization-progress" class="border-bs border-grey-200 pbs-6">
        <h2 class="text-base font-medium text-grey-900">{gettext("Progress in Firmowid")}</h2>
        <div class="mbs-4 grid gap-x-12 gap-y-5 sm:grid-cols-2">
          <div>
            <h3 class="text-sm text-grey-600">{gettext("Setup")}</h3>
            <dl class="mbs-2 flex flex-col gap-2 text-sm">
              <.fact
                label={gettext("First steps")}
                tone={fact_tone(not is_nil(@selected_org.onboarding_completed_at))}
              >
                {first_steps_value(@selected_org.onboarding_completed_at)}
              </.fact>
              <.fact label={gettext("KSeF")} tone={ksef_tone(@progress.ksef_status)}>
                {ksef_status_label(@progress.ksef_status)}
              </.fact>
              <.fact
                label={gettext("Synced bank accounts")}
                tone={bank_tone(@progress.overview.bank.status)}
              >
                {bank_value(@progress.overview.bank)}
              </.fact>
            </dl>
          </div>

          <div>
            <h3 class="text-sm text-grey-600">{gettext("Usage")}</h3>
            <dl class="mbs-2 flex flex-col gap-2 text-sm">
              <.fact
                label={gettext("Sales invoices")}
                tone={fact_tone(@progress.overview.sales_invoices_count > 0)}
              >
                {@progress.overview.sales_invoices_count}
              </.fact>
              <.fact
                :if={@progress.overview.last_sales_invoice_at}
                label={gettext("Last sales invoice")}
                tone={:done}
              >
                {format_local_datetime(@progress.overview.last_sales_invoice_at)}
              </.fact>
              <.fact
                label={gettext("Cost invoices from KSeF")}
                tone={fact_tone(@progress.overview.ksef_cost_invoices_count > 0)}
              >
                {@progress.overview.ksef_cost_invoices_count}
              </.fact>
              <.fact
                label={gettext("Active users")}
                tone={fact_tone(@progress.overview.active_users_count > 1)}
              >
                {@progress.overview.active_users_count}
              </.fact>
              <.fact
                label={gettext("AI assistant connections")}
                tone={fact_tone(@progress.overview.assistant_connections_count > 0)}
              >
                {@progress.overview.assistant_connections_count}
              </.fact>
            </dl>
          </div>
        </div>
      </div>
    </section>
    """
  end

  @doc """
  Renders the organization's plan: changing it by hand and the way to its subscription
  in Stripe.
  """
  attr :selected_org, :map, required: true
  attr :pending_billing_plan, :string, required: true

  def plan_panel(assigns) do
    ~H"""
    <section id="plan" class="flex flex-col gap-4 rounded-lg bg-white p-6 shadow-card">
      <h2 class="text-base font-medium text-grey-900">{gettext("Plan")}</h2>
      <dl class="flex flex-col gap-2 text-sm">
        <div class="flex items-baseline justify-between gap-4">
          <dt class="text-grey-700">{gettext("Billing")}</dt>
          <dd class="text-right font-medium text-grey-900">
            {billing_source_label(OrganizationOverview.billing_source(@selected_org))}
          </dd>
        </div>
        <div :if={@selected_org.in_welcome_period?} class="flex items-baseline justify-between gap-4">
          <dt class="text-grey-700">{gettext("Welcome period")}</dt>
          <dd class="text-right font-medium text-grey-900 tabular-nums">
            {gettext("until %{date}", date: format_local_date(@selected_org.welcome_period_ends_at))}
          </dd>
        </div>
        <p :if={@selected_org.plan_limit_decision_on} class="text-rust-700 tabular-nums">
          {gettext("Must choose a plan from %{date}",
            date: Calendar.strftime(@selected_org.plan_limit_decision_on, "%d.%m.%Y")
          )}
        </p>
      </dl>
      <.form
        :let={plan_form}
        for={to_form(%{"billing_plan" => @pending_billing_plan}, as: "plan")}
        id="current-plan-form"
        phx-change="change-current-plan"
        phx-submit="save-current-plan"
        class="flex flex-col gap-3"
      >
        <.input
          field={plan_form[:billing_plan]}
          type="select"
          label={gettext("Current plan")}
          options={plan_options()}
        />
        <.button
          type="submit"
          variant="special"
          size="small"
          disabled={@pending_billing_plan == Atom.to_string(@selected_org.billing_plan)}
          class="self-start"
        >
          {gettext("Save plan")}
        </.button>
      </.form>

      <div class="flex flex-col gap-2 text-sm text-grey-700">
        <p>
          {gettext(
            "A plan change applies to the current and future months. The historical snapshot below stays unchanged."
          )}
        </p>
        <p>
          {gettext(
            "Trials, extensions and cancellations are made in Stripe; the plan follows the company's subscription there. A plan saved here cancels that subscription."
          )}
        </p>
      </div>

      <%!-- Neither the company that sells Firmowid nor a self-hosted one has a customer at Stripe. --%>
      <.button
        :if={Firmowid.Billing.can_buy_plan?(@selected_org)}
        id="open-stripe"
        type="button"
        variant="outline"
        size="small"
        phx-click="open-stripe"
        class="self-start"
      >
        {gettext("Open in Stripe")}
      </.button>
    </section>
    """
  end

  @doc "Where the organization's plan comes from (see `OrganizationOverview.billing_source/1`)."
  @spec billing_source_label(OrganizationOverview.billing_source()) :: String.t()
  def billing_source_label(:stripe), do: gettext("Paid through Stripe")
  def billing_source_label(:granted), do: gettext("Plan granted by hand")
  def billing_source_label(:free), do: gettext("Free plan")
  def billing_source_label(:blocked), do: gettext("Blocked, no plan")

  @doc "Name of a step every customer should have (see `OrganizationOverview.steps/3`)."
  @spec step_label(OrganizationOverview.step()) :: String.t()
  def step_label(:bank), do: gettext("Bank")
  def step_label(:ksef), do: gettext("KSeF")
  def step_label(:activity), do: gettext("Activity")

  @doc """
  Renders the organization's steps as one icon each, filled on its own, so a missing bank
  shows also for a company that signs in every day. The tiles have one width, so the same
  step lines up across a list; the tooltip says what the icon means.
  """
  attr :id, :string, required: true
  attr :steps, :list, required: true, doc: "from `OrganizationOverview.steps/3`"

  def steps_icons(assigns) do
    ~H"""
    <ul class="flex gap-1.5">
      <li :for={{step, status} <- @steps} class="flex">
        <.tooltip id={"#{@id}-#{step}"} text={step_status_text(step, status)}>
          <span class={[
            "flex h-7 w-11 items-center justify-center rounded-sm",
            step_tile_styles(status)
          ]}>
            <.step_icon step={step} status={status} />
            <span class="sr-only">{step_status_text(step, status)}</span>
          </span>
        </.tooltip>
      </li>
    </ul>
    """
  end

  attr :step, :atom, required: true
  attr :status, :atom, required: true

  defp step_icon(%{step: :bank} = assigns), do: ~H|<.figma_icon name="konta_bankowe" class="size-4 shrink-0" />|

  # The brand colours would make a missing KSeF look connected, so only a working one has them.
  defp step_icon(%{step: :ksef} = assigns) do
    ~H"""
    <span aria-hidden="true" class="text-xs">
      <InvoicePage.ksef_wordmark :if={@status == :done} />
      <span :if={@status != :done} class="font-bold">KSeF</span>
    </span>
    """
  end

  defp step_icon(%{step: :activity} = assigns), do: ~H|<Lucideicons.activity class="size-4 shrink-0" />|

  defp step_status_text(:bank, :done), do: gettext("Bank connected")
  defp step_status_text(:bank, :missing), do: gettext("No bank connected")
  defp step_status_text(:bank, :expired), do: gettext("The bank consent has expired")
  defp step_status_text(:bank, :disconnected), do: gettext("The bank is disconnected")
  defp step_status_text(:ksef, :done), do: ksef_status_label(:connected)
  defp step_status_text(:ksef, :missing), do: ksef_status_label(:not_connected)
  defp step_status_text(:ksef, :expired), do: ksef_status_label(:expired)
  defp step_status_text(:activity, :done), do: gettext("Active in the last 30 days")
  defp step_status_text(:activity, :missing), do: gettext("No activity in the last 30 days")

  # The rust and brick tints look alike, so the disconnected tile takes the solid brick.
  defp step_tile_styles(:done), do: "bg-moss-200 text-moss-700"
  defp step_tile_styles(:missing), do: "border border-dashed border-grey-300 text-grey-600"
  defp step_tile_styles(:expired), do: "bg-rust-200 text-rust-700"
  defp step_tile_styles(:disconnected), do: "bg-brick-600 text-white"

  attr :label, :string, required: true
  slot :inner_block, required: true

  # One fact about the organization: a quiet label above its value, as on record pages.
  defp detail(assigns) do
    ~H"""
    <div class="flex min-w-0 flex-col gap-1">
      <dt class="text-sm text-grey-700">{@label}</dt>
      <dd class="text-base text-grey-900">{render_slot(@inner_block)}</dd>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :tone, :atom, values: [:done, :pending, :expired, :disconnected], required: true
  slot :inner_block, required: true

  # One line of the progress: the label on the left, its value right-aligned. Steps not
  # taken yet are muted, so what the customer did stands out.
  defp fact(assigns) do
    ~H"""
    <div class="flex items-baseline justify-between gap-4">
      <dt class={["min-w-0", fact_label_styles(@tone)]}>{@label}</dt>
      <dd class={["shrink-0 text-right tabular-nums", fact_value_styles(@tone)]}>
        {render_slot(@inner_block)}
      </dd>
    </div>
    """
  end

  defp fact_tone(true), do: :done
  defp fact_tone(false), do: :pending

  defp bank_tone(:connected), do: :done
  defp bank_tone(:not_connected), do: :pending
  defp bank_tone(status), do: status

  defp ksef_tone(:connected), do: :done
  defp ksef_tone(:expired), do: :expired
  defp ksef_tone(_status), do: :pending

  defp fact_label_styles(:done), do: "text-grey-700"
  defp fact_label_styles(:pending), do: "text-grey-600"
  defp fact_label_styles(:expired), do: "text-rust-700"
  defp fact_label_styles(:disconnected), do: "text-brick-700"

  defp fact_value_styles(:done), do: "font-medium text-grey-900"
  defp fact_value_styles(:pending), do: "text-grey-600"
  defp fact_value_styles(:expired), do: "font-medium text-rust-700"
  defp fact_value_styles(:disconnected), do: "font-medium text-brick-700"

  defp first_steps_value(nil), do: gettext("Not yet")
  defp first_steps_value(completed_at), do: format_local_datetime(completed_at)

  defp bank_value(%{status: status}) when status in [:expired, :disconnected], do: step_status_text(:bank, status)

  defp bank_value(bank), do: bank.synced_accounts_count

  # The exact msgids are the connections feature's own labels: one concept, one term.
  defp ksef_status_label(:connected), do: gettext("Connected to KSeF")
  defp ksef_status_label(:connecting), do: gettext("Connecting to KSeF")
  defp ksef_status_label(:expired), do: gettext("The KSeF connection has expired")
  defp ksef_status_label(:not_connected), do: gettext("No connection to KSeF")

  @doc "Renders what happened in the organization recently and which paid features it uses."
  attr :activity, :map, required: true

  def activity_panel(assigns) do
    ~H"""
    <section class="flex flex-col gap-5 rounded-lg bg-white p-6 shadow-card">
      <div class="flex flex-col gap-1">
        <h2 class="text-base font-medium text-grey-900">
          {gettext("Organization activity")}
        </h2>
        <p class="text-sm text-grey-700">
          {gettext(
            "Recorded events in the organization, independent of the selected billing month. The numbers cover the last 30 days (rolling 720 hours). These are not sign-in dates."
          )}
        </p>
      </div>
      <.trace_table rows={activity_rows(@activity)} />
      <p class="text-sm text-grey-700 tabular-nums">
        {last_sign_in_text(@activity.last_sign_in)}
      </p>

      <div class="flex flex-col gap-1 border-bs border-grey-200 pbs-5">
        <h3 class="text-sm font-medium text-grey-900">{gettext("Paid features")}</h3>
        <p class="text-sm text-grey-700">
          {gettext(
            "Features the pricing page offers only in paid plans. Today every plan can use them."
          )}
        </p>
      </div>
      <.trace_table rows={paid_feature_rows(@activity)} />
    </section>
    """
  end

  @doc "Renders the register of Firmowid team members who entered the organization's account."
  attr :accesses, :list, required: true

  def support_access_panel(assigns) do
    ~H"""
    <section id="support-access" class="flex flex-col gap-4 rounded-lg bg-white p-6 shadow-card">
      <h2 class="text-base font-medium text-grey-900">
        {gettext("Firmowid team access to this organization")}
      </h2>
      <p :if={@accesses == []} class="text-sm text-grey-700">
        {gettext("No Firmowid team access to this organization has been recorded.")}
      </p>
      <div :if={@accesses != []} class="divide-y divide-grey-200 text-sm">
        <dl :for={access <- @accesses} class="flex flex-col gap-1 py-3 first:pbs-0 last:pbe-0">
          <div class="break-all">
            <dt class="sr-only">{pgettext("support access", "Who")}</dt>
            <dd class="font-medium text-grey-900">{access.team_member_email}</dd>
          </div>
          <div class="break-all text-grey-700">
            <dt class="inline">{pgettext("support access", "As")}:</dt>
            <dd class="inline">{access.owner_email}</dd>
          </div>
          <div class="text-grey-700 tabular-nums">
            <dt class="inline">{pgettext("support access", "Started")}:</dt>
            <dd class="inline">{format_activity_datetime(access.started_at)}</dd>
          </div>
          <div class="text-grey-700 tabular-nums">
            <dt class="inline">{pgettext("support access", "Ended")}:</dt>
            <dd :if={access.ended_at} class="inline">{format_activity_datetime(access.ended_at)}</dd>
            <dd :if={!access.ended_at} class="inline">
              {gettext("Not recorded, %{datetime} at the latest",
                datetime: format_activity_datetime(access.expires_at)
              )}
            </dd>
          </div>
        </dl>
      </div>
    </section>
    """
  end

  attr :rows, :list, required: true

  defp trace_table(assigns) do
    ~H"""
    <table class="w-full text-sm">
      <thead>
        <tr class="text-xs text-grey-600">
          <th scope="col" class="pbe-2 text-start font-normal"></th>
          <th scope="col" class="ps-3 pbe-2 text-end font-normal">
            {pgettext("activity column", "Last")}
          </th>
          <th scope="col" class="ps-3 pbe-2 text-end font-normal sm:whitespace-nowrap">
            {pgettext("activity column", "Last 30 days")}
          </th>
        </tr>
      </thead>
      <tbody class="divide-y divide-grey-200 border-bs border-grey-200">
        <tr :for={{label, trace} <- @rows}>
          <th scope="row" class="py-2 text-start font-normal text-grey-900">{label}</th>
          <td class="py-2 ps-3 text-end whitespace-nowrap text-grey-700 tabular-nums">
            {format_activity_datetime(trace.last_at)}
          </td>
          <td class="py-2 ps-3 text-end font-medium text-grey-900 tabular-nums">
            {trace.count_30_days}
          </td>
        </tr>
      </tbody>
    </table>
    """
  end

  defp activity_rows(activity) do
    [
      {gettext("Sales invoice created"), activity.sales},
      {gettext("Manual cost invoice import (without KSeF)"), activity.costs},
      {gettext("Working time session started"), activity.sessions}
    ]
  end

  defp paid_feature_rows(activity) do
    [
      {gettext("Leave requests"), activity.leave_requests},
      {gettext("Business trips"), activity.delegations},
      {gettext("Employment contracts"), activity.employment_contracts},
      {gettext("AI assistant connections (ChatGPT, MCP)"), activity.assistant_connections}
    ]
  end

  defp last_sign_in_text(nil), do: gettext("Last sign-in: none recorded.")

  defp last_sign_in_text(user) do
    gettext("Last sign-in: %{datetime} · %{user}",
      datetime: format_activity_datetime(user.last_signed_in_at),
      user: owner_display_name(user)
    )
  end

  defp format_activity_datetime(nil), do: gettext("none")
  defp format_activity_datetime(datetime), do: format_local_datetime(datetime)

  @doc """
  Renders the permanent deletion of the organization at the end of the page, quiet until
  it is opened, then with the typed-name confirmation.
  """
  attr :selected_org, :map, required: true
  attr :delete_org_id, :string, default: nil

  def deletion_panel(assigns) do
    ~H"""
    <section
      id="organization-deletion"
      class="flex flex-col gap-4 border-bs border-grey-200 pbs-6"
    >
      <div class="flex flex-wrap items-start justify-between gap-4">
        <div class="flex max-w-3xl flex-col gap-1">
          <h2 class="text-base font-medium text-grey-900">
            {gettext("Organization deletion")}
          </h2>
          <p class="text-sm text-grey-700">
            {gettext(
              "Deleting the organization and its data from the database is permanent. User accounts are kept and detached from the organization. Data in external services is cleaned up immediately; if that fails, it may require manual intervention, and full data deletion happens within 30 days."
            )}
          </p>
        </div>
        <.button
          :if={@delete_org_id != @selected_org.id}
          type="button"
          variant="destructive"
          size="small"
          phx-click="open-delete-organization"
        >
          {gettext("Delete organization")}
        </.button>
      </div>

      <.form
        :let={form}
        :if={@delete_org_id == @selected_org.id}
        for={to_form(%{}, as: :deletion)}
        id="organization-deletion-form"
        phx-submit="delete-organization"
        class="flex max-w-xl flex-col gap-4"
      >
        <.input
          field={form[:name]}
          type="text"
          label={gettext("Type the exact organization name: %{name}", name: @selected_org.name)}
          autocomplete="off"
          required
        />
        <.input
          field={form[:testowa_lub_porzucona]}
          type="checkbox"
          label={gettext("I confirm that the organization is a test or abandoned one")}
        />
        <div class="flex flex-wrap gap-3">
          <.button type="submit" variant="destructive" size="small">
            {gettext("Delete organization permanently")}
          </.button>
          <.button
            type="button"
            variant="outline"
            size="small"
            phx-click="cancel-delete-organization"
          >
            {gettext("Cancel")}
          </.button>
        </div>
      </.form>
    </section>
    """
  end

  @doc """
  Renders the billing worksheet of the selected month: its plan, the plan that fits the
  usage and the usage counters, with the month picker and whether the month is a live
  preview or a recorded snapshot.
  """
  attr :selected_month, :any, required: true
  attr :active_months, :list, required: true
  attr :status, :map, required: true
  attr :worksheet, :map, required: true

  def worksheet_panel(assigns) do
    ~H"""
    <section class="flex flex-col gap-6 rounded-lg bg-white p-6 shadow-card">
      <div class="flex flex-wrap items-start justify-between gap-4">
        <div class="flex min-w-0 flex-1 basis-72 flex-col gap-1">
          <div class="flex flex-wrap items-center gap-3">
            <h2 class="text-base font-medium text-grey-900">
              {gettext("Settlement worksheet")}
            </h2>
            <.badge>{status_chip_label(@status)}</.badge>
          </div>
          <p class="text-sm text-grey-700">
            {status_description(@status)}
            <span :if={@status.kind == :snapshot} class="tabular-nums">
              {gettext("Frozen %{date}", date: format_local_datetime(@status.frozen_at))}
            </span>
          </p>
        </div>
        <.month_picker
          id="month"
          size="small"
          show_on_mobile
          selected_date={@selected_month}
          active_months={@active_months}
        />
      </div>

      <div class="grid gap-10 xl:grid-cols-[minmax(0,0.95fr)_minmax(0,1.05fr)]">
        <div class="flex flex-col gap-6">
          <div class="flex flex-col gap-2">
            <h3 class="text-sm font-medium text-grey-900">{gettext("Plan")}</h3>
            <dl class="divide-y divide-grey-200 text-sm">
              <div class="flex items-center justify-between gap-4 py-2">
                <dt class="text-grey-700">{gettext("Plan for the selected month")}</dt>
                <dd class="font-medium text-grey-900">{@worksheet.selected_plan_label}</dd>
              </div>
              <div class="flex items-center justify-between gap-4 py-2">
                <dt class="text-grey-700">{gettext("Monthly fee (net)")}</dt>
                <dd class="font-medium text-grey-900 tabular-nums">
                  {@worksheet.monthly_price_text}
                </dd>
              </div>
            </dl>
          </div>

          <div class="flex flex-col gap-2">
            <h3 class="text-sm font-medium text-grey-900">
              {gettext("Plan that fits the usage")}
            </h3>
            <div class="flex items-center justify-between gap-4 py-2 text-sm">
              <span class={fitting_plan_styles(@worksheet)}>{@worksheet.fitting_plan_label}</span>
              <span class="font-medium text-grey-900 tabular-nums">
                {@worksheet.fitting_plan_price_text}
              </span>
            </div>
            <p :if={@worksheet.over_limit?} class="text-sm text-grey-700">
              {gettext("The usage is above the limits of the assigned plan.")}
            </p>
          </div>
        </div>

        <div class="flex flex-col gap-2">
          <h3 class="text-sm font-medium text-grey-900">{gettext("Usage counters")}</h3>
          <div class="divide-y divide-grey-200 rounded-sm bg-grey-50 px-4">
            <div :for={row <- @worksheet.usage_rows} class="flex flex-col gap-2 py-3">
              <div class="flex items-start justify-between gap-4 text-sm">
                <div class="min-w-0">
                  <p class="text-grey-900">{row.label}</p>
                  <p class="text-grey-700">{row.context}</p>
                </div>

                <div class="shrink-0 text-right tabular-nums">
                  <p class="font-medium text-grey-900">{row.total_text}</p>
                  <p :if={row.over_limit > 0} class="text-rust-700">
                    {gettext("+%{count} over the limit", count: row.over_limit)}
                  </p>
                </div>
              </div>

              <div :if={row.bar_width} class="h-1.5 overflow-clip rounded-full bg-grey-200">
                <div class={counter_bar_fill_styles(row)} style={"width: #{row.bar_width}%"}></div>
              </div>

              <div class="flex items-center justify-between gap-4 text-xs text-grey-700">
                <span>{gettext("Included in the price: %{units}", units: row.limit_text)}</span>
                <span :if={row.usage_text}>{row.usage_text}</span>
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>
    """
  end

  @doc "Renders the message shown when there is no organization to settle."
  def empty_state(assigns) do
    ~H"""
    <section class="rounded-lg bg-white p-6 text-sm text-grey-700 shadow-card">
      {gettext("No organizations to settle.")}
    </section>
    """
  end

  defp plan_options do
    Enum.map(PlanCatalog.plans(), fn plan ->
      {Worksheet.plan_label(plan), Atom.to_string(plan)}
    end)
  end

  defp status_chip_label(%{kind: :live_preview}), do: gettext("Live")
  defp status_chip_label(%{kind: :snapshot}), do: gettext("Historical snapshot")

  defp status_description(%{kind: :live_preview}) do
    gettext(
      "This is an indicative preview of the current month. The final settlement is based solely on the recorded snapshot."
    )
  end

  defp status_description(%{kind: :snapshot}), do: gettext("The data comes from the recorded snapshot.")

  defp fitting_plan_styles(%{over_limit?: true}), do: "font-medium text-rust-700"
  defp fitting_plan_styles(_worksheet), do: "font-medium text-grey-900"

  defp counter_bar_fill_styles(%{over_limit: over_limit}) when over_limit > 0, do: "h-full rounded-full bg-rust-500"

  defp counter_bar_fill_styles(_row), do: "h-full rounded-full bg-teal-700"

  defp format_local_date(datetime) do
    datetime |> DateTime.shift_zone!(@timezone) |> Calendar.strftime("%d.%m.%Y")
  end

  defp format_local_datetime(datetime) do
    datetime |> DateTime.shift_zone!(@timezone) |> Calendar.strftime("%d.%m.%Y, %H:%M")
  end

  defp owner_display_name(%{member: %{name: name}}) when is_binary(name) and name != "", do: name
  defp owner_display_name(%{email: email}), do: present_text(email)
  defp owner_display_name(_owner), do: "—"

  defp present_text(nil), do: "—"

  defp present_text(value) do
    case value |> to_string() |> String.trim() do
      "" -> "—"
      text -> text
    end
  end
end
