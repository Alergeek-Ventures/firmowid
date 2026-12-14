defmodule Firmowid.Analysis.Workers.AnnouncementEmailWorker do
  @moduledoc """
  Emails an organization's members who can open the Analysis (admins, accounting and
  invoicing) the email that introduces it (`Firmowid.Analysis.AnnouncementEmail`), once.

  With KSeF and a bank account connected the email shows the strip of this year's closed
  months, as the Analysis opens by default, computed as the highest-ranked of these members
  sees it. While entries of this year still wait for a category, the job queues their
  classification, as opening the Analysis does, and comes back later, so the strip does not
  show them uncategorized; after `@max_waits` it sends what there is. An organization with
  both connections but no closed month with income and costs gets no email: it has nothing
  to show nor to connect.

  The jobs are queued once for every organization by a migration; the organization records
  when the email went out, so a retried or repeated job never sends it twice.
  """
  use Oban.Worker, queue: :notification_emails, max_attempts: 3

  alias Firmowid.Analysis
  alias Firmowid.Analysis.AnnouncementEmail
  alias Firmowid.Analysis.CategoryReview
  alias Firmowid.Core
  alias Firmowid.Core.UserRole
  alias Firmowid.Finances
  alias Firmowid.Ksef
  alias Firmowid.Mailer
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias FirmowidWeb.Analysis.Components.PeriodDetails
  alias FirmowidWeb.Analysis.Utilities.Navigation
  alias FirmowidWeb.Analysis.Utilities.Periods

  @classification_wait 30 * 60
  @max_waits 6

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"organization_id" => organization_id}} = job) do
    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :analysis_mailer},
      tenant: organization_id
    }

    with {:ok, organization} <- organization(organization_id, scope),
         [_ | _] = members <- members(scope),
         {:ok, content} <- content(members, job, scope) do
      deliver(organization, members, content, scope)
    else
      {:snooze, _seconds} = snooze -> snooze
      _nothing_to_send -> :ok
    end
  end

  # A deleted organization, or one that already got the email, needs nothing.
  defp organization(organization_id, scope) do
    case Core.get_organization(organization_id, scope: scope) do
      {:ok, %{analysis_email_sent_at: nil} = organization} -> {:ok, organization}
      _sent_or_gone -> :skip
    end
  end

  # Employees and sales invoicing cannot open the Analysis, so they do not get its email.
  defp members(scope) do
    %{status: :active}
    |> Core.list_users!(load: [:member], scope: scope)
    |> Enum.filter(&UserRole.at_least?(&1.member.role, :invoicing))
  end

  defp content(members, job, scope) do
    ksef? = Ksef.connected?(scope)
    bank? = bank_connected?(scope)

    cond do
      not ksef? -> {:ok, %{kind: :connect, missing: :ksef, bank?: bank?}}
      not bank? -> {:ok, %{kind: :connect, missing: :bank, bank?: false}}
      true -> result(members, job, scope)
    end
  end

  # The strip of this year's closed months, read as a member who sees the Analysis reads it.
  defp result(members, job, %Scope{tenant: organization_id}) do
    reader = Enum.max_by(members, &UserRole.rank(&1.member.role))
    scope = Scope.new!(reader, organization_id)
    year = Date.utc_today().year
    {from, to} = period = Navigation.year_period(year)

    Gettext.with_locale(Firmowid.Gettext, "pl", fn ->
      Firmowid.Cldr.with_locale("pl", fn ->
        summary = Analysis.period_summary(period, [], scope)
        months = Enum.filter(summary.months, & &1.closed?)
        review = Analysis.get_category_review(Date.range(from, Date.end_of_month(to)), scope)

        cond do
          months == [] ->
            :skip

          waiting_for_categories?(review, year, job, organization_id) ->
            {:snooze, @classification_wait}

          story =
              PeriodDetails.story_of(
                months,
                CategoryReview.period(review, Enum.map(months, & &1.month), [])
              ) ->
            first = List.first(months).month
            last = List.last(months).month
            {:ok, %{kind: :result, story: story, period: Periods.label({first, last})}}

          true ->
            :skip
        end
      end)
    end)
  end

  # Waits only while the classifier can run; without it, the entries stay uncategorized anyway.
  defp waiting_for_categories?(%{unclassified: []}, _year, _job, _organization_id), do: false

  defp waiting_for_categories?(_review, year, %Oban.Job{meta: meta}, organization_id) do
    Map.get(meta, "snoozed", 0) < @max_waits and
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

  # One batch request: a rejected batch reached no member, so its retry repeats nothing.
  defp deliver(organization, members, content, scope) do
    emails = Enum.map(members, &AnnouncementEmail.build(recipient(&1), content))

    with {:ok, _metadata} <- Mailer.deliver_many(emails),
         {:ok, _organization} <-
           Core.record_organization_analysis_email(organization, scope: scope) do
      :ok
    end
  end

  defp recipient(user), do: %{email: to_string(user.email), first_name: first_name(user.member.name)}

  defp first_name(nil), do: nil
  defp first_name(name), do: name |> String.split() |> List.first()
end
