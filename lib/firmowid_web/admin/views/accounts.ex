defmodule FirmowidWeb.Admin.Views.Accounts do
  @moduledoc """
  Superuser list of customer accounts, by default those that belong to no organization:
  people who signed up and stopped before creating a company. An account can be deleted
  here, unless it owns a company (see the User destroy policy).
  """

  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core
  alias Firmowid.Core.LegalForm
  alias Firmowid.Core.User
  alias FirmowidWeb.Admin.Components.AdminTabs
  alias FirmowidWeb.Admin.Utilities.Navigation

  @timezone "Europe/Warsaw"
  @deletion_modal_id "account-deletion"

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, pgettext("superadmin tabs", "Accounts"))
     |> assign(:to_delete, nil)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply,
     socket
     |> assign(:params, Navigation.accounts_params(params))
     |> load_accounts()}
  end

  @impl true
  def handle_event("search", %{"szukaj" => search}, socket) do
    params = Map.put(socket.assigns.params, "szukaj", String.trim(search))

    {:noreply, push_patch(socket, to: Navigation.accounts_path(params))}
  end

  def handle_event("open-delete-account", %{"id" => id}, socket) do
    {:noreply, assign(socket, :to_delete, Enum.find(socket.assigns.rows, &(&1.account.id == id)))}
  end

  def handle_event("cancel-delete-account", _params, socket) do
    {:noreply, assign(socket, :to_delete, nil)}
  end

  def handle_event("delete-account", _params, %{assigns: %{to_delete: %{account: account}}} = socket) do
    case delete_account(account.id, socket.assigns.current_user) do
      :ok ->
        LiveToast.send_toast(
          :success,
          gettext("The account %{email} was deleted.", email: account.email)
        )

      # It got a company, or someone else deleted it, after the list was read.
      {:error, %Ash.Error.Forbidden{}} ->
        toast_changed()

      {:error, %Ash.Error.Forbidden.Policy{}} ->
        toast_changed()

      {:ok, nil} ->
        toast_changed()
    end

    {:noreply, socket |> assign(:to_delete, nil) |> load_accounts()}
  end

  # A second click, after the first one closed the question.
  def handle_event("delete-account", _params, socket), do: {:noreply, socket}

  defp delete_account(id, actor) do
    with {:ok, %User{} = account} <- Core.get_user(id, actor: actor, not_found_error?: false),
         do: Core.destroy_user(account, actor: actor)
  end

  defp toast_changed do
    LiveToast.send_toast(
      :error,
      gettext("The account was not deleted, because it has changed in the meantime. The list is now up to date.")
    )
  end

  defp load_accounts(%{assigns: %{params: params, current_user: actor}} = socket) do
    search = Navigation.parse_search(params)
    all? = Navigation.parse_all_accounts?(params)

    accounts =
      Core.list_customer_accounts!(%{search: search, without_organization?: not all?},
        actor: actor,
        query: [sort: [inserted_at: :desc, id: :desc]]
      )

    members =
      accounts
      |> Enum.map(& &1.id)
      |> Core.list_members_of_accounts!(actor: actor)
      |> Enum.group_by(& &1.user_id)

    socket
    |> assign(:search, search)
    |> assign(:all?, all?)
    |> assign(:now, DateTime.utc_now())
    |> assign(:rows, Enum.map(accounts, &build_row(&1, Map.get(members, &1.id, []))))
  end

  defp build_row(account, members) do
    members = Enum.sort_by(members, & &1.organization.display_name)

    %{
      account: account,
      members: members,
      # An archived membership gives no access that the deletion could take away.
      active_companies:
        for(
          %{archived_at: nil} = member <- members,
          do: LegalForm.abbreviate(member.organization.display_name)
        ),
      owner?: Enum.any?(members, &(&1.organization.owner_id == account.id))
    }
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex w-full max-w-7xl flex-col gap-4 py-4">
      <AdminTabs.admin_tabs active={:accounts} />

      <div class="flex flex-wrap items-center justify-between gap-4">
        <form id="accounts-search" class="w-full sm:w-90" phx-submit="search">
          <.search_field
            name="szukaj"
            value={@search}
            size="medium"
            placeholder={gettext("Search by e-mail")}
            phx-change="search"
            phx-debounce="300"
          />
        </form>
        <.segment_bar id="accounts-scope" label={gettext("Which accounts to show")}>
          <:segment patch={scope_path(@params, false)} active={!@all?}>
            {gettext("Without a company")}
          </:segment>
          <:segment patch={scope_path(@params, true)} active={@all?}>
            {gettext("All")}
          </:segment>
        </.segment_bar>
      </div>

      <p :if={!@all?} class="text-sm text-grey-700">
        {gettext(
          "People who signed up but have not created a company yet. Employees are not here: accepting an invitation adds them to its company."
        )}
      </p>

      <p :if={@rows == []} class="text-sm text-grey-700">
        {if @search == "" and !@all?,
          do: gettext("Every account belongs to a company."),
          else: gettext("No accounts found.")}
      </p>

      <div :if={@rows != []} class="overflow-x-auto rounded-sm bg-white">
        <table id="accounts" class="w-full text-left text-sm">
          <thead class="border-b border-grey-200 text-xs text-grey-700">
            <tr>
              <th class="px-4 py-3 font-normal">{gettext("E-mail")}</th>
              <th :if={@all?} class="px-4 py-3 font-normal">{gettext("Company")}</th>
              <th class="px-4 py-3 font-normal">{gettext("Registered")}</th>
              <th class="px-4 py-3 font-normal">{gettext("E-mail confirmed")}</th>
              <th class="px-4 py-3 font-normal">{gettext("Last sign-in")}</th>
              <th class="px-4 py-3"><span class="sr-only">{gettext("Actions")}</span></th>
            </tr>
          </thead>
          <tbody class="divide-y divide-grey-200">
            <tr :for={row <- @rows} :key={row.account.id} id={"account-#{row.account.id}"}>
              <td class="px-4 py-3">
                <.link
                  kind="unstyled"
                  mailto={to_string(row.account.email)}
                  class="whitespace-nowrap text-grey-900 hover:underline"
                >
                  {row.account.email}
                </.link>
              </td>
              <td :if={@all?} class="px-4 py-3">
                <span :if={row.members == []} class="text-grey-600">{gettext("None")}</span>
                <p :for={%{organization: organization} = member <- row.members}>
                  <.link
                    kind="unstyled"
                    navigate={Navigation.settlement_path(organization.id)}
                    class="text-grey-900 hover:underline"
                  >{LegalForm.abbreviate(organization.display_name)}</.link>
                  <span :if={organization.owner_id == row.account.id} class="text-grey-600">
                    · {gettext("owner")}
                  </span>
                  <span :if={member.archived_at} class="text-grey-600">· {gettext("archived")}</span>
                </p>
              </td>
              <td class="px-4 py-3 tabular-nums">
                <.moment at={row.account.inserted_at} now={@now} />
              </td>
              <td class="px-4 py-3 tabular-nums">
                <span :if={row.account.confirmed_at}>{format_date(row.account.confirmed_at)}</span>
                <span :if={!row.account.confirmed_at} class="text-grey-600">
                  {gettext("Not confirmed")}
                </span>
              </td>
              <td class="px-4 py-3 tabular-nums">
                <.moment
                  :if={row.account.last_signed_in_at}
                  at={row.account.last_signed_in_at}
                  now={@now}
                />
                <span :if={!row.account.last_signed_in_at} class="text-grey-600">
                  {gettext("None recorded")}
                </span>
              </td>
              <td class="px-4 py-2 text-right">
                <.button
                  :if={!row.owner?}
                  type="button"
                  variant="outline"
                  size="small"
                  phx-click="open-delete-account"
                  phx-value-id={row.account.id}
                  aria-label={gettext("Delete the account %{email}", email: row.account.email)}
                >
                  {gettext("Delete")}
                </.button>
                <span :if={row.owner?} class="text-grey-600">
                  {gettext("Delete the company first")}
                </span>
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <.deletion_modal :if={@to_delete} row={@to_delete} />
    </div>
    """
  end

  attr :row, :map, required: true

  defp deletion_modal(assigns) do
    assigns = assign(assigns, :id, @deletion_modal_id)

    ~H"""
    <.modal id={@id} show size="large" on_cancel={JS.push("cancel-delete-account")}>
      <:header>
        <.modal_heading id={@id} title={gettext("Delete this account?")}>
          <span class="break-all">{@row.account.email}</span>
        </.modal_heading>
      </:header>
      <p class="text-sm text-grey-700">
        {if @row.active_companies == [],
          do:
            gettext(
              "This cannot be undone. The person will be signed out and will get no e-mail about it. They can sign up again with the same address."
            ),
          else:
            gettext(
              "This cannot be undone. The person will be signed out and will lose access to: %{companies}. Their employee records stay with the company. They will get no e-mail about it.",
              companies: Enum.join(@row.active_companies, ", ")
            )}
      </p>
      <.modal_footer>
        <.button
          type="button"
          variant="outline"
          size="small"
          phx-click={JS.exec("data-cancel", to: "##{@id}")}
        >
          {gettext("Cancel")}
        </.button>
        <.button
          type="button"
          variant="destructive"
          size="small"
          phx-click="delete-account"
          phx-disable-with={gettext("Deleting...")}
        >
          {gettext("Delete account")}
        </.button>
      </.modal_footer>
    </.modal>
    """
  end

  attr :at, DateTime, required: true
  attr :now, DateTime, required: true

  defp moment(assigns) do
    ~H"""
    <span class="text-grey-900">{format_datetime(@at)}</span>
    <span class="text-grey-600">· {days_ago(@at, @now)}</span>
    """
  end

  defp scope_path(params, true), do: Navigation.accounts_path(Map.put(params, "zakres", "wszystkie"))

  defp scope_path(params, false), do: Navigation.accounts_path(Map.delete(params, "zakres"))

  defp days_ago(datetime, now) do
    case DateTime.diff(now, datetime, :day) do
      0 -> gettext("today")
      days -> ngettext("%{count} day ago", "%{count} days ago", days)
    end
  end

  defp format_date(datetime), do: datetime |> DateTime.shift_zone!(@timezone) |> Calendar.strftime("%d.%m.%Y")

  defp format_datetime(datetime), do: datetime |> DateTime.shift_zone!(@timezone) |> Calendar.strftime("%d.%m.%Y, %H:%M")
end
