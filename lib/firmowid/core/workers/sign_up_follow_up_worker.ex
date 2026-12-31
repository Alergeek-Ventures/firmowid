defmodule Firmowid.Core.Workers.SignUpFollowUpWorker do
  @moduledoc """
  Tells the team, once an hour, which sign-ups stopped after the account and before the company.

  Each customer account is checked once, when it is a day old: one that belongs to no company is
  reported, one that does never will be, also when its company is deleted later. A reported account
  that gets a company afterwards, its own or by an invitation, is reported once more, so nobody
  writes to a person who has finished. The answer comes from the database at that moment; the
  outcome stays in `sign_up_follow_up` of `Firmowid.Core.User`.

  The report is a PostHog event, which a PostHog workflow turns into a Slack message (see
  `Firmowid.Analytics.capture_sign_up_unfinished/2`). The workflow leaves out the team's own and
  test addresses, as the one about new accounts does. The person gets no email.
  """

  use Oban.Worker, queue: :default, max_attempts: 3

  alias Firmowid.Analytics
  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Core.User
  alias Firmowid.Core.UserIdentity
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{}) do
    # Accounts reported by an earlier run come first: both events of one account in the same batch
    # could reach Slack in the wrong order.
    with {:ok, finished} <- settle(:sign_ups_finished_late, &User.close_sign_up_follow_up!/3, []),
         :ok <- Enum.each(finished, &Analytics.capture_sign_up_finished_late/1),
         {:ok, checked} <- settle(:sign_ups_to_check, &User.check_sign_up!/3, load()) do
      checked
      |> Enum.filter(&(&1.sign_up_follow_up == :unfinished))
      |> Enum.each(&report_unfinished/1)
    end
  end

  defp report_unfinished(user) do
    Analytics.capture_sign_up_unfinished(user, %{
      method: method(user),
      step: OnboardingDraft.Steps.current(user.onboarding_draft),
      ksef_failure: ksef_failure(user.onboarding_draft),
      bank_failed: match?(%{bank_state: :failed}, user.onboarding_draft),
      account_created_at: user.inserted_at,
      last_active_at: last_active_at(user)
    })
  end

  # One statement picks the accounts and saves their outcome, so two runs never report the same one.
  # The accounts are reported only after the commit: an outcome that was not saved is not reported
  # twice. What the report needs is read before it, so a failed read leaves them to the next attempt.
  defp settle(read_action, update, load) do
    scope = %Scope{actor: %SystemActor{org_id: nil, role: :sign_up_follower}, tenant: nil}

    # The accounts reach across companies or have none, so there is no company to hold.
    # credo:disable-for-next-line Checks.RequireTransactionTenant
    Ash.transact(User, fn ->
      update.(Ash.Query.new(User), %{},
        scope: scope,
        bulk_options: [
          read_action: read_action,
          strategy: [:atomic],
          return_records?: true,
          load: load
        ]
      ).records
    end)
  end

  # Only what the report says, not the provider's tokens nor the company's details.
  defp load do
    [
      identities: Ash.Query.select(UserIdentity, [:strategy, :inserted_at]),
      onboarding_draft:
        Ash.Query.select(OnboardingDraft, [
          :last_step,
          :ksef_state,
          :ksef_failure,
          :bank_state,
          :last_activity_at
        ])
    ]
  end

  # A provider account linked within a minute of the sign-up is the one that made the account; one
  # linked later is only another way to sign in.
  defp method(user) do
    provider = Enum.find(user.identities, &(DateTime.diff(&1.inserted_at, user.inserted_at) < 60))

    cond do
      provider -> String.to_existing_atom(provider.strategy)
      user.hashed_password -> :password
      true -> :email_code
    end
  end

  defp ksef_failure(%{ksef_state: :failed, ksef_failure: failure}), do: failure
  defp ksef_failure(_draft), do: nil

  defp last_active_at(user) do
    [
      user.inserted_at,
      user.last_signed_in_at,
      user.onboarding_draft && user.onboarding_draft.last_activity_at
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.max(DateTime)
  end
end
