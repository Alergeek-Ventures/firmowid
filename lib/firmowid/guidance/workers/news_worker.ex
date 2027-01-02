defmodule Firmowid.Guidance.Workers.NewsWorker do
  @moduledoc """
  Sends one person an issue of the news email (`Firmowid.Guidance.News`), as a member of the
  organization through which the privacy policy reaches them. What may have changed since the
  dispatcher queued it is checked again: the approval, the policy, the membership and the
  person's choice.

  The email never goes out twice. The `Firmowid.Guidance.News.Delivery` is recorded first, and
  every attempt carries the same idempotency key, by which Resend refuses a repeated email for 24
  hours. So an attempt after a lost answer sends nothing new, and one so late that Resend may have
  forgotten the key is not made: the person then misses the issue.
  """
  use Oban.Worker,
    queue: :notification_emails,
    # The last attempt comes about two hours after the first, well within the key's 24 hours.
    max_attempts: 12,
    unique: [keys: [:issue, :user_id], period: :infinity, states: :incomplete]

  import Swoosh.Email, only: [put_provider_option: 3]

  alias Firmowid.Core
  alias Firmowid.Core.Terms
  alias Firmowid.Guidance
  alias Firmowid.Guidance.News
  alias Firmowid.Mailer
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @key_hours 23

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"issue" => key, "user_id" => user_id, "organization_id" => organization_id}}) do
    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :guidance_mailer},
      tenant: organization_id
    }

    issue = News.issue(key)

    with true <-
           issue != nil and News.approved?(issue, Guidance.list_news_approvals!(scope: scope)),
         true <- policy_applies?(organization_id, scope),
         [%{news_emails_enabled: true} = user] <-
           Core.list_users!(%{status: :active},
             load: [:member],
             scope: scope,
             query: [filter: [id: user_id]]
           ) do
      %{issue: key, user_id: user_id}
      |> Guidance.claim_news_delivery!(scope: scope)
      |> deliver(issue, user, scope)
    else
      _no_longer_due -> {:cancel, "the issue is no longer due to this person"}
    end
  end

  defp policy_applies?(organization_id, scope) do
    organization =
      Core.get_organization!(organization_id,
        load: News.policy_load(),
        scope: scope,
        not_found_error?: false
      )

    organization != nil and News.policy_applies?(organization, Terms.today())
  end

  defp deliver(%{sent_at: %DateTime{}}, _issue, _user, _scope), do: :ok

  defp deliver(delivery, issue, user, scope) do
    if DateTime.diff(DateTime.utc_now(), delivery.inserted_at, :hour) < @key_hours do
      with {:ok, _sent} <-
             Mailer.deliver_to_each([user], fn _lang, _address -> email(issue, user) end),
           {:ok, _delivery} <- Guidance.mark_news_delivery_sent(delivery, scope: scope),
           do: :ok
    else
      {:cancel, "too late to repeat the sending safely"}
    end
  end

  defp email(issue, user) do
    user
    |> Guidance.recipient()
    |> News.Email.build(issue, News.opt_out_url(user.id))
    |> put_provider_option(:idempotency_key, "news-#{issue.key()}-#{user.id}")
  end
end
