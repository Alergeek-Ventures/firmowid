defmodule FirmowidWeb.Admin.Views.AccountsWithoutOrganization do
  @moduledoc """
  Superuser list of customer accounts that belong to no organization: people who
  signed up and stopped before creating a company. Employees are not here; accepting
  an invitation makes them members of its organization.
  """

  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core
  alias FirmowidWeb.Admin.Components.AdminTabs

  @timezone "Europe/Warsaw"

  @impl true
  def mount(_params, _session, socket) do
    accounts =
      Core.list_users_without_organization!(
        actor: socket.assigns.current_user,
        query: [sort: [inserted_at: :desc]]
      )

    {:ok,
     socket
     |> assign(:page_title, gettext("Accounts without a company"))
     |> assign(:now, DateTime.utc_now())
     |> assign(:accounts, accounts)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex w-full max-w-7xl flex-col gap-4 py-4">
      <AdminTabs.admin_tabs active={:accounts_without_organization} />

      <p class="text-sm/snug text-grey-700">
        {gettext(
          "People who signed up but have not created a company yet. Employees are not here: accepting an invitation adds them to its company."
        )}
      </p>

      <p :if={@accounts == []} class="text-sm/snug text-grey-700">
        {gettext("Every account belongs to a company.")}
      </p>

      <div :if={@accounts != []} class="overflow-x-auto rounded-sm bg-white">
        <table id="accounts-without-organization" class="w-full text-left text-sm/snug">
          <thead class="border-b border-grey-200 text-xs/tight text-grey-700">
            <tr>
              <th class="px-4 py-3 font-normal">{gettext("E-mail")}</th>
              <th class="px-4 py-3 font-normal">{gettext("Registered")}</th>
              <th class="px-4 py-3 font-normal">{gettext("E-mail confirmed")}</th>
              <th class="px-4 py-3 font-normal">{gettext("Last sign-in")}</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-grey-200">
            <tr :for={account <- @accounts} id={"account-#{account.id}"}>
              <td class="px-4 py-3">
                <.link
                  kind="unstyled"
                  mailto={to_string(account.email)}
                  class="break-all text-grey-900 hover:underline"
                >
                  {account.email}
                </.link>
              </td>
              <td class="px-4 py-3 tabular-nums">
                <.moment at={account.inserted_at} now={@now} />
              </td>
              <td class="px-4 py-3 tabular-nums">
                <span :if={account.confirmed_at}>{format_date(account.confirmed_at)}</span>
                <span :if={!account.confirmed_at} class="text-grey-500">{gettext("Not confirmed")}</span>
              </td>
              <td class="px-4 py-3 tabular-nums">
                <.moment :if={account.last_signed_in_at} at={account.last_signed_in_at} now={@now} />
                <span :if={!account.last_signed_in_at} class="text-grey-500">
                  {gettext("None recorded")}
                </span>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
    """
  end

  attr :at, DateTime, required: true
  attr :now, DateTime, required: true

  defp moment(assigns) do
    ~H"""
    <span class="text-grey-900">{format_datetime(@at)}</span>
    <span class="text-grey-500">· {days_ago(@at, @now)}</span>
    """
  end

  defp days_ago(datetime, now) do
    case DateTime.diff(now, datetime, :day) do
      0 -> gettext("today")
      days -> ngettext("%{count} day ago", "%{count} days ago", days)
    end
  end

  defp format_date(datetime), do: datetime |> DateTime.shift_zone!(@timezone) |> Calendar.strftime("%d.%m.%Y")

  defp format_datetime(datetime), do: datetime |> DateTime.shift_zone!(@timezone) |> Calendar.strftime("%d.%m.%Y, %H:%M")
end
