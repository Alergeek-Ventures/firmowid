defmodule Firmowid.Guidance.Emails.Analysis do
  @moduledoc """
  The email that introduces the Analysis (`Firmowid.Analysis.IntroductionEmail`) to the
  members who can open it (admins, accounting and invoicing), twenty-one days after the
  organization was created.

  Its variant follows what the organization connected: without KSeF it leads to connecting
  KSeF, with KSeF but without a bank account connected through the bank it leads to
  connecting the account. With both it shows the strip of this year's closed months, as
  the Analysis opens by default, or of last year's while this year has none yet (in
  January, or for a company whose closed months are all last year), read as the
  highest-ranked of these members reads it, worded for a profit or a loss; before the first
  closed month with income and costs it shows an example and says the Analysis counts the
  company once a month closes.

  While entries of that year still wait for a category, it queues their classification, as
  opening the Analysis does, and waits, so the strip does not show them uncategorized;
  after `@max_waits` it sends what there is.
  """
  @behaviour Firmowid.Guidance.Email

  alias Firmowid.Analysis
  alias Firmowid.Analysis.CategoryReview
  alias Firmowid.Analysis.IntroductionEmail
  alias Firmowid.Core.UserRole
  alias Firmowid.Finances
  alias Firmowid.Guidance
  alias Firmowid.Ksef
  alias Firmowid.LocalDate
  alias Firmowid.Mailer.Letter
  alias Firmowid.Scope
  alias FirmowidWeb.Analysis.Components.PeriodDetails
  alias FirmowidWeb.Analysis.Utilities.Navigation
  alias FirmowidWeb.Analysis.Utilities.Periods

  @classification_wait 30 * 60
  @max_waits 6

  @impl true
  def key, do: :analysis

  @impl true
  def due?(organization, today), do: Guidance.days_since_signup(organization, today) >= 21

  # Employees and sales invoicing cannot open the Analysis.
  @impl true
  def audience, do: :invoicing

  @impl true
  def content(%{scope: scope} = context) do
    ksef? = Ksef.connected?(scope)
    bank? = bank_connected?(scope)

    cond do
      not ksef? -> {:ok, %{variant: :connect_ksef, bank?: bank?}}
      not bank? -> {:ok, %{variant: :connect_bank}}
      true -> result(context)
    end
  end

  # The strip's labels and the period are worded in each recipient's language.
  @impl true
  def build(recipient, %{months: months, groups: groups} = content) do
    lang = Letter.recipient_lang(recipient.locale)

    worded =
      Gettext.with_locale(Firmowid.Gettext, lang, fn ->
        Firmowid.Cldr.with_locale(lang, fn ->
          %{story: PeriodDetails.story_of(months, groups), period: period_label(months)}
        end)
      end)

    IntroductionEmail.build(
      recipient,
      content |> Map.drop([:months, :groups]) |> Map.merge(worded)
    )
  end

  def build(recipient, content), do: IntroductionEmail.build(recipient, content)

  # The strip of this year's closed months, or of last year's while this year has none, read
  # as a member who sees the Analysis reads it.
  defp result(%{members: members, organization: organization, waits: waits}) do
    reader = Enum.max_by(members, &UserRole.rank(&1.member.role))
    scope = Scope.new!(reader, organization.id)
    this_year = LocalDate.today().year

    {year, months} =
      case closed_months(this_year, scope) do
        [] -> {this_year - 1, closed_months(this_year - 1, scope)}
        months -> {this_year, months}
      end

    {from, to} = Navigation.year_period(year)
    review = Analysis.get_category_review(Date.range(from, Date.end_of_month(to)), scope)

    cond do
      months == [] ->
        {:ok, %{variant: :first_month}}

      waiting_for_categories?(review, year, waits, organization.id) ->
        {:wait, @classification_wait}

      true ->
        story(months, review, year < this_year)
    end
  end

  defp closed_months(year, scope) do
    year
    |> Navigation.year_period()
    |> Analysis.period_summary([], scope)
    |> Map.fetch!(:months)
    |> Enum.filter(& &1.closed?)
  end

  # The variant follows the numbers alone; build/2 words the strip for each recipient.
  defp story(months, review, last_year?) do
    groups = CategoryReview.period(review, Enum.map(months, & &1.month), [])

    case PeriodDetails.story_of(months, groups) do
      nil ->
        {:ok, %{variant: :first_month}}

      story ->
        {:ok,
         %{
           variant: if(is_integer(story.kept), do: :profit, else: :loss),
           months: months,
           groups: groups,
           last_year?: last_year?
         }}
    end
  end

  defp period_label(months), do: Periods.label({List.first(months).month, List.last(months).month})

  # Waits only while the classifier can run; without it, the entries stay uncategorized anyway.
  defp waiting_for_categories?(%{unclassified: []}, _year, _waits, _organization_id), do: false

  defp waiting_for_categories?(_review, year, waits, organization_id) do
    waits < @max_waits and
      match?(
        {:ok, _job},
        Analysis.classify_categories_later(
          year,
          false,
          Analysis.classifier_scope(organization_id)
        )
      )
  end

  # Only an account connected through the bank syncs the transfers the Analysis counts;
  # an account added by hand does not.
  defp bank_connected?(scope) do
    [scope: scope]
    |> Finances.list_bank_accounts!()
    |> Enum.any?(&(not is_nil(&1.institution_id)))
  end
end
