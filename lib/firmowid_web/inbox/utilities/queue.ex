defmodule FirmowidWeb.Inbox.Utilities.Queue do
  @moduledoc """
  Builds the inbox: things that need attention, most important first, and this
  month's income and costs.

  Uses policy-scoped domain reads for the owner's decision on new legal texts,
  integration alerts, counterparty EU VAT numbers that the periodic check
  rejected, company details that contradict the registers, team approvals, personal signatures and settlements, overdue
  invoices, expected payments that have not arrived, payments the matching recommends for
  unmatched invoices, to confirm or look at, sales invoices the KSeF
  import skipped and what the Stripe integration left to the company; usage above the billing plan comes from
  `Firmowid.Billing.PlanLimits`. Each item links to the page
  where it is dealt with; pending leave requests also offer inline decisions.
  Items for information only (`:info`) ask nothing of the company and link
  nowhere; they follow the urgent ones, as they are rare and worth noticing.

  An item's id names its record and the stage or period of its problem, as the
  company puts items aside by id (`Firmowid.Core.InboxSnooze`): putting one stage
  aside must not hide the next one, such as a trip's settlement after its order.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Analysis
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Billing.PlanLimits
  alias Firmowid.Core
  alias Firmowid.Core.InboxSnooze
  alias Firmowid.Core.Organization
  alias Firmowid.Core.Organization.NipCheck
  alias Firmowid.Core.Terms
  alias Firmowid.Delegations
  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.RecommendationThresholds
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Ksef
  alias Firmowid.Payroll
  alias Firmowid.Taxes
  alias Firmowid.Timetracker
  alias FirmowidWeb.Billing.Utilities.Navigation, as: BillingNavigation
  alias FirmowidWeb.Billing.Utilities.Worksheet
  alias FirmowidWeb.Delegations.Utilities.DelegationPresentation
  alias FirmowidWeb.Delegations.Utilities.Navigation, as: DelegationNavigation
  alias FirmowidWeb.Inbox.Utilities.Navigation
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation
  alias FirmowidWeb.Management.Utilities.Navigation, as: ManagementNavigation
  alias FirmowidWeb.Settings.Utilities.Navigation, as: SettingsNavigation
  alias FirmowidWeb.Settings.Utilities.RegisterCheck
  alias FirmowidWeb.Settings.Utilities.TaxSettings
  alias FirmowidWeb.Terms.Utilities.Amendment
  alias FirmowidWeb.Timetracker.Utilities.LeavePresentation

  require Ash.Query

  @type tier :: :urgent | :people | :personal | :books | :info
  @type decision :: %{
          action: atom(),
          record_id: String.t(),
          label: String.t(),
          icon: String.t(),
          show_label?: boolean()
        }
  @type item :: %{
          optional(:decisions) => [decision()],
          optional(:date_range) => String.t(),
          optional(:days_late) => pos_integer(),
          optional(:amount) => String.t(),
          optional(:wrap_context?) => boolean(),
          optional(:differences) => [TaxSettings.difference()],
          optional(:action) => String.t(),
          optional(:href) => String.t(),
          optional(:terms_amendment) => [:accepted | :rejected],
          id: String.t(),
          tier: tier(),
          icon: String.t(),
          title: String.t(),
          context: String.t(),
          person: String.t() | nil
        }

  @doc """
  Items of one layer: the company's (`:company`) or the member's own (`:me`).
  Team approvals and integrations are for admins; books are for admins and
  accountants. Every role can see their own actionable items.
  """
  @spec items(:company | :me, Ash.Scope.t(), Organization.t(), Date.t()) :: [item()]
  def items(:company, %{actor: %{member: %{role: role}}} = scope, organization, today)
      when role in [:admin, :accountant] do
    recommendations =
      InvoiceMatching.recommendations(scope, RecommendationThresholds.high_threshold())

    overdue = overdue_invoice_items(scope, today, recommendations)

    attention_items(scope, organization) ++
      overdue ++
      late_expected_payment_items(scope, today) ++
      recommended_match_items(recommendations, overdue, scope) ++
      skipped_ksef_invoice_items(scope) ++ stripe_items(scope, today)
  end

  def items(:me, %{actor: %{member: %{id: member_id}}} = scope, _organization, today) do
    contract_items(member_id, scope) ++ personal_delegation_items(member_id, scope, today)
  end

  def items(_layer, _scope, _organization, _today), do: []

  @doc """
  The company items that need someone now (urgent and approvals), without the
  books. The sidebar counts these on every page, so they skip the invoice reads
  and take the organization the page already loaded.
  """
  @spec attention_items(Ash.Scope.t(), Organization.t()) :: [item()]
  def attention_items(%{actor: %{member: %{role: :admin}}} = scope, organization) do
    terms_items(scope, organization) ++
      plan_limit_items(organization) ++
      register_items(organization) ++
      ksef_items(scope) ++
      stripe_fetch_items(scope) ++
      tax_profile_items(scope, organization) ++
      bank_items(scope) ++
      vat_id_items(scope) ++
      leave_items(scope) ++ hours_change_items(scope) ++ company_delegation_items(scope)
  end

  def attention_items(_scope, _organization), do: []

  @doc """
  Splits items into those to show and those the company put aside
  (`Firmowid.Core.InboxSnooze`), each of the latter with its snooze.
  """
  @spec split_put_aside([item()], Ash.Scope.t()) :: {[item()], [{item(), InboxSnooze.t()}]}
  def split_put_aside([], _scope), do: {[], []}

  def split_put_aside(items, scope) do
    snoozes = Map.new(Core.list_inbox_snoozes!(scope: scope), &{&1.item_id, &1})

    {put_aside, shown} = Enum.split_with(items, &Map.has_key?(snoozes, &1.id))
    {shown, Enum.map(put_aside, &{&1, Map.fetch!(snoozes, &1.id)})}
  end

  @doc "Groups items by tier, keeping tier order."
  @spec by_tier([item()]) :: [{tier(), [item()]}]
  def by_tier(items) do
    for tier <- [:urgent, :info, :people, :personal, :books],
        tier_items = Enum.filter(items, &(&1.tier == tier)),
        tier_items != [],
        do: {tier, tier_items}
  end

  @doc "Human name of a tier."
  @spec tier_label(tier()) :: String.t()
  def tier_label(:urgent), do: pgettext("inbox tier", "Urgent")
  def tier_label(:people), do: pgettext("inbox tier", "Awaiting approval")
  def tier_label(:personal), do: pgettext("inbox tier", "To do")
  def tier_label(:books), do: pgettext("inbox tier", "Books")
  def tier_label(:info), do: pgettext("inbox tier", "KSeF sync")

  @doc "One-line explanation of a tier."
  @spec tier_hint(tier()) :: String.t()
  def tier_hint(:urgent), do: gettext("Something needs your urgent attention.")
  def tier_hint(:people), do: gettext("Someone on the team is waiting for your decision.")
  def tier_hint(:personal), do: gettext("Things waiting for you.")
  def tier_hint(:books), do: gettext("Payments to check.")

  def tier_hint(:info), do: gettext("Fetched from KSeF. These are complex documents, so it takes a moment.")

  # The owner decides on new legal texts on behalf of the company until they take effect, in
  # place, with the texts linked (`:terms_amendment` lists the choices left). From that day a
  # company without the owner's acceptance is held on the amendment's page instead (see
  # `Firmowid.Core.Terms`).
  defp terms_items(%{actor: %{id: user_id}} = scope, %Organization{owner_id: user_id} = organization) do
    with false <- Terms.in_effect?(),
         %{terms_accepted?: false, terms_decision: decision} <-
           Ash.load!(organization, [:terms_accepted?, :terms_decision], scope: scope) do
      [
        %{
          id: "terms-#{Terms.version()}",
          tier: :urgent,
          icon: "scroll-text",
          title: gettext("New terms from %{date}", date: Amendment.effective_date()),
          context: terms_context(decision),
          person: nil,
          wrap_context?: true,
          terms_amendment: if(decision == :rejected, do: [:accepted], else: [:accepted, :rejected])
        }
      ]
    else
      _in_effect_or_accepted -> []
    end
  end

  defp terms_items(_scope, _organization), do: []

  defp terms_context(:rejected),
    do: gettext("You did not accept them. From that day, working in Firmowid will require accepting them.")

  defp terms_context(nil),
    do:
      gettext(
        "The assistant moves to Claude and will remember your conversations. Accept them by then to keep using Firmowid."
      )

  # Usage is counted only while a decision day is set. Nothing once the usage
  # fits the plan again, until the scheduled check ends the decision.
  defp plan_limit_items(%Organization{plan_limit_decision_on: nil}), do: []

  defp plan_limit_items(%Organization{billing_plan: plan} = organization) do
    usage = PlanLimits.usage(organization)

    case PlanCatalog.exceeded(usage, plan) do
      [] ->
        []

      [limited | _others] ->
        [
          %{
            id: "plan-limit-#{organization.plan_limit_decision_on}",
            tier: :urgent,
            icon: "gauge",
            title: gettext("Above the %{plan} plan", plan: Worksheet.plan_label(plan)),
            context:
              gettext("%{label}: %{count}, the plan includes %{limit}",
                label: Worksheet.limited_label(limited),
                count: usage[limited],
                limit: PlanCatalog.plan!(plan).limits[limited]
              ),
            person: nil,
            action: gettext("Choose now"),
            href: BillingNavigation.plan_limit_path()
          }
        ]
    end
  end

  defp ksef_items(scope) do
    case Ksef.connection_status(scope: scope) do
      {:ok, %{status: status}} when status in [:disconnected, :expired] ->
        [
          %{
            id: "ksef-#{status}",
            tier: :urgent,
            icon: "unplug",
            title:
              if(status == :expired,
                do: gettext("The KSeF connection has expired"),
                else: gettext("KSeF is not connected")
              ),
            context:
              gettext(
                "Until it is connected, you cannot issue invoices to companies, and cost invoices do not arrive on their own."
              ),
            person: nil,
            action: gettext("Connect"),
            href: SettingsNavigation.canonical_path(:ksef)
          }
        ]

      {:ok, _connected} ->
        []
    end
  end

  # Payments to the tax office and ZUS are calculated from the legal form and the
  # current year's tax settings, so either one missing blocks them. Synced transfers
  # that contradict the saved settings wait for a confirmation.
  defp tax_profile_items(scope, organization) do
    # The year turns at Polish midnight, as in the taxes card.
    year = Firmowid.LocalDate.today().year

    tax_year =
      organization.legal_form &&
        List.first(Taxes.list_tax_years!(%{year: year}, scope: scope, load: [:partners]))

    cond do
      is_nil(tax_year) ->
        [
          tax_profile_item(
            "tax-profile-#{year}-missing",
            gettext("Fill in taxes and ZUS for %{year}", year: year),
            gettext(
              "Without the legal form and how the company is taxed we cannot calculate the payments to the tax office and ZUS."
            ),
            gettext("Fill in")
          )
        ]

      suggestions = pending_tax_suggestions(year, tax_year, organization, scope) ->
        differences = TaxSettings.differences(suggestions, tax_year)

        [
          tax_profile_item(
            "tax-profile-#{year}-suggestions",
            gettext("Confirm taxes and ZUS for %{year}", year: year),
            suggestions_context(differences),
            gettext("Check"),
            differences
          )
        ]

      true ->
        []
    end
  end

  defp pending_tax_suggestions(year, tax_year, organization, scope) do
    suggestions =
      year
      |> Taxes.suggest_tax_settings!(scope: scope)
      |> Taxes.pending_suggestions(tax_year, organization)

    if suggestions != [], do: suggestions
  end

  # Names what the transfers indicate against what is saved; settings the year lacks, which the
  # card only prefills, give the general sentence. The row shows the `differences` themselves;
  # the sentence is what the search reads.
  defp suggestions_context([]), do: gettext("New transactions suggest settings that are not saved yet.")

  defp suggestions_context(differences) do
    gettext("New transactions suggest different settings than the saved ones.") <>
      " " <> TaxSettings.summary(differences)
  end

  defp tax_profile_item(id, title, context, action, differences \\ []) do
    %{
      id: id,
      tier: :urgent,
      icon: "clipboard-list",
      title: title,
      context: context,
      person: nil,
      action: action,
      # The settings and values it names must not end in an ellipsis.
      wrap_context?: true,
      differences: differences,
      href: SettingsNavigation.canonical_path(:organization) <> "#podatki"
    }
  end

  # The id names the contradiction, so a different one counts as a new item.
  defp register_items(organization) do
    case NipCheck.mismatch(organization) do
      nil ->
        []

      mismatch ->
        [
          %{
            id: "register-#{mismatch}",
            tier: :urgent,
            icon: "id-card",
            title: gettext("Company details differ from the registers"),
            context: RegisterCheck.problem(organization),
            person: nil,
            action: gettext("Check the company details"),
            # Lands on the message under the detail it concerns.
            href: SettingsNavigation.canonical_path(:organization) <> "#rejestry"
          }
        ]
    end
  end

  defp vat_id_items(scope) do
    %{vat_id_statuses: [:invalid, :inactive, :closed]}
    |> Invoicing.list_counterparties!(scope: scope, load: [:display_label])
    |> Enum.map(fn counterparty ->
      %{
        id: "vat-id-#{counterparty.id}-#{counterparty.vat_id_status}",
        tier: :urgent,
        icon: "id-card",
        title: vat_id_title(counterparty),
        context: vat_id_context(counterparty),
        person: nil,
        action: gettext("Check the counterparty"),
        href: ManagementNavigation.counterparty_edit_path(counterparty.id)
      }
    end)
  end

  defp vat_id_title(%{vat_id_status: :closed} = counterparty),
    do: gettext("%{counterparty}: NIP to check", counterparty: counterparty.display_label)

  defp vat_id_title(counterparty),
    do: gettext("%{counterparty}: EU VAT number to check", counterparty: counterparty.display_label)

  defp vat_id_context(%{
         vat_id_status: :closed,
         nip_registers: %{krs: :struck_off},
         tax_id: tax_id,
         vat_id_checked_at: checked_at
       }),
       do:
         gettext("KRS showed the company with NIP %{number} as struck off on %{date}.",
           number: tax_id,
           date: Calendar.strftime(checked_at, "%d.%m")
         )

  defp vat_id_context(%{
         vat_id_status: :closed,
         nip_registers: %{gus: :closed},
         tax_id: tax_id,
         vat_id_checked_at: checked_at
       }),
       do:
         gettext("The GUS REGON register showed the business with NIP %{number} as closed on %{date}.",
           number: tax_id,
           date: Calendar.strftime(checked_at, "%d.%m")
         )

  defp vat_id_context(%{vat_id_status: :closed, tax_id: tax_id, vat_id_checked_at: checked_at}),
    do:
      gettext("CEIDG showed the business with NIP %{number} as deregistered on %{date}.",
        number: tax_id,
        date: Calendar.strftime(checked_at, "%d.%m")
      )

  defp vat_id_context(%{vat_id_status: :invalid, tax_id: tax_id}),
    do: gettext("%{number} does not match the VAT number format of its country.", number: tax_id)

  defp vat_id_context(%{vat_id_status: :inactive, tax_id: tax_id, vat_id_checked_at: checked_at}),
    do:
      gettext("VIES did not confirm %{number} on %{date}.", number: tax_id, date: Calendar.strftime(checked_at, "%d.%m"))

  defp bank_items(scope) do
    [scope: scope, query: [filter: [sync_stopped?: true]], load: [:latest_successful_sync_at]]
    |> Finances.list_bank_accounts!()
    |> Enum.map(fn account ->
      %{
        id: "bank-#{account.id}",
        tier: :urgent,
        icon: "landmark",
        title:
          gettext("%{account}: synchronization stopped",
            account: account.name || account.institution_name
          ),
        context: last_sync_context(account.latest_successful_sync_at),
        person: nil,
        action: gettext("Renew consent"),
        href: SettingsNavigation.canonical_path(:bank_accounts)
      }
    end)
  end

  defp last_sync_context(nil), do: gettext("No transactions have been fetched from this account yet.")

  defp last_sync_context(at) do
    gettext("Transactions were last fetched on %{date}.", date: Calendar.strftime(at, "%d.%m"))
  end

  defp leave_items(scope) do
    %{status: :pending}
    |> Timetracker.list_leave_requests!(scope: scope, load: [member: [:display_name]])
    |> Enum.map(fn request ->
      days = Date.diff(request.ends_on, request.starts_on) + 1

      put_employee_href(
        %{
          id: "leave-#{request.id}",
          tier: :people,
          icon: "calendar-days",
          title: gettext("Leave request"),
          date_range: "#{Calendar.strftime(request.starts_on, "%d.%m")}–#{Calendar.strftime(request.ends_on, "%d.%m")}",
          context:
            Enum.join(
              [
                LeavePresentation.reason_label(request.reason),
                ngettext("%{count} calendar day", "%{count} calendar days", days)
              ],
              " · "
            ),
          person: request.member.display_name,
          action: gettext("Review"),
          decisions: leave_decisions(request)
        },
        request.member.id,
        &Navigation.employee_leaves_path/1
      )
    end)
  end

  defp leave_decisions(request) do
    accept = %{
      action: :accept_leave_request,
      record_id: request.id,
      label: pgettext("inbox decision", "Accept"),
      icon: "check",
      show_label?: true
    }

    decline = %{
      action: :decline_leave_request,
      record_id: request.id,
      label: gettext("Reject"),
      icon: "x",
      show_label?: false
    }

    if request.category == :leave, do: [accept, decline], else: [accept]
  end

  defp contract_items(member_id, scope) do
    case Payroll.load_pending_contract(member_id, scope: scope) do
      {:ok, nil} ->
        []

      {:ok, contract} ->
        [
          %{
            id: "contract-#{contract.id}",
            tier: :personal,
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

  defp hours_change_items(scope) do
    %{pending_change?: true}
    |> Timetracker.list_hours_records!(scope: scope, load: [member: [:display_name]])
    |> Enum.map(fn record ->
      month = Date.new!(record.year, record.month, 1)

      put_employee_href(
        %{
          id: "hours-change-#{record.id}",
          tier: :people,
          icon: "clipboard-list",
          title:
            gettext("Timesheet change request, %{month}",
              month: Calendar.strftime(month, "%m.%Y")
            ),
          context: record.change_request_reason,
          person: record.member.display_name,
          action: gettext("Review")
        },
        record.member_id,
        fn member_id ->
          ManagementNavigation.employee_path(member_id, %{miesiac: month})
        end
      )
    end)
  end

  defp company_delegation_items(scope) do
    %{statuses: [:pending, :submitted]}
    |> Delegations.list_delegations!(scope: scope, load: [member: [:display_name]])
    |> Enum.map(fn trip ->
      put_employee_href(
        %{
          id: "delegation-#{trip.id}-#{trip.status}",
          tier: :people,
          icon: "plane",
          title: delegation_title(trip),
          context: trip.title,
          person: trip.member.display_name,
          action: gettext("Review")
        },
        trip.member_id,
        fn member_id ->
          ManagementNavigation.employee_delegation_path(member_id, trip.reference)
        end
      )
    end)
  end

  defp put_employee_href(item, member_id, path), do: Map.put(item, :href, path.(member_id))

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

    # The trip's dates lead the meta line, where company items name the person.
    Enum.map(finished ++ unsigned, fn trip ->
      %{
        id: "delegation-#{trip.id}-#{trip.status}",
        tier: :personal,
        icon: "plane",
        title: gettext("Business trip settlement: %{title}", title: trip.title),
        context: settlement_step(trip),
        person: DelegationPresentation.format_range(trip.start_date, trip.end_date),
        action: if(trip.status == :awaiting_signature, do: gettext("Sign"), else: gettext("Settle")),
        href: DelegationNavigation.show_path(trip.reference)
      }
    end)
  end

  # A business trip is settled within 14 days of its end (§ 5 of the business
  # travel regulation under art. 77⁵ of the Labour Code).
  defp settlement_step(%{status: :awaiting_signature}), do: gettext("waiting for your signature")

  defp settlement_step(trip) do
    gettext("settle by %{date}",
      date: trip.end_date |> Date.add(14) |> Calendar.strftime("%d.%m")
    )
  end

  defp delegation_title(%{status: :pending}), do: gettext("Business trip order awaiting approval")

  defp delegation_title(%{status: :submitted}), do: gettext("Business trip settlement awaiting review")

  # An overdue invoice with a recommended payment offers to confirm it in its own row.
  defp overdue_invoice_items(scope, today, recommendations) do
    recommended =
      Map.new(recommendations, fn {invoice, transaction, _score} -> {invoice.id, transaction} end)

    sales =
      Invoicing.list_sales_invoices!(
        %{overdue_on: today, submission: :confirmed},
        query: Ash.Query.filter(SalesInvoice, do: SalesInvoice.payable_filter()),
        scope: scope,
        load: [:effective_due_date, :effective_amount_due, :effective_buyer_display_name_label]
      )

    costs =
      Invoicing.list_cost_invoices!(
        %{overdue_on: today, merge_corrections: true},
        scope: scope,
        load: [
          :effective_due_date,
          :effective_amount,
          :effective_seller_display_name,
          :effective_seller,
          :latest_correction_invoice
        ]
      )

    Enum.sort_by(
      Enum.map(sales, &overdue_invoice_item(&1, :sales, today, recommended[&1.id])) ++
        Enum.map(costs, &overdue_invoice_item(&1, :cost, today, recommended[&1.id])),
      & &1.due_date,
      Date
    )
  end

  # A sales invoice's buyer owes its amount due, which its charges and deductions adjust.
  defp overdue_amount(invoice, :sales), do: invoice.effective_amount_due
  defp overdue_amount(invoice, :cost), do: invoice.effective_amount

  defp overdue_invoice_item(invoice, side, today, nil) do
    %{
      id: "overdue-#{side}-#{invoice.id}",
      tier: :books,
      side: side,
      due_date: invoice.effective_due_date,
      days_late: Date.diff(today, invoice.effective_due_date),
      icon: "file-chart-column",
      title: overdue_invoice_title(invoice, side),
      amount: Money.to_string!(Money.abs(overdue_amount(invoice, side)), minimum_grouping_digits: 1),
      context: gettext("due %{date}", date: Calendar.strftime(invoice.effective_due_date, "%d.%m.%Y")),
      person: invoice |> counterparty_name(side) |> short_legal_forms(),
      action: gettext("Review"),
      href: invoice_show_path(invoice, side)
    }
  end

  # With a payment to confirm the row is a new stage, which putting the overdue invoice aside
  # does not hide.
  defp overdue_invoice_item(invoice, side, today, transaction) do
    invoice
    |> overdue_invoice_item(side, today, nil)
    |> Map.merge(%{
      id: overdue_match_id(invoice, side, transaction),
      context: transfer_context(transaction),
      decisions: [confirm_match_decision(invoice, side, transaction)]
    })
  end

  # A payout can take a few days to reach the account, so an expected payment is late only
  # after three days without its bank transaction.
  @expected_payment_grace_days 3

  defp late_expected_payment_items(scope, today) do
    %{fulfilled: false, date_to: Date.add(today, -@expected_payment_grace_days)}
    |> Finances.list_expected_transactions!(scope: scope, load: [:sales_invoices])
    |> Enum.sort_by(& &1.date, Date)
    |> Enum.map(fn expected ->
      %{
        id: "expected-#{expected.id}",
        tier: :books,
        # Income waits on the sales side of the books, an expense on the cost side.
        side: if(Money.positive?(expected.amount), do: :sales, else: :cost),
        days_late: Date.diff(today, expected.date),
        icon: "landmark",
        title:
          gettext("Expected payment has not arrived: %{description}",
            description: expected.description
          ),
        amount: Money.to_string!(Money.abs(expected.amount), minimum_grouping_digits: 1),
        context: gettext("expected %{date}", date: Calendar.strftime(expected.date, "%d.%m.%Y")),
        person: short_legal_forms(expected.counterparty_name),
        action: gettext("Review"),
        href:
          case expected.sales_invoices do
            [invoice | _] -> InvoicingNavigation.sales_invoice_show_path(invoice)
            [] -> InvoicingNavigation.transactions_list_path()
          end
      }
    end)
  end

  # A busy company can have hundreds of unmatched entries, so the inbox shows only the payments
  # the invoice page would recommend, and of those only the surest: with more of them the bar
  # rises to the score of the last one that fits.
  @recommended_matches_limit 10

  defp overdue_match_id(invoice, side, transaction), do: "overdue-#{side}-#{invoice.id}-#{transaction.id}"

  # Overdue invoices offer theirs in their own rows, which show anyway, so the limit leaves them
  # out. Those put aside keep their places in the put-aside list without taking any of the limit.
  defp recommended_match_items(recommendations, overdue, scope) do
    overdue_ids = MapSet.new(overdue, & &1.id)
    put_aside = MapSet.new(Core.list_inbox_snoozes!(scope: scope), & &1.item_id)

    items =
      for {invoice, transaction, _score} <- recommendations,
          side = if(match?(%CostInvoice{}, invoice), do: :cost, else: :sales),
          not MapSet.member?(overdue_ids, overdue_match_id(invoice, side, transaction)) do
        recommended_match_item(invoice, side, transaction)
      end

    {aside, open} = Enum.split_with(items, &MapSet.member?(put_aside, &1.id))

    Enum.take(open, @recommended_matches_limit) ++ aside
  end

  defp recommended_match_item(invoice, side, transaction) do
    %{
      id: "match-#{invoice.id}-#{transaction.id}",
      tier: :books,
      side: side,
      icon: "file-chart-column",
      title: gettext("Invoice %{number}", number: invoice_number(invoice, side)),
      context: transfer_context(transaction),
      person: invoice |> counterparty_name(side) |> short_legal_forms(),
      action: gettext("Review"),
      href: invoice_show_path(invoice, side),
      decisions: [confirm_match_decision(invoice, side, transaction)]
    }
  end

  defp transfer_context(transaction) do
    gettext("transfer of %{amount} from %{date}",
      amount: Money.to_string!(Money.abs(transaction.amount), minimum_grouping_digits: 1),
      date: Calendar.strftime(transaction.booking_date, "%d.%m.%Y")
    )
  end

  defp confirm_match_decision(invoice, side, transaction) do
    %{
      action: :confirm_match,
      record_id: "#{side}:#{invoice.id}:#{transaction.id}",
      label: gettext("Confirm"),
      icon: "check",
      show_label?: true
    }
  end

  defp invoice_number(invoice, :sales), do: invoice.invoice_number
  defp invoice_number(invoice, :cost), do: invoice.invoice_identifier || invoice.id

  defp invoice_show_path(invoice, :sales), do: InvoicingNavigation.sales_invoice_show_path(invoice)

  defp invoice_show_path(invoice, :cost), do: InvoicingNavigation.cost_invoice_show_path(invoice)

  defp counterparty_name(invoice, :sales), do: invoice.effective_buyer_display_name_label

  defp counterparty_name(invoice, :cost), do: invoice.effective_seller_display_name || invoice.effective_seller

  # Spelled out in the registers, legal forms take most of a narrow line:
  # "ACME SPÓŁKA Z OGRANICZONĄ ODPOWIEDZIALNOŚCIĄ" reads "ACME sp. z o.o.",
  # the name itself keeps its case. Longer forms come first, as they contain
  # the shorter ones.
  defp short_legal_forms(nil), do: nil

  # sobelow_skip ["DOS.Regex"]
  # Patterns are built from the literal legal forms below, not user input.
  defp short_legal_forms(name) do
    Enum.reduce(
      [
        {"prosta spółka akcyjna", "P.S.A."},
        {"spółka z ograniczoną odpowiedzialnością", "sp. z o.o."},
        {"spółka komandytowo-akcyjna", "S.K.A."},
        {"spółka komandytowa", "sp.k."},
        {"spółka jawna", "sp.j."},
        {"spółka partnerska", "sp.p."},
        {"spółka akcyjna", "S.A."},
        {"spółka cywilna", "s.c."}
      ],
      name,
      fn {form, short}, name ->
        String.replace(name, Regex.compile!("(?<!\\p{L})#{form}(?!\\p{L})", "iu"), short)
      end
    )
  end

  defp overdue_invoice_title(invoice, :sales),
    do: gettext("Overdue sales invoice %{number}", number: invoice.invoice_number)

  # The amount, term and seller come from the corrections (`CostInvoice.effective_*`), so the
  # title names the latest one next to the corrected invoice that payments are matched to.
  defp overdue_invoice_title(%{latest_correction_invoice: %{} = correction} = invoice, :cost) do
    gettext("Overdue cost invoice %{number} after correction %{correction}",
      number: invoice.invoice_identifier || invoice.id,
      correction: correction.invoice_identifier
    )
  end

  defp overdue_invoice_title(invoice, :cost),
    do: gettext("Overdue cost invoice %{number}", number: invoice.invoice_identifier || invoice.id)

  # A sales invoice issued outside Firmowid that the KSeF import could not record yet
  # (`Firmowid.Invoicing.SkippedKsefSalesInvoice`). Engineers get the cause and the
  # item goes away once a later import records the invoice, so it only tells the company that
  # the invoice arrived and is still being processed.
  defp skipped_ksef_invoice_items(scope) do
    [scope: scope]
    |> Invoicing.list_skipped_ksef_sales_invoices!()
    |> Enum.map(fn invoice ->
      %{
        id: "ksef-skipped-#{invoice.id}",
        tier: :info,
        icon: "file-clock",
        # Its number, amount and buyer tell the company which invoice it is.
        title:
          Enum.join(
            [
              invoice.invoice_number,
              invoice.currency |> Money.new(invoice.gross_total) |> Money.to_string!()
            ],
            " · "
          ),
        context:
          gettext("from %{date} · processing, appears soon",
            date: Calendar.strftime(invoice.issue_date, "%d.%m.%Y")
          ),
        person: invoice.buyer_name
      }
    end)
  end

  # Every unresolved Stripe problem is listed; a thousand is more than a company leaves open.
  @stripe_problems_limit 1000

  # The Stripe payments without an invoice and refunds without a correction, and for a week each
  # correction the integration issued, to look over; each stays until the company puts it aside.
  defp stripe_items(scope, today) do
    payments =
      Invoicing.list_stripe_payments!(
        scope: scope,
        query: [filter: [status: [in: [:untaxed, :failed]]]],
        page: [limit: @stripe_problems_limit]
      ).results

    refunds =
      Invoicing.list_stripe_refunds!(
        scope: scope,
        query: [filter: [status: [in: [:manual, :failed]]]],
        load: [stripe_payment: [:sales_invoice]],
        page: [limit: @stripe_problems_limit]
      ).results

    # A corrected refund is written last when its correction is issued, so `updated_at` is when
    # the integration corrected it.
    corrections =
      Invoicing.list_stripe_refunds!(
        scope: scope,
        query: [
          filter: [
            status: :corrected,
            updated_at: [greater_than: DateTime.new!(Date.add(today, -7), ~T[00:00:00])]
          ]
        ],
        load: [stripe_payment: [:sales_invoice]],
        page: [limit: 50]
      ).results

    Enum.map(payments, &stripe_payment_item/1) ++
      Enum.map(refunds ++ corrections, &stripe_refund_item/1)
  end

  # Firmowid cannot read the payments: no new payment gets its invoice until a check succeeds.
  defp stripe_fetch_items(scope) do
    case Invoicing.get_stripe_connection!(scope: scope) do
      %{fetch_error: error} = connection when is_binary(error) ->
        [
          %{
            id: "stripe-fetch-#{DateTime.to_unix(connection.fetch_failed_at)}",
            tier: :urgent,
            icon: "credit-card",
            title: gettext("Firmowid cannot read payments from Stripe"),
            context:
              gettext("since %{time}; new payments wait for their invoices",
                time:
                  connection.fetch_failed_at
                  |> DateTime.shift_zone!("Europe/Warsaw")
                  |> Calendar.strftime("%d.%m.%Y, %H:%M")
              ),
            person: nil,
            action: gettext("Review"),
            href: SettingsNavigation.stripe_history_path(:all, "stripe-fetch-error")
          }
        ]

      _connection_or_nil ->
        []
    end
  end

  defp stripe_payment_item(payment) do
    %{
      id: "stripe-payment-#{payment.id}-#{payment.status}",
      tier: :personal,
      icon: "credit-card",
      title: gettext("Stripe payment of %{amount} without an invoice", amount: stripe_amount(payment)),
      context: stripe_payment_problem(payment.status),
      person: nil,
      action: gettext("Review"),
      href: SettingsNavigation.stripe_history_path(:problems, "platnosc-#{payment.id}")
    }
  end

  defp stripe_payment_problem(:untaxed),
    do: gettext("no invoice: Stripe charged no VAT, set the tax in Stripe and issue it by hand")

  defp stripe_payment_problem(:failed),
    do: gettext("the invoice could not be issued: fix the cause in Stripe and issue it again, or issue it by hand")

  defp stripe_refund_item(%{status: :corrected} = refund) do
    %{
      id: "stripe-correction-#{refund.id}",
      tier: :personal,
      icon: "credit-card",
      title:
        gettext("Correction %{number} after a Stripe refund",
          number: refund.sales_invoice.invoice_number
        ),
      context:
        gettext("refunded %{amount} on %{date}",
          amount: stripe_amount(refund),
          date: Calendar.strftime(refund.refunded_at, "%d.%m.%Y")
        ),
      person: stripe_buyer(refund.stripe_payment),
      action: gettext("Review"),
      href: InvoicingNavigation.sales_invoice_show_path(refund.sales_invoice)
    }
  end

  defp stripe_refund_item(refund) do
    %{
      id: "stripe-refund-#{refund.id}-#{refund.status}",
      tier: :personal,
      icon: "credit-card",
      title: gettext("Stripe refund of %{amount} without a correction", amount: stripe_amount(refund)),
      context: stripe_refund_problem(refund),
      person: stripe_buyer(refund.stripe_payment),
      action: gettext("Review"),
      href: SettingsNavigation.stripe_history_path(:problems, "zwrot-#{refund.id}")
    }
  end

  defp stripe_refund_problem(%{status: :failed}),
    do: gettext("the correction could not be issued, correct the invoice by hand")

  defp stripe_refund_problem(%{manual_reason: :no_invoice}),
    do: gettext("correct the invoice by hand: Firmowid did not issue it")

  defp stripe_refund_problem(%{manual_reason: :no_credit_note}),
    do: gettext("correct the invoice by hand: Stripe does not say which lines went back without a credit note")

  defp stripe_refund_problem(%{manual_reason: :credit_note_lines}),
    do: gettext("correct the invoice by hand: the credit note has lines the invoice does not have")

  defp stripe_refund_problem(%{manual_reason: :advance_invoice}),
    do: gettext("correct the invoice by hand: Firmowid does not correct advance invoices")

  # The row's `:amount` belongs to overdue invoices, with their days late, so the title names it.
  defp stripe_amount(record),
    do: record.currency |> Money.new(record.amount) |> Money.to_string!(minimum_grouping_digits: 1)

  defp stripe_buyer(%{sales_invoice: %{buyer_display_name: name}}), do: short_legal_forms(name)
  defp stripe_buyer(_payment), do: nil

  @doc """
  Income and costs of `today`'s whole month, the same totals the analysis
  shows for it, for admins and accountants, who see the company's finances;
  nothing for others.
  """
  @spec month(Ash.Scope.t(), Date.t()) :: [
          %{label: String.t(), value: String.t(), side: :sales | :cost}
        ]
  def month(%{actor: %{member: %{role: role}}} = scope, today) when role in [:admin, :accountant] do
    totals =
      Analysis.get_organization_totals(
        Date.beginning_of_month(today),
        Date.end_of_month(today),
        [],
        scope
      )

    [
      %{label: gettext("Income"), value: pln(totals.total_income), side: :sales},
      %{label: gettext("Costs"), value: pln(totals.total_expenses), side: :cost}
    ]
  end

  def month(_scope, _today), do: []

  # Grouped from four digits on, "7 011 zł", though Polish CLDR starts at five.
  defp pln(amount),
    do: Money.to_string!(Money.new(:PLN, Decimal.abs(amount)), fractional_digits: 0, minimum_grouping_digits: 1)

  @doc """
  A day as the inbox names it: "śr 18.11", with the year once it is another
  one, "wt 9.02.2027". The abbreviated weekday loses its dot ("śr." in CLDR).
  """
  @spec short_date(Date.t(), Date.t()) :: String.t()
  def short_date(date, today) do
    format = if date.year == today.year, do: "d.MM", else: "d.MM.y"
    weekday = date |> Firmowid.Cldr.Date.to_string!(format: "EEE") |> String.trim_trailing(".")

    "#{weekday} #{Firmowid.Cldr.Date.to_string!(date, format: format)}"
  end
end
