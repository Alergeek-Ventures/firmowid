defmodule Firmowid.Guidance.News do
  @moduledoc """
  The monthly news email: what is new in Firmowid, with a button to the post about it. It goes to
  every member of every company who has not turned it off (`news_emails_enabled` of
  `Firmowid.Core.User`), one email per person.

  An issue (`Firmowid.Guidance.News.Issue`) goes out only when all of these hold:

  - a person approved exactly this issue (`Firmowid.Guidance.News.Approval`);
  - the privacy policy that announces these emails, the version `@policy_version` of the legal
    texts, applies to the person's company (`policy_applies?/2`). While that version is not in
    `Firmowid.Core.Terms`, nobody gets the email;
  - the person has not got the issue yet (`Firmowid.Guidance.News.Delivery`).

  `Firmowid.Guidance.Workers.Dispatcher` starts it on working days, before it picks the guidance
  emails: `dispatch/4` queues a `Firmowid.Guidance.Workers.NewsWorker` for each person. A company
  whose member gets the news gets no guidance email that day nor during the rest after it, and a
  person whose company has just got a guidance email gets the news after that rest. An issue stays
  open for `@open_days` days, which also covers the companies the policy reaches later.
  """

  alias Firmowid.Core
  alias Firmowid.Core.Member
  alias Firmowid.Core.Organization
  alias Firmowid.Core.Terms
  alias Firmowid.Guidance
  alias Firmowid.Guidance.MonthClose
  alias Firmowid.Guidance.News.Approval
  alias Firmowid.Guidance.News.Delivery
  alias Firmowid.Guidance.News.Email
  alias Firmowid.Guidance.Workers.NewsWorker
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias FirmowidWeb.Core.Endpoint

  @issues []

  # The first version of the legal texts whose privacy policy has the "News in Firmowid" point.
  @policy_version "2027-01-29"

  # An issue never meets the next one, which comes at least four weeks later.
  @open_days 21

  @opt_out_salt "news opt out"

  @doc "The issues, each a `Firmowid.Guidance.News.Issue`; the `:news_issues` application env overrides them in tests."
  @spec issues() :: [module()]
  def issues, do: Application.get_env(:firmowid, :news_issues, @issues)

  @doc "The issue whose `key/0` is `key`, or nil."
  @spec issue(String.t()) :: module() | nil
  def issue(key), do: Enum.find(issues(), &(&1.key() == key))

  @doc """
  Identifies what an approval is for: the day of the issue and its email's subject and plain text,
  with the address of the post, in every language. What all emails share (the layout, the greeting
  by name, the line about the company) is left out, so that a change to it does not silently hold
  an approved issue back.
  """
  @spec fingerprint(module()) :: String.t()
  def fingerprint(issue) do
    texts =
      for locale <- [:pl, :en, :uk] do
        # The same made-up recipient every time, as only the words count.
        recipient = %{email: "jan@example.com", first_name: nil, locale: locale}
        email = Email.build(recipient, issue, "https://firmowid.pl")
        {email.subject, email.text_body}
      end

    {issue.send_on(), texts}
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  @doc "Whether one of the `approvals` is for the issue as it is now."
  @spec approved?(module(), [Approval.t()]) :: boolean()
  def approved?(issue, approvals) do
    Enum.any?(approvals, &(&1.issue == issue.key() and &1.fingerprint == fingerprint(issue)))
  end

  @doc "What `policy_applies?/2` reads of an organization."
  @spec policy_load() :: [atom()]
  def policy_load, do: [:terms_accepted?, :previous_terms_accepted?, :latest_terms_decision]

  @doc """
  Whether the privacy policy with the news email applies to the organization on `today`: its owner
  accepted that version or a later one, which then applies at once (§24 of the Terms of Service),
  or that version is in effect and the owner's latest decision on the legal texts, of any version,
  is not a refusal. The organization needs `policy_load/0`.
  """
  @spec policy_applies?(Organization.t(), Date.t()) :: boolean()
  def policy_applies?(organization, today) do
    # Versions are ISO dates, the days they take effect.
    versions =
      for {version, accepted?} <- [
            {Terms.version(), organization.terms_accepted?},
            {Terms.previous_version(), organization.previous_terms_accepted?}
          ],
          version >= policy_version(),
          do: {version, accepted?}

    Enum.any?(versions, fn {_version, accepted?} -> accepted? end) or
      (organization.latest_terms_decision != :rejected and
         Enum.any?(versions, fn {version, _accepted?} -> version <= Date.to_iso8601(today) end))
  end

  # The `:news_policy_version` application env overrides it, as tests do to stand before or after
  # the version reached `Terms`.
  defp policy_version, do: Application.get_env(:firmowid, :news_policy_version, @policy_version)

  @doc """
  The members who would get the issue on `today`, one membership per person, given the deliveries
  so far: the people who have not turned the news off and do not have the issue yet, in the
  organizations the policy applies to that were there on the issue's day, as what is new means
  nothing to a later one. The days of rest between two emails are not counted here.
  """
  @spec audience(module(), [Organization.t()], [Member.t()], [Delivery.t()], Date.t()) :: [
          Member.t()
        ]
  def audience(issue, organizations, members, deliveries, today) do
    got =
      for delivery <- deliveries,
          delivery.issue == issue.key(),
          into: MapSet.new(),
          do: delivery.user_id

    reached =
      for organization <- organizations,
          Guidance.days_since_signup(organization, issue.send_on()) >= 0,
          policy_applies?(organization, today),
          into: MapSet.new(),
          do: organization.id

    members
    |> Enum.filter(
      &(&1.organization_id in reached and &1.user.news_emails_enabled and
          not MapSet.member?(got, &1.user_id))
    )
    |> Enum.uniq_by(& &1.user_id)
  end

  @doc """
  Queues the open issue for everyone due to get it `today`, and returns the ids of the
  organizations that get no guidance email today because a member of theirs gets the news now or
  has just got it. `organizations` are all of them, with `policy_load/0`, and
  `guidance_deliveries` those recorded so far.
  """
  @spec dispatch([Organization.t()], [Guidance.Delivery.t()], Date.t(), Scope.t()) ::
          MapSet.t(Ash.UUID.t())
  def dispatch(organizations, guidance_deliveries, today, scope) do
    members =
      Core.list_active_members_in_organizations!(Enum.map(organizations, & &1.id), scope: scope)

    # An older delivery is of an issue that is no longer open, and its rest is over.
    since = today |> Date.add(-@open_days - 7) |> LocalDate.start_of()

    deliveries =
      Guidance.list_news_deliveries!(
        scope: scope,
        query: [filter: [inserted_at: [greater_than: since]]]
      )

    queued =
      case open_issue(today, scope) do
        nil ->
          []

        issue ->
          resting = resting_people(members, organizations, guidance_deliveries, today)

          issue
          |> audience(organizations, members, deliveries, today)
          |> Enum.reject(&MapSet.member?(resting, &1.user_id))
          |> tap(&queue(&1, issue))
          |> Enum.map(& &1.user_id)
      end

    recent =
      for delivery <- deliveries,
          not Guidance.rested?(delivery.sent_at || delivery.inserted_at, today),
          do: delivery.user_id

    people = MapSet.new(queued ++ recent)

    for member <- members,
        member.user_id in people,
        into: MapSet.new(),
        do: member.organization_id
  end

  # None on a day off, nor when the rest after it would reach the emails about closing the month,
  # which have one day a month.
  defp open_issue(today, scope) do
    if LocalDate.working_day(today) == today and today != MonthClose.day(today) and
         not Guidance.before_month_close?(today) do
      approvals = Guidance.list_news_approvals!(scope: scope)

      issues()
      |> Enum.filter(&(Date.diff(today, &1.send_on()) in 0..(@open_days - 1) and approved?(&1, approvals)))
      |> Enum.max_by(& &1.send_on(), Date, fn -> nil end)
    end
  end

  # The people with a company that got a guidance email in the last days, or is so new that its
  # welcome email may be still on its way.
  defp resting_people(members, organizations, guidance_deliveries, today) do
    written_to =
      for delivery <- guidance_deliveries,
          delivery.outcome == :sent,
          not Guidance.rested?(delivery.inserted_at, today),
          do: delivery.organization_id

    new =
      for organization <- organizations,
          not Guidance.rested?(organization.inserted_at, today),
          do: organization.id

    resting = MapSet.new(written_to ++ new)

    for member <- members,
        member.organization_id in resting,
        into: MapSet.new(),
        do: member.user_id
  end

  # One email a second keeps the whole mailing under Resend's limit of requests.
  defp queue(members, issue) do
    for {member, index} <- Enum.with_index(members) do
      %{issue: issue.key(), user_id: member.user_id, organization_id: member.organization_id}
      |> NewsWorker.new(schedule_in: index)
      |> Firmowid.Oban.insert!(organization_id: member.organization_id)
    end
  end

  @doc """
  The address in the email that turns the news off for the person without signing in. It is the
  same each time, so a repeated sending repeats the same email.
  """
  @spec opt_out_url(Ash.UUID.t()) :: String.t()
  def opt_out_url(user_id) do
    token = Phoenix.Token.sign(Endpoint, @opt_out_salt, user_id, signed_at: 1)
    Endpoint.url() <> "/rezygnacja-z-nowosci/" <> token
  end

  @doc "The account the token of `opt_out_url/1` is for; an error for a wrong token or a deleted account."
  @spec opt_out_user(String.t()) :: {:ok, Core.User.t()} | :error
  def opt_out_user(token) do
    with {:ok, user_id} <-
           Phoenix.Token.verify(Endpoint, @opt_out_salt, token, max_age: :infinity),
         {:ok, %Core.User{} = user} <-
           Core.get_user(user_id, scope: opt_out_scope(user_id), not_found_error?: false) do
      {:ok, user}
    else
      _wrong_token_or_no_account -> :error
    end
  end

  @doc "Turns the news on or off for the account of `opt_out_user/1`."
  @spec set_enabled!(Core.User.t(), boolean()) :: Core.User.t()
  def set_enabled!(user, enabled?), do: Core.set_user_news_emails!(user, enabled?, scope: opt_out_scope(user.id))

  defp opt_out_scope(user_id),
    do: %Scope{actor: %SystemActor{org_id: nil, role: :news_opt_out, user_id: user_id}, tenant: nil}
end
