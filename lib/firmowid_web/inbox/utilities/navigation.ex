defmodule FirmowidWeb.Inbox.Utilities.Navigation do
  @moduledoc """
  Flat list of places in the app for the sidebar, split into the company layer
  and the member's own layer, plus the inbox URLs.
  """

  use FirmowidWeb, :verified_routes
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core.UserRole
  alias FirmowidWeb.Assistant.Utilities.Navigation, as: AssistantNavigation
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation
  alias FirmowidWeb.Settings.Utilities.Navigation, as: SettingsNavigation

  @type layer :: :main | :company | :me
  @type destination :: %{
          optional(:beta?) => true,
          id: atom(),
          layer: layer(),
          label: String.t(),
          icon: String.t(),
          path: String.t(),
          roles: [UserRole.t()]
        }

  @managers [:admin, :invoicing, :accountant]

  @doc "Inbox of one layer: the company's (`:company`) or the member's own (`:me`)."
  @spec inbox_path(:company | :me) :: String.t()
  def inbox_path(:company), do: ~p"/skrzynka"
  def inbox_path(:me), do: ~p"/skrzynka?#{[warstwa: "ty"]}"

  @doc "The company's calendar in the inbox, through `month` when it reaches further than usual."
  @spec calendar_path(Date.t() | nil) :: String.t()
  def calendar_path(month \\ nil)
  def calendar_path(nil), do: ~p"/skrzynka?#{[widok: "kalendarz"]}"

  def calendar_path(month), do: ~p"/skrzynka?#{[widok: "kalendarz", do: Calendar.strftime(month, "%Y-%m")]}"

  @doc "Parses the `widok` query value of the inbox."
  @spec parse_view(String.t() | nil) :: :queue | :calendar
  def parse_view("kalendarz"), do: :calendar
  def parse_view(_value), do: :queue

  @doc """
  The last month the calendar shows, from the `do` query value: the next one unless the value asks
  for a later one, at most a year ahead.
  """
  @spec parse_calendar_month(String.t() | nil, Date.t()) :: Date.t()
  def parse_calendar_month(value, today) do
    next = today |> Date.beginning_of_month() |> Date.shift(month: 1)

    with true <- is_binary(value),
         {:ok, month} <- Date.from_iso8601(value <> "-01") do
      [month, next] |> Enum.max(Date) |> then(&Enum.min([&1, last_calendar_month(today)], Date))
    else
      _no_month -> next
    end
  end

  @doc "The furthest month the calendar can be asked for."
  @spec last_calendar_month(Date.t()) :: Date.t()
  def last_calendar_month(today), do: today |> Date.beginning_of_month() |> Date.shift(month: 13)

  @doc "Parses the `warstwa` query value of the inbox."
  @spec parse_layer(String.t() | nil) :: :company | :me
  def parse_layer("ty"), do: :me
  def parse_layer(_value), do: :company

  @doc "The page of the employee with `member_id`."
  @spec employee_path(String.t()) :: String.t()
  def employee_path(member_id), do: ~p"/zarzadzanie/pracownicy/#{member_id}"

  @doc "Where an admin reviews the leave requests of the employee with `member_id`."
  @spec employee_leaves_path(String.t()) :: String.t()
  def employee_leaves_path(member_id), do: ~p"/zarzadzanie/pracownicy/#{member_id}/urlopy"

  @doc """
  The destinations a member with `role` may open. `delegations?` reflects
  the business trips flag; `owner?` controls subscription visibility.
  """
  @spec for_role(UserRole.t(), boolean(), boolean()) :: [destination()]
  def for_role(role, owner?, delegations?) do
    Enum.filter(all(), fn destination ->
      role in destination.roles and (destination.id != :subscription or owner?) and
        (destination.id != :delegations or delegations?)
    end)
  end

  @doc "Returns the destinations of one layer."
  @spec in_layer([destination()], layer()) :: [destination()]
  def in_layer(destinations, layer), do: Enum.filter(destinations, &(&1.layer == layer))

  @doc """
  The destination the URI belongs to: the longest matching path whose query
  parameters (e.g. `filtr` of invoicing) are all present in the URI.
  """
  @spec current([destination()], URI.t()) :: destination() | nil
  def current(destinations, %URI{} = uri) do
    query = URI.decode_query(uri.query || "")

    destinations
    |> Enum.filter(fn destination ->
      target = URI.parse(destination.path)

      (uri.path == target.path or String.starts_with?(uri.path, target.path <> "/")) and
        Enum.all?(URI.decode_query(target.query || ""), fn {key, value} -> query[key] == value end)
    end)
    |> Enum.max_by(&String.length(&1.path), fn -> nil end)
  end

  defp all do
    [
      %{
        id: :inbox,
        layer: :main,
        label: pgettext("sidebar", "Inbox"),
        icon: "skrzynka",
        path: ~p"/skrzynka",
        roles: UserRole.roles()
      },
      %{
        id: :timetracker,
        layer: :main,
        label: pgettext("main navigation", "Time tracking"),
        icon: "czasosledz",
        path: ~p"/czasosledz",
        roles: UserRole.roles()
      },
      %{
        id: :invoices,
        layer: :company,
        label: gettext("Invoices"),
        icon: "faktury",
        path: InvoicingNavigation.invoices_list_path(),
        roles: [:sales_invoicing | @managers]
      },
      %{
        id: :transactions,
        layer: :company,
        label: gettext("Transactions"),
        icon: "transakcje",
        path: InvoicingNavigation.transactions_list_path(),
        roles: @managers
      },
      %{
        id: :assistant,
        layer: :company,
        label: pgettext("sidebar", "Assistant"),
        icon: "asystent",
        path: AssistantNavigation.page_path(),
        roles: [:sales_invoicing | @managers]
      },
      %{
        id: :team,
        layer: :company,
        label: pgettext("sidebar", "Team"),
        icon: "zespol",
        path: ~p"/zarzadzanie/pracownicy",
        roles: [:admin]
      },
      %{
        id: :counterparties,
        layer: :company,
        label: pgettext("management navigation", "Counterparties"),
        icon: "company",
        path: ~p"/zarzadzanie/kontrahenci",
        roles: [:admin, :sales_invoicing]
      },
      %{
        id: :projects,
        layer: :company,
        label: pgettext("management navigation", "Projects"),
        icon: "projekty",
        path: ~p"/zarzadzanie/projekty",
        roles: [:admin]
      },
      %{
        id: :analysis,
        layer: :company,
        label: pgettext("main navigation", "Analysis"),
        icon: "analiza",
        path: ~p"/analiza",
        roles: [:admin],
        beta?: true
      },
      %{
        id: :company_settings,
        layer: :company,
        label: SettingsNavigation.page_title(:organization),
        icon: "dane_firmy",
        path: SettingsNavigation.canonical_path(:organization),
        roles: [:admin]
      },
      %{
        id: :ksef,
        layer: :company,
        label: SettingsNavigation.page_title(:ksef),
        icon: "unplug",
        path: SettingsNavigation.canonical_path(:ksef),
        roles: [:admin]
      },
      %{
        id: :bank_accounts,
        layer: :company,
        label: SettingsNavigation.page_title(:bank_accounts),
        icon: "konta_bankowe",
        path: SettingsNavigation.canonical_path(:bank_accounts),
        roles: [:admin]
      },
      %{
        id: :integrations,
        layer: :company,
        label: SettingsNavigation.page_title(:integrations),
        icon: "boxes_layout",
        path: SettingsNavigation.canonical_path(:integrations),
        roles: UserRole.roles()
      },
      %{
        id: :subscription,
        layer: :company,
        label: SettingsNavigation.page_title(:subscription),
        icon: "card",
        path: SettingsNavigation.canonical_path(:subscription),
        roles: UserRole.roles()
      },
      %{
        id: :hours_record,
        layer: :me,
        label: pgettext("sidebar", "My timesheet"),
        icon: "ewidencja",
        path: ~p"/czasosledz/ewidencja",
        roles: UserRole.roles()
      },
      %{
        id: :profile,
        layer: :me,
        label: SettingsNavigation.page_title(:profile),
        icon: "dane_kadrowe",
        path: SettingsNavigation.canonical_path(:profile),
        roles: UserRole.roles()
      },
      %{
        id: :documents,
        layer: :me,
        label: SettingsNavigation.page_title(:documents),
        icon: "dokumenty",
        path: SettingsNavigation.canonical_path(:documents),
        roles: UserRole.roles()
      },
      %{
        id: :delegations,
        layer: :me,
        label: SettingsNavigation.page_title(:delegations),
        icon: "delegacje",
        path: SettingsNavigation.canonical_path(:delegations),
        roles: UserRole.roles()
      },
      %{
        id: :leaves,
        layer: :me,
        label: SettingsNavigation.page_title(:leaves),
        icon: "calendar-days",
        path: SettingsNavigation.canonical_path(:leaves),
        roles: UserRole.roles()
      },
      %{
        id: :account,
        layer: :me,
        label: pgettext("sidebar", "My account"),
        icon: "konto",
        path: SettingsNavigation.canonical_path(:account),
        roles: UserRole.roles()
      }
    ]
  end
end
