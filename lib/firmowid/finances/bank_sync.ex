defmodule Firmowid.Finances.BankSync do
  @moduledoc """
  Synchronizing every connected bank account at once, as a person asks for it in a conversation:
  what each account may do now and starting it. It is the "Synchronize now" button of the settings
  (`:sync_now`) for all accounts, so the same refusals apply, and one more: an account fetched within
  the last hour is not asked again. A model may be set not to ask before a call and may repeat it, while
  some banks allow four a day, so one conversation could use up the day for the button and the schedule.
  The button has no such floor: it takes a person's click on one account, next to its last date.

  Nothing here waits for the bank. The synchronization runs in the background and its end shows in
  `status/1`.
  """

  import Ecto.Query, only: [from: 2]

  alias Firmowid.Finances
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Finances.BankAccount.Worker.SyncTransactions
  alias Firmowid.Finances.Validations.SyncableNow
  alias Firmowid.Repo
  alias Firmowid.Scope

  @fresh_minutes 60

  @type state ::
          :synchronizing
          | :bank_limit
          | :paused_by_plan
          | :disconnected
          | :fresh
          | :failed
          | :ready
  @type entry :: {BankAccount.t(), state()}

  @doc "The connected accounts with their state now. An account added by hand is not among them."
  @spec accounts(Scope.t()) :: [entry()]
  def accounts(scope) do
    accounts =
      [scope: scope, load: [:syncable?, :broken?, :latest_successful_sync_at]]
      |> Finances.list_bank_accounts!()
      |> Enum.reject(&is_nil(&1.gocardless_id))

    synchronizing = synchronizing_ids(accounts)
    Enum.map(accounts, &{&1, state(&1, synchronizing)})
  end

  @doc "Whether asking for a synchronization now starts one."
  @spec startable?(entry()) :: boolean()
  def startable?({_account, state}), do: state in [:ready, :failed]

  @doc "Describes the accounts for a reader without the application."
  @spec status(Scope.t()) :: [map()]
  def status(scope), do: scope |> accounts() |> Enum.map(&describe/1)

  @doc "Starts the synchronization of each account that may be synchronized now, and tells what became of every one."
  @spec start(Scope.t()) :: [map()]
  def start(scope) do
    for {account, _state} = entry <- accounts(scope) do
      if startable?(entry) do
        account.id |> Finances.sync_bank_account_now(scope: scope) |> started(account, scope)
      else
        refused(entry)
      end
    end
  end

  defp started({:ok, _account}, account, _scope), do: describe({account, :started})

  # The bank may refuse one account while the others are being started; those keep their answers.
  defp started({:error, error}, account, scope) do
    entry = scope |> accounts() |> Enum.find(fn {current, _state} -> current.id == account.id end)
    if is_nil(entry) or startable?(entry), do: raise(error), else: refused(entry)
  end

  defp refused({account, :synchronizing}), do: describe({account, :already_running})
  defp refused(entry), do: describe(entry)

  defp state(account, synchronizing) do
    cond do
      account.suspended_by_plan_at -> :paused_by_plan
      not account.syncable? -> :disconnected
      # A synchronization the bank refused waits in the queue for the end of the limit.
      SyncableNow.limited?(account) -> :bank_limit
      account.id in synchronizing -> :synchronizing
      fresh?(account) -> :fresh
      account.broken? -> :failed
      true -> :ready
    end
  end

  defp fresh?(%{latest_successful_sync_at: nil}), do: false
  defp fresh?(account), do: account |> fresh_until() |> DateTime.after?(DateTime.utc_now())

  defp fresh_until(account),
    do: account.latest_successful_sync_at |> DateTime.shift(minute: @fresh_minutes) |> DateTime.truncate(:second)

  # The trigger's job is unique per account until it ends, also while it waits to be retried.
  defp synchronizing_ids(accounts) do
    ids = Enum.map(accounts, & &1.id)

    Repo.all(
      from(job in Oban.Job,
        where:
          job.worker == ^inspect(SyncTransactions) and
            job.state in ["available", "scheduled", "executing", "retryable"] and
            fragment("?->'primary_key'->>'id'", job.args) in ^ids,
        select: fragment("?->'primary_key'->>'id'", job.args)
      ),
      prefix: "oban"
    )
  end

  defp describe({account, state}) do
    %{
      account: account.name || account.institution_name,
      currency: account.currency,
      state: state,
      last_synced_at: account.latest_successful_sync_at,
      sync_again_after: again_after(account, state)
    }
  end

  defp again_after(account, :bank_limit) do
    if fresh?(account),
      do: Enum.max([account.sync_limited_until, fresh_until(account)], DateTime),
      else: account.sync_limited_until
  end

  defp again_after(account, :fresh), do: fresh_until(account)
  defp again_after(_account, _state), do: nil
end
