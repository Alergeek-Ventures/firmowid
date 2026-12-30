defmodule FirmowidWeb.Management.Views.Employee do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Management.Components.Card
  import FirmowidWeb.Management.Components.Tab
  import Phoenix.Component, except: [link: 1]

  alias Ash.Notifier.Notification
  alias Firmowid.Blobs.Blob
  alias Firmowid.Core
  alias Firmowid.Delegations
  alias Firmowid.Payroll
  alias Firmowid.TimeFormatter
  alias Firmowid.Timetracker
  alias FirmowidUI.Components.Inputs
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Documents.Components.DocumentsSection, as: DocumentsTab
  alias FirmowidWeb.Infrastructure.Components.BlobProcessingToasts
  alias FirmowidWeb.Management.Components.EmployeePayoutDetails
  alias FirmowidWeb.Management.Components.LeavesTab
  alias FirmowidWeb.Management.Components.ProfileTab
  alias FirmowidWeb.Management.Components.ProjectsTab
  alias FirmowidWeb.Management.Utilities.Navigation
  alias Phoenix.Socket.Broadcast

  on_mount {FirmowidWeb.Infrastructure.Hooks.RequireAdmin, :default}

  @member_load [
    :display_name,
    :projects,
    :shared_birthday,
    :user,
    delegations: [:cancellable?],
    avatar_blob: [:url]
  ]

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    organization_id = user.member.organization_id

    if connected?(socket) do
      # Ash PubSub — blobs
      Endpoint.subscribe("blob:created:#{organization_id}")
      Endpoint.subscribe("blob:updated:#{organization_id}")
      Endpoint.subscribe("blob:destroyed:#{organization_id}")
    end

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"id" => id} = params, _uri, socket) do
    scope = socket.assigns.ash_scope
    params = Navigation.employee_params(params)

    selected_date = Navigation.parse_month(params)

    member = Core.get_member!(id, scope: scope, load: @member_load, not_found_error?: false)

    socket =
      cond do
        member ->
          active_months = Timetracker.months_with_sessions(%{member_id: member.id}, scope)
          {:ok, current_contract} = Payroll.load_current_contract(member.id, scope: scope)

          socket
          |> assign(:member, member)
          |> assign(:active_months, active_months)
          |> assign(:current_contract, current_contract)
          |> assign(:projects_filter_date, selected_date)
          # A month asked for in the address stays in it from tab to tab.
          |> assign(:tab_params, Map.take(params, ["miesiac"]))
          |> assign(:projects_view, Navigation.parse_employee_projects_view(params["widok"]))
          |> assign(:page_title, member.display_name || gettext("Employee"))

        user =
            Core.get_org_user!(%{id: id}, scope: scope, load: [:member], not_found_error?: false) ->
          # Links sent before the screens moved to membership ids still carry the account id.
          push_patch(socket,
            to: Navigation.employee_action_path(socket.assigns.live_action, user.member.id, params)
          )

        true ->
          push_navigate(socket,
            to: Navigation.employees_path(:index, %{miesiac: Navigation.current_month()})
          )
      end

    {:noreply, socket}
  end

  defp employee_tabs(member) do
    [
      %{action: :projects, label: gettext("Projects and timesheet")},
      %{action: :profile, label: gettext("Employee profile")},
      %{action: :documents, label: pgettext("employee tab", "Documents")},
      %{action: :leaves, label: pgettext("employee tab", "Leave")}
    ] ++
      if member.delegations == [],
        do: [],
        else: [%{action: :delegations, label: gettext("Business trips")}]
  end

  # These tabs scroll inside a page of a bounded height; the others scroll with the page.
  defp inner_scroll?(action), do: action in [:projects, :documents, :leaves]

  def format_shared_birthday(%{day: day, month: month, year: year}) do
    {:ok, date} = Date.new(year, month, day)
    TimeFormatter.format_date(date, "d MMMM yyyy")
  end

  def format_shared_birthday(%{day: day, month: month}) do
    # A leap year, so that 29 February exists; the year is not shown.
    date = Date.new!(2000, month, day)
    TimeFormatter.format_date(date, "d MMMM")
  end

  def format_shared_birthday(_), do: nil

  @impl true
  def handle_event("change-month", %{"month" => month}, socket) do
    %{member: member, projects_view: view, live_action: action} = socket.assigns
    widok = if action == :projects, do: Navigation.encode_employee_projects_view(view)
    params = %{miesiac: month, widok: widok}

    {:noreply, push_patch(socket, to: Navigation.employee_action_path(action, member.id, params))}
  end

  def handle_event("change-year", %{"year" => year}, socket) do
    send_update(LeavesTab, id: "leaves-tab", year: String.to_integer(year))
    {:noreply, socket}
  end

  def handle_event("archive_employee", _params, socket) do
    case Core.archive_member(socket.assigns.member, scope: socket.assigns.ash_scope) do
      {:ok, member} ->
        {:noreply, assign_reloaded_employee(socket, member)}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, humanize_ash_error(error))}
    end
  end

  def handle_event("unarchive_employee", _params, socket) do
    case Core.unarchive_member(socket.assigns.member, scope: socket.assigns.ash_scope) do
      {:ok, member} ->
        {:noreply, assign_reloaded_employee(socket, member)}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, humanize_ash_error(error))}
    end
  end

  def handle_event("cancel_delegation", %{"id" => id}, socket) do
    case Delegations.cancel_delegation(id, scope: socket.assigns.ash_scope) do
      {:ok, _delegation} ->
        {:noreply,
         socket
         |> assign_reloaded_employee()
         |> LiveToast.put_toast(:success, gettext("The business trip has been cancelled."))}

      {:error, _error} ->
        {:noreply,
         socket
         |> assign_reloaded_employee()
         |> LiveToast.put_toast(:error, gettext("Could not cancel the business trip."))}
    end
  end

  def handle_event("delete_delegation", %{"id" => id}, socket) do
    case Delegations.destroy_delegation(id, scope: socket.assigns.ash_scope) do
      :ok ->
        socket = assign_reloaded_employee(socket)

        # The tab disappears with the employee's last trip, so show the profile instead.
        socket =
          if socket.assigns.member.delegations == [],
            do: push_patch(socket, to: Navigation.employee_path(socket.assigns.member.id)),
            else: socket

        {:noreply, LiveToast.put_toast(socket, :success, gettext("The business trip has been deleted."))}

      {:error, _error} ->
        {:noreply,
         socket
         |> assign_reloaded_employee()
         |> LiveToast.put_toast(:error, gettext("Could not delete the business trip."))}
    end
  end

  def handle_event("copy-bank-account-number", %{"number" => number}, socket) do
    {:noreply,
     socket
     |> push_event("copy-to-clipboard", %{text: number})
     |> LiveToast.put_toast(:success, gettext("Bank account number copied."))}
  end

  def handle_event("copy-email", %{"email" => email}, socket) do
    {:noreply,
     socket
     |> push_event("copy-to-clipboard", %{text: email})
     |> LiveToast.put_toast(:success, gettext("Email address copied."))}
  end

  defp assign_reloaded_employee(socket, member \\ nil) do
    member_id = (member || socket.assigns.member).id
    member = Core.get_member!(member_id, scope: socket.assigns.ash_scope, load: @member_load)

    socket
    |> assign(:member, member)
    |> assign(:page_title, member.display_name || gettext("Employee"))
  end

  defp humanize_ash_error(%Ash.Error.Invalid{errors: [%{message: message} = error | _]}) when is_binary(message),
    do: Inputs.translate_error({message, Map.get(error, :vars, [])})

  defp humanize_ash_error(error), do: Exception.message(error)

  # Blob created — file is being processed, refresh list
  @impl true
  def handle_info(
        %Broadcast{
          payload: %Notification{
            resource: Blob,
            action: %{type: :create},
            data: %{processing_target: :employment_contract}
          }
        },
        socket
      ) do
    send_update(DocumentsTab,
      id: "documents-tab",
      refetch: true
    )

    {:noreply, socket}
  end

  # Blob updated — processing state transitions
  @impl true
  def handle_info(
        %Broadcast{
          payload: %Notification{
            resource: Blob,
            action: %{type: :update},
            data: %{processing_target: :employment_contract} = blob
          }
        },
        socket
      ) do
    cond do
      blob.processing_state == :failed ->
        BlobProcessingToasts.show_failure_toast(blob)

      blob.processing_state == :succeeded ->
        BlobProcessingToasts.show_success_toast(blob, :employment_contract)

      true ->
        :ok
    end

    # The document may have brought an account number, a contract and a rate.
    socket = assign_reloaded_employee(socket)
    scope = socket.assigns.ash_scope

    {:ok, current_contract} =
      Payroll.load_current_contract(socket.assigns.member.id, scope: scope)

    socket = assign(socket, :current_contract, current_contract)

    send_update(DocumentsTab,
      id: "documents-tab",
      refetch: true
    )

    if socket.assigns.live_action == :profile do
      send_update(ProfileTab,
        id: ProfileTab.dom_id(socket.assigns.member.id),
        member: socket.assigns.member,
        refetch: true
      )

      EmployeePayoutDetails.refetch(socket.assigns.member, scope)
    end

    send_update(ProjectsTab,
      id: "projects-tab",
      refetch: true
    )

    {:noreply, socket}
  end

  # Blob destroyed — processing failed
  @impl true
  def handle_info(
        %Broadcast{
          payload:
            %Notification{
              resource: Blob,
              action: %{type: :destroy},
              data: %{processing_target: :employment_contract},
              metadata: %{reason: :processing_failed}
            } = notification
        },
        socket
      ) do
    LiveToast.send_toast(:error, notification.data.original_filename, title: gettext("Could not upload the file"))

    send_update(DocumentsTab,
      id: "documents-tab",
      refetch: true
    )

    {:noreply, socket}
  end

  # Blob destroyed — invalid document uploaded
  @impl true
  def handle_info(
        %Broadcast{
          payload:
            %Notification{
              resource: Blob,
              action: %{type: :destroy},
              data: %{processing_target: :employment_contract},
              metadata: %{reason: :invalid_document}
            } = notification
        },
        socket
      ) do
    LiveToast.send_toast(
      :error,
      gettext("The file %{filename} is not a contract, employee declaration or payroll document.",
        filename: notification.data.original_filename
      ),
      title: gettext("Invalid document")
    )

    send_update(DocumentsTab,
      id: "documents-tab",
      refetch: true
    )

    {:noreply, socket}
  end

  # Blob destroyed — normal cleanup (delete invoice, etc.)
  @impl true
  def handle_info(
        %Broadcast{
          payload: %Notification{
            resource: Blob,
            data: %{processing_target: :employment_contract},
            action: %{type: :destroy}
          }
        },
        socket
      ) do
    send_update(DocumentsTab,
      id: "documents-tab",
      refetch: true
    )

    {:noreply, socket}
  end

  # Ignore other blob broadcasts (e.g., signed contract uploads with processing_target :none)
  def handle_info(%Broadcast{payload: %Notification{resource: Blob}}, socket) do
    {:noreply, socket}
  end

  # The Swoosh test adapter delivers emails directly to the LiveView process.
  def handle_info({:email, %Swoosh.Email{}}, socket) do
    {:noreply, socket}
  end

  def handle_info({:employee_updated, member}, socket) do
    {:noreply, assign_reloaded_employee(socket, member)}
  end
end
