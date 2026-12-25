defmodule FirmowidWeb.Inbox.Utilities.Queue.Team do
  @moduledoc """
  What the team waits for or still owes: leave requests, timesheets, business trips, contracts and
  payout details, for the company and for the member's own layer.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Delegations
  alias Firmowid.Payroll
  alias Firmowid.Timetracker
  alias FirmowidWeb.Delegations.Utilities.DelegationPresentation
  alias FirmowidWeb.Delegations.Utilities.Navigation, as: DelegationNavigation
  alias FirmowidWeb.Inbox.Utilities.Navigation
  alias FirmowidWeb.Inbox.Utilities.Queue.Format
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Management.Utilities.Navigation, as: ManagementNavigation
  alias FirmowidWeb.Settings.Utilities.Navigation, as: SettingsNavigation
  alias FirmowidWeb.Timetracker.Utilities.LeavePresentation

  # A business trip is settled within 14 days of its end (§ 5 of the business
  # travel regulation under art. 77⁵ of the Labour Code).
  @settlement_days 14

  # The minimum hourly rate of mandate contracts and the day it applies from: § 2 of the regulation
  # of 14 September 2026, Dz.U. 2026 poz. 1213 (https://api.sejm.gov.pl/eli/acts/DU/2026/1213).
  # The next year's regulation replaces it.
  @minimum_rate Decimal.new("32.30")
  @minimum_rate_from ~D[2027-01-01]

  @doc "What an admin settles for the team."
  @spec company_items(Ash.Scope.t(), Date.t()) :: [Item.t()]
  def company_items(scope, today) do
    leave_items(scope) ++
      company_delegation_items(scope) ++
      unsettled_delegation_items(scope, today) ++
      unsigned_contract_items(scope, today) ++
      payout_data_items(scope, today) ++
      minimum_rate_items(scope, today) ++
      hours_change_items(scope)
  end

  @doc "What the member settles for themselves."
  @spec personal_items(Ash.Scope.t(), Date.t()) :: [Item.t()]
  def personal_items(%{actor: %{member: %{id: member_id}}} = scope, today) do
    contract_items(member_id, scope) ++ personal_delegation_items(member_id, scope, today)
  end

  defp leave_items(scope) do
    requests =
      Timetracker.list_leave_requests!(%{status: :pending},
        scope: scope,
        load: [member: [:display_name]]
      )

    accepted = accepted_leaves(requests, scope)

    Enum.map(requests, fn request ->
      days = Date.diff(request.ends_on, request.starts_on) + 1

      dates =
        "#{Calendar.strftime(request.starts_on, "%d.%m")}–#{Calendar.strftime(request.ends_on, "%d.%m")}"

      %{
        id: "leave-#{request.id}",
        section: :today,
        category: :team,
        icon: "calendar-days",
        title: gettext("Leave request"),
        date_range: dates,
        context: nil,
        person: request.member.display_name,
        facts: [
          %{label: gettext("Kind"), value: LeavePresentation.reason_label(request.reason)},
          %{
            label: gettext("When"),
            value: dates <> ", " <> ngettext("%{count} calendar day", "%{count} calendar days", days)
          },
          %{label: gettext("Sent"), value: Calendar.strftime(request.inserted_at, "%d.%m.%Y")}
          | also_away(request, accepted)
        ],
        decisions: leave_decisions(request),
        page: %{
          label: gettext("Details"),
          href: Navigation.employee_leaves_path(request.member.id)
        }
      }
    end)
  end

  # Whoever is already away in the days of the pending requests.
  defp accepted_leaves([], _scope), do: []

  defp accepted_leaves(requests, scope) do
    Timetracker.list_leave_requests!(
      %{
        status: :accepted,
        start_date: requests |> Enum.map(& &1.starts_on) |> Enum.min(Date),
        end_date: requests |> Enum.map(& &1.ends_on) |> Enum.max(Date)
      },
      scope: scope,
      load: [member: [:display_name]]
    )
  end

  defp also_away(request, accepted) do
    names =
      for leave <- accepted,
          leave.member_id != request.member_id,
          Date.compare(leave.starts_on, request.ends_on) != :gt,
          Date.compare(leave.ends_on, request.starts_on) != :lt,
          uniq: true,
          do: leave.member.display_name

    if names == [],
      do: [],
      else: [%{label: gettext("Also away then"), value: Enum.join(names, ", ")}]
  end

  defp leave_decisions(request) do
    accept = %{
      action: :accept_leave_request,
      record_id: request.id,
      label: pgettext("inbox decision", "Accept"),
      primary?: true
    }

    decline = %{
      action: :decline_leave_request,
      record_id: request.id,
      label: gettext("Reject"),
      primary?: false
    }

    if request.category == :leave, do: [accept, decline], else: [accept]
  end

  defp company_delegation_items(scope) do
    %{statuses: [:pending, :submitted]}
    |> Delegations.list_delegations!(scope: scope, load: [member: [:display_name]])
    |> Enum.map(fn trip ->
      %{
        id: "delegation-#{trip.id}-#{trip.status}",
        # A pending trip keeps the employee waiting; a settlement waits for the month's close.
        section: if(trip.status == :pending, do: :today, else: :month),
        category: :team,
        icon: "plane",
        title: delegation_title(trip),
        context: nil,
        person: trip.member.display_name,
        facts: trip_facts(trip),
        action: gettext("Check"),
        href: ManagementNavigation.employee_delegation_path(trip.member_id, trip.reference)
      }
    end)
  end

  # Trips that ended and their employees have not settled, from a week before the last day to do it.
  defp unsettled_delegation_items(scope, today) do
    %{
      statuses: [:in_progress, :awaiting_signature],
      ended_before: Date.add(today, Item.soon_days() - @settlement_days + 1)
    }
    |> Delegations.list_delegations!(
      scope: scope,
      query: [filter: [member: [archived_at: [is_nil: true]]]],
      load: [member: [:display_name]]
    )
    |> Enum.map(fn trip ->
      settle_by = Date.add(trip.end_date, @settlement_days)

      %{
        id: "delegation-unsettled-#{trip.id}",
        section: Item.section_by_due(settle_by, today),
        category: :team,
        due_on: settle_by,
        icon: "plane",
        title: gettext("Unsettled business trip"),
        context: nil,
        person: trip.member.display_name,
        facts:
          trip_facts(trip) ++
            [%{label: gettext("Settle by"), value: Calendar.strftime(settle_by, "%d.%m.%Y")}],
        action: gettext("Check"),
        href: ManagementNavigation.employee_delegation_path(trip.member_id, trip.reference)
      }
    end)
  end

  defp trip_facts(trip) do
    [
      %{label: gettext("Trip"), value: trip.title},
      %{
        label: gettext("When"),
        value: DelegationPresentation.format_range(trip.start_date, trip.end_date)
      },
      %{label: gettext("Where"), value: trip.destination}
    ]
  end

  defp delegation_title(%{status: :pending} = trip), do: gettext("Business trip: %{title}", title: trip.title)

  defp delegation_title(%{status: :submitted} = trip), do: trip_settlement_title(trip)

  defp trip_settlement_title(trip), do: gettext("Business trip settlement: %{title}", title: trip.title)

  # Contracts an employee has not signed, from a week before the work starts.
  defp unsigned_contract_items(scope, today) do
    %{}
    |> Payroll.list_employment_contracts!(
      query: [
        filter: [
          status: :pending_signature,
          starts_at: [less_than_or_equal: Date.add(today, Item.soon_days())],
          member: [archived_at: [is_nil: true]]
        ]
      ],
      scope: scope,
      load: [member: [:display_name, :user_id]]
    )
    |> Enum.map(fn contract ->
      Map.merge(
        %{
          id: "contract-unsigned-#{contract.id}",
          section: Item.section_by_due(contract.starts_at, today),
          category: :team,
          due_on: contract.starts_at,
          icon: "file-signature",
          title: gettext("Contract without the employee's signature"),
          context: nil,
          person: contract.member.display_name,
          facts: [
            %{
              label: gettext("Work starts"),
              value: Calendar.strftime(contract.starts_at, "%d.%m.%Y")
            },
            %{label: gettext("Waits for"), value: gettext("the employee's signature in Firmowid")}
          ]
        },
        contract_actions(
          contract,
          ManagementNavigation.employee_action_path(:documents, contract.member_id),
          scope
        )
      )
    end)
  end

  defp contract_actions(%{member: member} = contract, href, scope) do
    if remindable?(member, scope),
      do: %{
        decisions: [reminder(:remind_about_contract, contract.id, true)],
        page: %{label: gettext("Details"), href: href}
      },
      else: %{action: gettext("Check"), href: href}
  end

  defp reminder(action, record_id, primary?) do
    %{
      action: action,
      record_id: record_id,
      label: pgettext("inbox decision", "Remind"),
      primary?: primary?
    }
  end

  # Someone without an account has no address, and nobody has to email themselves.
  defp remindable?(member, %{actor: %{member: %{id: own_id}}}), do: member.user_id != nil and member.id != own_id

  # People with a salary but without the account to pay it to.
  defp payout_data_items(scope, today) do
    %{active_at: today}
    |> Payroll.list_salaries!(
      query: [
        filter: [member: [bank_account_number: [is_nil: true], archived_at: [is_nil: true]]]
      ],
      scope: scope,
      load: [member: [:display_name, :user_id]]
    )
    |> Enum.uniq_by(& &1.member_id)
    |> Enum.map(fn salary ->
      %{
        id: "payout-data-#{salary.member_id}",
        section: :month,
        category: :team,
        icon: "user-pen",
        title: gettext("Complete the payout details"),
        context: nil,
        person: salary.member.display_name,
        facts: [%{label: gettext("Missing"), value: gettext("bank account number")}],
        decisions:
          if(remindable?(salary.member, scope),
            do: [reminder(:remind_about_payout_details, salary.member_id, false)],
            else: []
          ),
        action: pgettext("inbox action", "Complete"),
        href: ManagementNavigation.employee_action_path(:profile, salary.member_id)
      }
    end)
  end

  # Mandate contractors whose rate is below the statutory minimum, from a week before it applies.
  defp minimum_rate_items(scope, today) do
    # The rate in force on the minimum's first day, and later the one in force today.
    day = Enum.max([today, @minimum_rate_from], Date)
    salaries = if Date.diff(day, today) > Item.soon_days(), do: [], else: low_rates(day, scope)
    mandate_member_ids = mandate_member_ids(Enum.map(salaries, & &1.member_id), day, scope)

    salaries
    |> Enum.filter(&(&1.member_id in mandate_member_ids))
    |> Enum.map(fn salary ->
      due_on = Enum.max([@minimum_rate_from, DateTime.to_date(salary.starts_at)], Date)

      %{
        id: "minimum-rate-#{salary.member_id}-#{@minimum_rate_from}",
        section: Item.section_by_due(due_on, today),
        category: :team,
        due_on: due_on,
        icon: "user-pen",
        title: gettext("Check the mandate contract rate"),
        context: nil,
        person: salary.member.display_name,
        facts: [
          %{label: pgettext("hourly rate", "Rate"), value: hourly(salary.hourly_rate)},
          %{
            label:
              gettext("Minimum from %{date}",
                date: Calendar.strftime(@minimum_rate_from, "%d.%m.%Y")
              ),
            value: hourly(@minimum_rate)
          }
        ],
        action: gettext("Check"),
        href: ManagementNavigation.employee_action_path(:profile, salary.member_id)
      }
    end)
  end

  defp low_rates(day, scope) do
    %{active_at: day}
    |> Payroll.list_salaries!(
      query: [
        filter: [
          hourly_rate: [greater_than: 0, less_than: @minimum_rate],
          member: [archived_at: [is_nil: true]]
        ]
      ],
      scope: scope,
      load: [:employment_contract, member: [:display_name]]
    )
    |> Enum.filter(&agreed_in_pln?(&1.employment_contract))
  end

  # A contract with a monthly amount gets an estimated rate, and one in another currency a rate
  # that is not in PLN; neither can be compared. A rate set by hand has no contract.
  defp agreed_in_pln?(nil), do: true

  defp agreed_in_pln?(contract),
    do: contract.hourly_rate_confirmed != false and Money.to_currency_code(contract.salary) == :PLN

  # A member's latest contract decides, so a mandate replaced by another contract does not count.
  defp mandate_member_ids([], _day, _scope), do: []

  defp mandate_member_ids(member_ids, day, scope) do
    contracts =
      Payroll.list_employment_contracts!(%{},
        query: [
          filter: [member_id: [in: member_ids], starts_at: [less_than_or_equal: day]],
          sort: [starts_at: :desc]
        ],
        scope: scope
      )

    for %{contract_type: :uz, member_id: member_id} <- Enum.uniq_by(contracts, & &1.member_id),
        do: member_id
  end

  defp hourly(rate), do: gettext("%{amount}/h", amount: Format.money(Money.new!(:PLN, rate)))

  defp hours_change_items(scope) do
    %{pending_change?: true}
    |> Timetracker.list_hours_records!(scope: scope, load: [member: [:display_name]])
    |> Enum.map(fn record ->
      month = Date.new!(record.year, record.month, 1)

      %{
        id: "hours-change-#{record.id}",
        section: :month,
        category: :team,
        icon: "clipboard-list",
        title:
          gettext("Timesheet change request, %{month}",
            month: Calendar.strftime(month, "%m.%Y")
          ),
        context: record.change_request_reason,
        person: record.member.display_name,
        action: gettext("Check"),
        href: ManagementNavigation.employee_path(record.member_id, %{miesiac: month})
      }
    end)
  end

  defp contract_items(member_id, scope) do
    case Payroll.load_pending_contract(member_id, scope: scope) do
      {:ok, nil} ->
        []

      {:ok, contract} ->
        [
          %{
            id: "contract-#{contract.id}",
            section: :today,
            category: :team,
            icon: "file-signature",
            title: gettext("Your employment contract is waiting for your signature"),
            context: gettext("Download the contract, sign it and upload the signed document."),
            person: nil,
            action: gettext("Sign"),
            href: SettingsNavigation.canonical_path(:profile)
          }
        ]
    end
  end

  defp personal_delegation_items(member_id, scope, today) do
    finished =
      Delegations.list_delegations!(
        %{member_id: member_id, statuses: [:in_progress], ended_before: today},
        scope: scope
      )

    unsigned =
      Delegations.list_delegations!(%{member_id: member_id, statuses: [:awaiting_signature]},
        scope: scope
      )

    Enum.map(finished ++ unsigned, fn trip ->
      settle_by = Date.add(trip.end_date, @settlement_days)

      %{
        id: "delegation-#{trip.id}-#{trip.status}",
        section: Item.section_by_due(settle_by, today),
        category: :team,
        due_on: settle_by,
        icon: "plane",
        title: trip_settlement_title(trip),
        context: settlement_step(trip),
        person: DelegationPresentation.format_range(trip.start_date, trip.end_date),
        action: if(trip.status == :awaiting_signature, do: gettext("Sign"), else: gettext("Settle")),
        href: DelegationNavigation.show_path(trip.reference)
      }
    end)
  end

  defp settlement_step(%{status: :awaiting_signature}), do: gettext("waiting for your signature")

  defp settlement_step(trip) do
    gettext("settle by %{date}",
      date: trip.end_date |> Date.add(@settlement_days) |> Calendar.strftime("%d.%m")
    )
  end
end
