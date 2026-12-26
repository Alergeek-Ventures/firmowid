defmodule FirmowidWeb.Inbox.Utilities.Queue.Settings do
  @moduledoc """
  What the company has to decide or correct about itself and its counterparties: new terms, its plan,
  its details in the registers, its taxes and its counterparties' tax numbers.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Billing.PlanLimits
  alias Firmowid.Core.Organization
  alias Firmowid.Core.Organization.NipCheck
  alias Firmowid.Core.Terms
  alias Firmowid.Invoicing
  alias Firmowid.LocalDate
  alias Firmowid.Taxes
  alias FirmowidWeb.Billing.Utilities.Navigation, as: BillingNavigation
  alias FirmowidWeb.Billing.Utilities.Worksheet
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Management.Utilities.Navigation, as: ManagementNavigation
  alias FirmowidWeb.Settings.Utilities.Navigation, as: SettingsNavigation
  alias FirmowidWeb.Settings.Utilities.RegisterCheck
  alias FirmowidWeb.Settings.Utilities.TaxSettings
  alias FirmowidWeb.Terms.Utilities.Amendment

  @doc "The decisions and corrections that wait for an admin; new terms only for the owner."
  @spec items(Ash.Scope.t(), Organization.t(), Date.t()) :: [Item.t()]
  def items(scope, organization, today) do
    terms_items(scope, organization, today) ++
      plan_limit_items(organization, today) ++
      register_items(organization) ++
      tax_profile_items(scope, organization) ++
      vat_id_items(scope)
  end

  # The owner decides on new legal texts on behalf of the company until they take effect, in
  # place, with the texts linked (`:terms_amendment` lists the choices left). From that day a
  # company without the owner's acceptance is held on the amendment's page instead (see
  # `Firmowid.Core.Terms`).
  defp terms_items(%{actor: %{id: user_id}} = scope, %Organization{owner_id: user_id} = organization, today) do
    with false <- Terms.in_effect?(),
         %{terms_accepted?: false, terms_decision: decision} <-
           Ash.load!(organization, [:terms_accepted?, :terms_decision], scope: scope) do
      [
        %{
          id: "terms-#{Terms.version()}",
          section: Item.section_by_due(Terms.effective_on(), today),
          category: :settings,
          permanent?: true,
          due_on: Terms.effective_on(),
          icon: "scroll-text",
          title: gettext("New terms from %{date}", date: Amendment.effective_date()),
          context: terms_context(decision),
          person: nil,
          action: gettext("Choose"),
          terms_amendment: if(decision == :rejected, do: [:accepted], else: [:accepted, :rejected])
        }
      ]
    else
      _in_effect_or_accepted -> []
    end
  end

  defp terms_items(_scope, _organization, _today), do: []

  defp terms_context(:rejected),
    do: gettext("You did not accept them. From that day, working in Firmowid will require accepting them.")

  defp terms_context(nil),
    do:
      gettext(
        "The Privacy Policy changes: when you check an account before paying, the VAT white list will also receive its number, and the AI tools without an account get rules of their own. Accept the changes by then to keep using Firmowid."
      )

  # Usage is counted only while a decision day is set. Nothing once the usage
  # fits the plan again, until the scheduled check ends the decision.
  defp plan_limit_items(%Organization{plan_limit_decision_on: nil}, _today), do: []

  defp plan_limit_items(%Organization{billing_plan: plan} = organization, today) do
    usage = PlanLimits.usage(organization)

    case PlanCatalog.exceeded(usage, plan) do
      [] ->
        []

      [limited | _others] ->
        [
          %{
            id: "plan-limit-#{organization.plan_limit_decision_on}",
            section: Item.section_by_due(organization.plan_limit_decision_on, today),
            category: :settings,
            permanent?: true,
            due_on: organization.plan_limit_decision_on,
            icon: "gauge",
            title: gettext("Above the %{plan} plan", plan: Worksheet.plan_label(plan)),
            context:
              gettext("%{label}: %{count}, the plan includes %{limit}",
                label: Worksheet.limited_label(limited),
                count: usage[limited],
                limit: PlanCatalog.plan!(plan).limits[limited]
              ),
            person: nil,
            action: gettext("Choose"),
            href: BillingNavigation.plan_limit_path()
          }
        ]
    end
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
            section: :today,
            category: :settings,
            permanent?: true,
            icon: "id-card",
            title: gettext("Company details differ from the registers"),
            context: RegisterCheck.problem(organization),
            person: nil,
            action: gettext("Check"),
            # Lands on the message under the detail it concerns.
            href: SettingsNavigation.canonical_path(:organization) <> "#rejestry"
          }
        ]
    end
  end

  # Payments to the tax office and ZUS are calculated from the legal form and the
  # current year's tax settings, so either one missing blocks them. Synced transfers
  # that contradict the saved settings wait for a confirmation.
  defp tax_profile_items(scope, organization) do
    # The year turns at Polish midnight, as in the taxes card.
    year = LocalDate.today().year

    tax_year =
      organization.legal_form &&
        List.first(Taxes.list_tax_years!(%{year: year}, scope: scope, load: [:partners]))

    cond do
      is_nil(tax_year) ->
        [missing_tax_year_item(year, repeatable_tax_year(year - 1, organization, scope))]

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

  defp missing_tax_year_item(year, nil) do
    tax_profile_item(
      "tax-profile-#{year}-missing",
      gettext("Fill in taxes and ZUS for %{year}", year: year),
      gettext(
        "Without the legal form and how the company is taxed we cannot calculate the payments to the tax office and ZUS."
      ),
      gettext("Fill in")
    )
  end

  # The open row lists what the button saves for the new year.
  defp missing_tax_year_item(year, previous) do
    %{
      id: "tax-profile-#{year}-missing",
      section: :today,
      category: :settings,
      permanent?: true,
      icon: "clipboard-list",
      title: gettext("Fill in taxes and ZUS for %{year}", year: year),
      context: nil,
      person: nil,
      facts: TaxSettings.facts(previous),
      page: %{label: gettext("Change"), href: tax_card_path()},
      decisions: [
        %{
          action: :repeat_tax_year,
          record_id: to_string(previous.year),
          label: gettext("Keep as in %{year}", year: previous.year),
          row_label: pgettext("inbox row", "As in %{year}", year: previous.year),
          primary?: true
        }
      ]
    }
  end

  # The year, when its settings may hold for the next one too: transfers that contradict them, of
  # that year or already of the next, call for a look at the card.
  defp repeatable_tax_year(year, organization, scope) do
    with [tax_year] <-
           Taxes.list_tax_years!(%{year: year},
             scope: scope,
             load: [:legal_form, partners: [member: [:display_name]]]
           ),
         true <- Taxes.repeatable?(tax_year, scope),
         false <-
           Enum.any?(
             [year, year + 1],
             &pending_tax_suggestions(&1, tax_year, organization, scope)
           ) do
      tax_year
    else
      _missing_or_to_check -> nil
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
      section: :today,
      category: :settings,
      permanent?: true,
      icon: "clipboard-list",
      title: title,
      context: context,
      person: nil,
      action: action,
      differences: differences,
      href: tax_card_path()
    }
  end

  defp tax_card_path, do: SettingsNavigation.canonical_path(:organization) <> "#podatki"

  defp vat_id_items(scope) do
    %{vat_id_statuses: [:invalid, :inactive, :closed]}
    |> Invoicing.list_counterparties!(scope: scope, load: [:display_label])
    |> Enum.map(fn counterparty ->
      %{
        id: "vat-id-#{counterparty.id}-#{counterparty.vat_id_status}",
        section: :today,
        category: :settings,
        permanent?: true,
        icon: "id-card",
        title: vat_id_title(counterparty),
        context: vat_id_context(counterparty),
        person: nil,
        action: gettext("Check"),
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
end
