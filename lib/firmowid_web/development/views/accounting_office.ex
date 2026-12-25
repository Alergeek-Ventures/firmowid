defmodule FirmowidWeb.Development.Views.AccountingOffice do
  @moduledoc """
  Development-only prototype for someone who keeps the books of several companies: which of them
  still have transfers without an invoice for the previous month, and which documents to ask for.

  It reads the user's real companies, each with a scope of its own, and names the KSeF or bank
  data a company lacks, so that no missing invoices never passes for a finished month. Its route
  exists only in the development environment.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidWeb.DesignSystem.Components.Badge

  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Ksef
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias FirmowidWeb.Inbox.Utilities.Queue
  alias FirmowidWeb.Inbox.Utilities.Queue.Books

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    today = LocalDate.today()

    # The inbox closes the previous month only until the 10th; this page does all month.
    date = Enum.min([today, %{today | day: 10}], Date)

    companies =
      for member <- Core.list_usable_members(user),
          member.role in [:admin, :accountant],
          not Core.terms_suspended?(user, member.organization),
          do:
            company(
              member.organization,
              Scope.new!(%{user | member: member}, member.organization_id),
              date
            )

    {:ok,
     assign(socket,
       page_title: "Biuro: co blokuje miesiąc",
       month: Queue.section_label(:month, date),
       companies: Enum.sort_by(companies, &{-length(&1.missing), -length(&1.gaps)})
     )}
  end

  defp company(organization, scope, date) do
    {shown, put_aside} = scope |> Books.items(date) |> Queue.split_put_aside(scope)
    hidden = Enum.count(put_aside, fn {item, _snooze} -> missing_invoice?(item) end)

    %{
      id: organization.id,
      name: organization.display_name,
      missing:
        shown
        |> Enum.filter(&missing_invoice?/1)
        |> Enum.sort_by(& &1.paid_on, Date),
      gaps: ksef_gaps(scope) ++ bank_gaps(scope) ++ put_aside_gaps(hidden)
    }
  end

  defp missing_invoice?(item), do: Queue.group_id(item.id) == "missing-invoices"

  defp put_aside_gaps(0), do: []
  defp put_aside_gaps(count), do: ["Odłożone w skrzynce: #{count}"]

  defp ksef_gaps(scope), do: if(Ksef.connected?(scope), do: [], else: ["Niepełne dane: brak KSeF"])

  # Only an admin may read the events that tell of a failed synchronization; an accountant learns
  # from `sync_stopped?` of an ended bank consent, and the rest is named as unknown.
  defp bank_gaps(scope) do
    accounts = Finances.list_bank_accounts!(scope: scope, load: [:sync_stopped?, :syncable?])

    # Not syncable covers an account the plan's limit paused, too.
    connected = Enum.filter(accounts, & &1.institution_id)

    cond do
      connected == [] ->
        ["Niepełne dane: brak banku"]

      Enum.any?(connected, &(&1.sync_stopped? or not &1.syncable?)) ->
        ["Niepełne dane: bank nie pobiera przelewów"]

      scope.actor.member.role != :admin ->
        ["Awarie pobierania z banku widzi tylko administrator"]

      true ->
        []
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex w-full max-w-4xl flex-col gap-8 p-8 max-md:px-0">
      <header class="flex flex-col gap-2">
        <h1 class="text-2xl font-medium">Biuro: co blokuje miesiąc</h1>
        <p class="text-sm text-grey-700">{@month}</p>
      </header>

      <p :if={@companies == []} class="text-sm text-grey-700">
        Nie prowadzisz ksiąg żadnej firmy.
      </p>

      <ul class="flex flex-col gap-3">
        <li
          :for={company <- @companies}
          id={"company-#{company.id}"}
          class="flex flex-wrap items-start gap-x-6 gap-y-3 rounded-md bg-white p-4"
        >
          <div class="flex min-w-0 flex-1 basis-80 flex-col gap-2">
            <h2 class="text-base font-medium text-grey-900">{company.name}</h2>
            <div :if={company.gaps != []} class="flex flex-wrap gap-2">
              <.badge :for={gap <- company.gaps}>{gap}</.badge>
            </div>
            <p :if={company.missing == []} class="text-sm text-grey-700">
              Brak przelewów bez faktury
            </p>
            <details :if={company.missing != []} class="text-sm">
              <summary class="cursor-pointer font-medium text-grey-900">
                {Queue.group_title("missing-invoices", length(company.missing))}
              </summary>
              <ul class="mt-3 flex flex-col gap-2">
                <li :for={item <- company.missing} class="flex gap-4">
                  <span class="shrink-0 text-grey-700 tabular-nums">
                    {Calendar.strftime(item.paid_on, "%d.%m")}
                  </span>
                  <span class="min-w-0 flex-1 wrap-anywhere">{item.person}</span>
                  <span class="shrink-0 tabular-nums">{item.amount}</span>
                </li>
              </ul>
            </details>
          </div>
          <.form for={%{}} id={"switch-to-#{company.id}"} action={~p"/organizacja/przelacz"}>
            <input type="hidden" name="organizacja" value={company.id} />
            <.button type="submit" size="small" variant="outline">Przejdź do firmy</.button>
          </.form>
        </li>
      </ul>
    </div>
    """
  end
end
