defmodule Firmowid.Core.Workers.ChatgptPluginEmailWorker do
  @moduledoc """
  Emails an organization's members who see its invoices (admins, accounting and invoicing)
  the email about the Firmowid plugin in ChatGPT (`Firmowid.Core.ChatgptPluginEmail`), once.

  Who gets it and when:

  - The organization has KSeF connected, so ChatGPT has invoices to answer about, and it
    was created at least 7 days ago, after the welcome email.
  - A member who already connected ChatGPT to this organization (an OAuth consent of a
    chatgpt.com client) does not get it. When nobody is left, the organization is still
    recorded, so it is not checked again every day.
  - It goes out on working days at 10:00 (the cron in `config/config.exs`), not on the
    27th and 28th, when the monthly email about closing the month is planned, and not
    within 3 days after the Analysis email.
  - Nothing goes out before `@starts_on`: the organizations that exist by then all get it
    on that first day, the later ones a week after they were created.

  Without arguments the job is the daily dispatcher: it queues one job per organization
  that may get the email. With `organization_id` it checks and emails that organization.
  The organization records when the email went out, so a retried or repeated job never
  sends it twice.
  """
  use Oban.Worker, queue: :notification_emails, max_attempts: 3

  alias Firmowid.Core
  alias Firmowid.Core.ChatgptPluginEmail
  alias Firmowid.Core.OauthClient
  alias Firmowid.Core.OauthConsent
  alias Firmowid.Core.Organization
  alias Firmowid.Core.UserRole
  alias Firmowid.Ksef
  alias Firmowid.Mailer
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias FirmowidWeb.Auth.Components.ClientLogo

  require Ash.Query

  # The first day the email goes out: after the Analysis email and the holidays.
  @starts_on ~D[2027-01-07]
  @min_age_days 7
  @after_analysis_days 3
  @month_close_days [27, 28]

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"organization_id" => organization_id}}) do
    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :chatgpt_plugin_mailer},
      tenant: organization_id
    }

    with {:ok, organization} <- organization(organization_id, scope),
         true <- Ksef.connected?(scope) do
      scope
      |> recipients()
      |> deliver(organization, scope)
    else
      _nothing_to_send -> :ok
    end
  end

  def perform(%Oban.Job{}), do: dispatch(Date.utc_today())

  @doc """
  Queues the email for every organization that may get it `today`, or none on a day the
  email does not go out.
  """
  @spec dispatch(Date.t()) :: :ok
  def dispatch(today) do
    if sending_day?(today) do
      today
      |> due_organizations()
      |> Enum.each(&(%{organization_id: &1} |> new() |> Oban.insert!()))
    end

    :ok
  end

  @doc "Whether the email goes out on `date`."
  @spec sending_day?(Date.t()) :: boolean()
  def sending_day?(date), do: Date.compare(date, @starts_on) != :lt and date.day not in @month_close_days

  # cross_tenant_reader: enumerate the organizations only; each job reads and emails its
  # organization under the chatgpt_plugin_mailer actor.
  defp due_organizations(today) do
    created_before = today |> DateTime.new!(~T[00:00:00]) |> DateTime.shift(day: -@min_age_days)

    analysis_before =
      today |> DateTime.new!(~T[00:00:00]) |> DateTime.shift(day: -@after_analysis_days)

    Organization
    |> Ash.Query.filter(
      is_nil(chatgpt_plugin_email_sent_at) and inserted_at < ^created_before and
        (is_nil(analysis_email_sent_at) or analysis_email_sent_at < ^analysis_before)
    )
    |> Ash.Query.select([:id])
    |> Ash.read!(scope: %Scope{actor: %SystemActor{org_id: nil, role: :cross_tenant_reader}, tenant: nil})
    |> Enum.map(& &1.id)
  end

  # A deleted organization, or one that already got the email, needs nothing.
  defp organization(organization_id, scope) do
    case Core.get_organization(organization_id, scope: scope) do
      {:ok, %{chatgpt_plugin_email_sent_at: nil} = organization} -> {:ok, organization}
      _sent_or_gone -> :skip
    end
  end

  # Employees and sales invoicing see no invoices of the company in ChatGPT, so they do not
  # get the email; nor do the members who already connected ChatGPT.
  defp recipients(scope) do
    connected = chatgpt_users(scope)

    %{status: :active}
    |> Core.list_users!(load: [:member], scope: scope)
    |> Enum.filter(&(UserRole.at_least?(&1.member.role, :invoicing) and not MapSet.member?(connected, &1.id)))
  end

  defp chatgpt_users(scope) do
    client_ids =
      OauthClient
      |> Ash.Query.filter(not is_nil(cimd_url))
      |> Ash.Query.select([:id, :cimd_url])
      |> Ash.read!(scope: scope)
      |> Enum.filter(&(ClientLogo.app(&1.cimd_url) == :chatgpt))
      |> Enum.map(& &1.id)

    OauthConsent
    |> Ash.Query.filter(client_id in ^client_ids)
    |> Ash.Query.select([:user_id])
    |> Ash.read!(scope: scope)
    |> MapSet.new(& &1.user_id)
  end

  defp deliver([], organization, scope), do: record(organization, scope)

  # One batch request: a rejected batch reached no member, so its retry repeats nothing.
  defp deliver(members, organization, scope) do
    emails = Enum.map(members, &ChatgptPluginEmail.build(recipient(&1)))

    with {:ok, _metadata} <- Mailer.deliver_many(emails) do
      record(organization, scope)
    end
  end

  defp record(organization, scope) do
    with {:ok, _organization} <-
           Core.record_organization_chatgpt_plugin_email(organization, scope: scope) do
      :ok
    end
  end

  defp recipient(user), do: %{email: to_string(user.email), first_name: first_name(user.member.name)}

  defp first_name(nil), do: nil
  defp first_name(name), do: name |> String.split() |> List.first()
end
