defmodule Firmowid.Guidance.Workers.EmailWorker do
  @moduledoc """
  Sends an organization the first of the guidance emails (`Firmowid.Guidance.Email`) in
  `emails` that applies to it now (`c:Firmowid.Guidance.Email.content/1`), to its active
  members of the email's audience who have not turned the guidance emails off, in one batch,
  with its links tagged for PostHog (`Firmowid.Guidance.tag_links/3`). It records the
  `Firmowid.Guidance.Delivery` and tells PostHog each member got it (`guidance_email_sent`).
  An email that does not apply to the organization is recorded as skipped, and the next one
  is tried. An email the organization already has a delivery of, or a deleted organization,
  needs nothing.

  One job per organization at a time, so it never gets two emails at once.
  """
  use Oban.Worker,
    queue: :notification_emails,
    max_attempts: 3,
    unique: [keys: [:organization_id], period: :infinity, states: :incomplete]

  alias Firmowid.Analytics
  alias Firmowid.Core
  alias Firmowid.Core.UserRole
  alias Firmowid.Guidance
  alias Firmowid.Mailer
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"organization_id" => organization_id, "emails" => keys}, meta: meta}) do
    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :guidance_mailer},
      tenant: organization_id
    }

    case Core.get_organization(organization_id, scope: scope, not_found_error?: false) do
      {:ok, nil} ->
        :ok

      {:ok, organization} ->
        delivered = MapSet.new(Guidance.list_deliveries!(scope: scope), & &1.email)

        context = %{
          organization: organization,
          members: Core.list_users!(%{status: :active}, load: [:member], scope: scope),
          scope: scope,
          waits: Map.get(meta, "snoozed", 0)
        }

        keys
        |> Enum.map(&Guidance.email!/1)
        |> Enum.reject(&MapSet.member?(delivered, &1.key()))
        |> send_first(context)

      {:error, error} ->
        {:error, error}
    end
  end

  defp send_first([], _context), do: :ok

  defp send_first([email | rest], context) do
    case recipients(context.members, email) do
      # Nobody to tell now; the email is due again on the next working day.
      [] ->
        send_first(rest, context)

      members ->
        case email.content(%{context | members: members}) do
          {:ok, content} ->
            deliver(email, Map.get(content, :members, members), content, context.scope)

          :skip ->
            with :ok <- record(email, :skipped, nil, context.scope), do: send_first(rest, context)

          :later ->
            send_first(rest, context)

          {:wait, seconds} ->
            {:snooze, seconds}

          {:error, error} ->
            {:error, error}
        end
    end
  end

  defp recipients(members, email),
    do: Enum.filter(members, &(&1.guidance_emails_enabled and UserRole.at_least?(&1.member.role, email.audience())))

  # One batch request: a rejected batch reached no member, so its retry repeats nothing.
  defp deliver(email, members, content, scope) do
    with {:ok, _metadata} <-
           members
           |> Enum.map(
             &(&1
               |> recipient()
               |> email.build(content)
               |> Guidance.tag_links(email.key(), content.variant))
           )
           |> Mailer.deliver_many() do
      Enum.each(
        members,
        &Analytics.capture_guidance_email_sent(&1.id, scope.tenant, email.key(), content.variant)
      )

      record(email, :sent, content.variant, scope)
    end
  end

  defp record(email, outcome, variant, scope) do
    with {:ok, _delivery} <-
           Guidance.record_delivery(%{email: email.key(), outcome: outcome, variant: variant},
             scope: scope
           ) do
      :ok
    end
  end

  defp recipient(user) do
    %{email: to_string(user.email), first_name: first_name(user.member.name), locale: user.locale}
  end

  # A member who joined by invite may have no name on their membership.
  defp first_name(nil), do: nil
  defp first_name(name), do: name |> String.split() |> List.first()
end
