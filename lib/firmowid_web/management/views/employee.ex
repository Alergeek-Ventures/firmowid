defmodule FirmowidWeb.Management.Views.Employee do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Inventory.Components.Equipment, only: [held_equipment: 1]
  import FirmowidWeb.Management.Components.Card
  import FirmowidWeb.Management.Components.Tab
  import Phoenix.Component, except: [link: 1]

  alias Ash.Notifier.Notification
  alias Firmowid.Blobs.Blob
  alias Firmowid.Core
  alias Firmowid.Delegations
  alias Firmowid.Inventory
  alias Firmowid.Payroll
  alias Firmowid.TimeFormatter
  alias Firmowid.Timetracker
  alias FirmowidUI.Components.Inputs
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Documents.Components.DocumentsSection, as: DocumentsTab
  alias FirmowidWeb.Infrastructure.Components.BlobProcessingToasts
  alias FirmowidWeb.Inventory.Components.IssueModal
  alias FirmowidWeb.Management.Components.LeavesTab
  alias FirmowidWeb.Management.Components.ProfileTab
  alias FirmowidWeb.Management.Components.ProjectsTab
  alias FirmowidWeb.Management.Utilities.Navigation
  alias Phoenix.Socket.Broadcast

  on_mount {FirmowidWeb.Infrastructure.Hooks.RequireAdmin, :default}

  @employee_load [
    member: [
      :display_name,
      :projects,
      :shared_birthday,
      delegations: [:cancellable?],
      avatar_blob: [:url]
    ]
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

    user =
      Core.get_org_user!(%{id: id}, scope: scope, load: @employee_load, not_found_error?: false)

    socket =
      if is_nil(user) do
        push_navigate(socket,
          to: Navigation.employees_path(:index, %{miesiac: Navigation.current_month()})
        )
      else
        active_months = Timetracker.months_with_sessions(%{member_id: user.member.id}, scope)
        {:ok, current_contract} = Payroll.load_current_contract(user.member.id, scope: scope)

        socket
        |> assign_employee(user)
        |> assign(:active_months, active_months)
        |> assign(:current_contract, current_contract)
        |> assign(:projects_filter_date, selected_date)
        |> assign(:projects_view, Navigation.parse_employee_projects_view(params["widok"]))
        |> assign(:page_title, user.member.display_name)
        |> assign_tab_equipment()
      end

    {:noreply, socket}
  end

  def format_shared_birthday(%{day: day, month: month, year: year}) do
    {:ok, date} = Date.new(year, month, day)
    TimeFormatter.format_date(date, "d MMMM yyyy")
  end

  def format_shared_birthday(%{day: day, month: month}) do
    {:ok, date} = Date.new(Date.utc_today().year, month, day)
    TimeFormatter.format_date(date, "d MMMM")
  end

  def format_shared_birthday(_), do: nil

  @impl true
  def handle_event("change-month", %{"month" => month}, socket) do
    %{employee: employee, projects_view: view} = socket.assigns
    params = %{miesiac: month, widok: Navigation.encode_employee_projects_view(view)}

    {:noreply, push_patch(socket, to: Navigation.employee_path(employee.id, params))}
  end

  def handle_event("change-year", %{"year" => year}, socket) do
    send_update(LeavesTab, id: "leaves-tab", year: String.to_integer(year))
    {:noreply, socket}
  end

  def handle_event("open_issue", _params, socket),
    do: {:noreply, assign(socket, :issuing?, is_nil(socket.assigns.employee.member.archived_at))}

  def handle_event("close_issue", _params, socket), do: {:noreply, assign(socket, :issuing?, false)}

  # The equipment is reloaded on click, as it may have been issued or returned since the page opened.
  def handle_event("request_archive", params, socket) do
    socket = assign_held_equipment(socket)

    if socket.assigns.held_equipment == [],
      do: handle_event("archive_employee", params, socket),
      else: {:noreply, assign(socket, :confirming_archive?, true)}
  end

  def handle_event("cancel_archive", _params, socket), do: {:noreply, assign(socket, :confirming_archive?, false)}

  def handle_event("archive_employee", _params, socket) do
    socket = assign(socket, :confirming_archive?, false)

    case Core.archive_member(socket.assigns.employee.member, scope: socket.assigns.ash_scope) do
      {:ok, _member} ->
        {:noreply, assign_reloaded_employee(socket)}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, humanize_ash_error(error))}
    end
  end

  def handle_event("unarchive_employee", _params, socket) do
    case Core.unarchive_member(socket.assigns.employee.member, scope: socket.assigns.ash_scope) do
      {:ok, _member} ->
        {:noreply, assign_reloaded_employee(socket)}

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
         |> LiveToast.put_toast(:info, gettext("The business trip has been cancelled."))}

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
          if socket.assigns.employee.member.delegations == [],
            do: push_patch(socket, to: Navigation.employee_path(socket.assigns.employee.id)),
            else: socket

        {:noreply, LiveToast.put_toast(socket, :info, gettext("The business trip has been deleted."))}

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
     |> LiveToast.put_toast(:success, gettext("Bank account number copied"))}
  end

  def handle_event("copy-email", %{"email" => email}, socket) do
    {:noreply,
     socket
     |> push_event("copy-to-clipboard", %{text: email})
     |> LiveToast.put_toast(:success, gettext("Email address copied"))}
  end

  # Month and tab patches keep the open issue modal; only another employee's
  # profile resets it. Held equipment loads on the equipment tab and on archiving.
  defp assign_employee(%{assigns: %{employee: %{id: id}}} = socket, %{id: id} = user), do: assign(socket, :employee, user)

  defp assign_employee(socket, user) do
    socket
    |> assign(:employee, user)
    |> assign(:issuing?, false)
    |> assign(:confirming_archive?, false)
    |> assign(:held_equipment, [])
  end

  defp assign_tab_equipment(%{assigns: %{live_action: :equipment}} = socket), do: assign_held_equipment(socket)

  defp assign_tab_equipment(socket), do: socket

  # What the employee holds: the equipment tab lists it and archiving reminds to collect it.
  defp assign_held_equipment(socket) do
    assign(
      socket,
      :held_equipment,
      Inventory.list_equipment_assignments!(
        %{member_id: socket.assigns.employee.member.id, open_only: true},
        scope: socket.assigns.ash_scope,
        load: [:equipment]
      )
    )
  end

  defp assign_reloaded_employee(socket) do
    employee = Ash.load!(socket.assigns.employee, @employee_load, scope: socket.assigns.ash_scope)

    socket
    |> assign(:employee, employee)
    |> assign(:page_title, employee.member.display_name)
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

    send_update(DocumentsTab,
      id: "documents-tab",
      refetch: true
    )

    send_update(ProfileTab,
      id: "profile-tab",
      refetch: true
    )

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

  def handle_info({IssueModal, :issued}, socket) do
    {:noreply,
     socket
     |> assign(:issuing?, false)
     |> assign_held_equipment()
     |> LiveToast.put_toast(:info, gettext("The equipment has been issued."))}
  end

  # The Swoosh test adapter delivers emails directly to the LiveView process.
  def handle_info({:email, %Swoosh.Email{}}, socket) do
    {:noreply, socket}
  end

  def handle_info({:employee_updated, user}, socket) do
    {:noreply,
     assign(
       socket,
       :employee,
       Ash.load!(
         user,
         @employee_load,
         scope: socket.assigns.ash_scope
       )
     )}
  end
end
