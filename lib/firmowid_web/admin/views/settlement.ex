defmodule FirmowidWeb.Admin.Views.Settlement do
  @moduledoc """
  Superuser billing worksheet for one organization and one month.
  """

  use FirmowidWeb, :live_view

  alias Firmowid.Billing
  alias Firmowid.Billing.Month
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Billing.SnapshotCalculator
  alias Firmowid.Core
  alias Firmowid.Core.Organization
  alias Firmowid.Core.SupportAccess
  alias Firmowid.Ksef
  alias FirmowidWeb.Admin.Components.SettlementComponents
  alias FirmowidWeb.Admin.Utilities.Navigation
  alias FirmowidWeb.Admin.Utilities.OrganizationActivity
  alias FirmowidWeb.Admin.Utilities.OrganizationOverview
  alias FirmowidWeb.Billing.Utilities.MonthContext

  # The plan panel shows where the plan comes from and the welcome period.
  @organization_load [
    :in_welcome_period?,
    :welcome_period_ends_at,
    :plan_granted?,
    owner: :member
  ]

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Settlement"))
     |> assign(:selected_org, nil)
     |> assign(:delete_org_id, nil)
     |> assign(:activity, nil)
     |> assign(:progress, nil)
     |> assign(:support_accesses, [])
     |> assign(:selected_month, nil)
     |> assign(:available_months, [])
     |> assign(:worksheet, nil)
     |> assign(:status, nil)
     |> assign(:pending_billing_plan, nil)}
  end

  @impl true
  def handle_params(%{"org_id" => org_id} = params, _uri, socket) do
    case Core.get_organization(org_id,
           actor: socket.assigns.current_user,
           tenant: org_id,
           load: @organization_load
         ) do
      {:ok, selected_org} ->
        case load_page(socket, selected_org, params) do
          {:patch, to} ->
            {:noreply, push_patch(socket, to: to)}

          {:ok, socket} ->
            {:noreply, socket}
        end

      {:error, _} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Organization not found."))
         |> push_navigate(to: Navigation.settlements_path())}
    end
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, push_navigate(socket, to: Navigation.settlements_path())}
  end

  @impl true
  def handle_event("change-month", %{"month" => month}, socket) do
    {:noreply,
     socket
     |> assign(:delete_org_id, nil)
     |> push_patch(
       to:
         Navigation.settlement_path(
           socket.assigns.selected_org.id,
           %{"miesiac" => parse_month(month) || Month.current()}
         )
     )}
  end

  def handle_event("change-current-plan", %{"plan" => %{"billing_plan" => billing_plan}}, socket) do
    {:noreply, assign(socket, :pending_billing_plan, billing_plan)}
  end

  def handle_event("open-delete-organization", _params, socket) do
    {:noreply, assign(socket, :delete_org_id, socket.assigns.selected_org.id)}
  end

  def handle_event("cancel-delete-organization", _params, socket) do
    {:noreply, assign(socket, :delete_org_id, nil)}
  end

  def handle_event("delete-organization", %{"deletion" => confirmation}, socket) do
    user = socket.assigns.current_user

    # `RequireSuperuser` re-read the user before this event; the organization is
    # re-read so the typed name is compared with the current one.
    with %Organization{id: id} <- socket.assigns.selected_org,
         ^id <- socket.assigns.delete_org_id,
         true <- confirmation["name"] == socket.assigns.selected_org.name,
         "true" <- confirmation["testowa_lub_porzucona"],
         {:ok, %Organization{name: name} = organization} <- Core.get_organization(id, actor: user),
         true <- confirmation["name"] == name,
         :ok <- Core.destroy_organization(organization, actor: user) do
      LiveToast.send_toast(
        :success,
        gettext("The organization was deleted from the database. Deleting external data may require manual verification.")
      )

      {:noreply,
       socket
       |> assign(:delete_org_id, nil)
       |> push_navigate(to: Navigation.settlements_path())}
    else
      {:error, _error} ->
        LiveToast.send_toast(
          :error,
          gettext("Could not delete the organization from the database. Try again.")
        )

        {:noreply, socket}

      _ ->
        LiveToast.send_toast(
          :error,
          gettext("Confirm the organization name and check that it is a test or abandoned one.")
        )

        {:noreply, socket}
    end
  end

  def handle_event("delete-organization", _params, socket) do
    LiveToast.send_toast(
      :error,
      gettext("Confirm the organization name and check that it is a test or abandoned one.")
    )

    {:noreply, socket}
  end

  # Trials, extensions and cancellations are made on the customer's page in the Stripe Dashboard.
  def handle_event("open-stripe", _params, socket) do
    url =
      Billing.open_subscription_dashboard!(
        actor: socket.assigns.current_user,
        tenant: socket.assigns.selected_org.id
      )

    {:noreply, redirect(socket, external: url)}
  end

  def handle_event("save-current-plan", %{"plan" => %{"billing_plan" => billing_plan}}, socket) do
    with {:ok, plan} <- cast_plan(billing_plan),
         %Organization{} = selected_org <- socket.assigns.selected_org,
         {:ok, _updated} <-
           Core.update_organization_billing_plan(
             selected_org,
             %{billing_plan: plan},
             actor: socket.assigns.current_user
           ) do
      LiveToast.send_toast(:success, gettext("The organization plan was saved."))

      reloaded_org =
        Core.get_organization!(selected_org.id,
          actor: socket.assigns.current_user,
          tenant: selected_org.id,
          load: @organization_load
        )

      {:ok, reloaded_socket} =
        load_page(socket, reloaded_org, %{
          "miesiac" => Date.to_iso8601(socket.assigns.selected_month)
        })

      {:noreply, reloaded_socket}
    else
      :error ->
        LiveToast.send_toast(:error, gettext("Invalid plan."))
        {:noreply, socket}

      {:error, %Ash.Error.Invalid{errors: errors}} ->
        message =
          Enum.map_join(errors, ", ", fn error ->
            translate_error({Map.get(error, :message) || Exception.message(error), error.vars})
          end)

        LiveToast.send_toast(:error, message)
        {:noreply, socket}

      {:error, error} ->
        LiveToast.send_toast(:error, Exception.message(error))
        {:noreply, socket}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex w-full max-w-7xl flex-col gap-6 py-6">
      <%= if @selected_org do %>
        <SettlementComponents.page_header
          selected_org={@selected_org}
          stage={@progress.stage}
          logo={@progress.overview.logo}
        />

        <div class="grid grid-cols-1 items-start gap-6 lg:grid-cols-[minmax(0,1fr)_minmax(0,22rem)]">
          <SettlementComponents.organization_panel selected_org={@selected_org} progress={@progress} />
          <SettlementComponents.plan_panel
            selected_org={@selected_org}
            pending_billing_plan={@pending_billing_plan}
          />
        </div>

        <SettlementComponents.worksheet_panel
          selected_month={@selected_month}
          active_months={@available_months}
          status={@status}
          worksheet={@worksheet}
        />

        <div class="grid grid-cols-1 items-start gap-6 lg:grid-cols-[minmax(0,1fr)_minmax(0,22rem)]">
          <SettlementComponents.activity_panel activity={@activity} />
          <SettlementComponents.support_access_panel accesses={@support_accesses} />
        </div>

        <SettlementComponents.deletion_panel
          selected_org={@selected_org}
          delete_org_id={@delete_org_id}
        />
      <% else %>
        <SettlementComponents.empty_state />
      <% end %>
    </div>
    """
  end

  defp load_page(socket, selected_org, params) do
    current_month = Month.current()

    snapshots = MonthContext.list_snapshots(selected_org.id, socket.assigns.current_user)
    available_months = available_months(snapshots, current_month)
    selected_month = resolve_selected_month(params["miesiac"], available_months, current_month)

    canonical_path = Navigation.settlement_path(selected_org.id, %{"miesiac" => selected_month})

    if params["miesiac"] == Date.to_iso8601(selected_month) do
      billing_context =
        MonthContext.load(selected_org, selected_month, socket.assigns.current_user,
          current_month: current_month,
          snapshots: snapshots
        )

      {:ok,
       socket
       |> assign(:selected_org, selected_org)
       |> assign(:delete_org_id, nil)
       |> assign(
         :activity,
         OrganizationActivity.load!(selected_org.id, socket.assigns.current_user)
       )
       |> assign(
         :progress,
         load_progress(selected_org, billing_context, current_month, socket.assigns.current_user)
       )
       |> assign(
         :support_accesses,
         SupportAccess.list_register(selected_org.id, socket.assigns.current_user)
       )
       |> assign(:selected_month, billing_context.selected_month)
       |> assign(:available_months, available_months)
       |> assign(:worksheet, billing_context.worksheet)
       |> assign(:status, billing_context.status)
       |> assign(:pending_billing_plan, Atom.to_string(selected_org.billing_plan))}
    else
      {:patch, canonical_path}
    end
  end

  # The progress describes today, whichever month the worksheet shows.
  defp load_progress(organization, billing_context, current_month, actor) do
    overview = OrganizationOverview.load!(organization, actor)

    ksef_status =
      Map.get(Ksef.connection_statuses([organization.id]), organization.id, :not_connected)

    bank_accounts_count =
      current_bank_accounts_count(organization, billing_context, current_month)

    %{
      overview: overview,
      ksef_status: ksef_status,
      bank_accounts_count: bank_accounts_count,
      stage:
        OrganizationOverview.stage(
          organization,
          ksef_status,
          bank_accounts_count,
          overview,
          DateTime.utc_now()
        )
    }
  end

  # The live preview already counted the current month; a historical snapshot did not.
  defp current_bank_accounts_count(_organization, %{status: %{kind: :live_preview}} = context, _current_month),
    do: context.usage_source.synced_bank_accounts_count

  defp current_bank_accounts_count(organization, _context, current_month),
    do: SnapshotCalculator.build_snapshot_attrs!(organization, current_month).synced_bank_accounts_count

  defp available_months(snapshots, current_month) do
    snapshots
    |> Enum.map(& &1.month)
    |> Kernel.++([current_month])
    |> Enum.uniq()
    |> Enum.sort(&Date.after?(&1, &2))
  end

  defp resolve_selected_month(month_param, available_months, current_month) do
    parsed_month = parse_month(month_param) || current_month

    if Enum.any?(available_months, &(Date.compare(&1, parsed_month) == :eq)) do
      parsed_month
    else
      current_month
    end
  end

  defp parse_month(month) when is_binary(month) do
    case Date.from_iso8601(month) do
      {:ok, parsed_month} -> Date.beginning_of_month(parsed_month)
      _ -> nil
    end
  end

  # Absent, or not a single value (`?miesiac[]=`).
  defp parse_month(_month), do: nil

  defp cast_plan(plan_param) when is_binary(plan_param) do
    case Enum.find(PlanCatalog.plans(), &(Atom.to_string(&1) == plan_param)) do
      nil -> :error
      plan -> {:ok, plan}
    end
  end

  defp cast_plan(_plan), do: :error
end
