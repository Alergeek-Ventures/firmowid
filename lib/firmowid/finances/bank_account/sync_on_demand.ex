defmodule Firmowid.Finances.BankAccount.SyncOnDemand do
  @moduledoc """
  A synchronization a person asks for instead of waiting for the schedule: of one account from the
  settings, and of all accounts from a conversation with an AI model.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [AshOban]

  alias Firmowid.Finances.BankSync
  alias Firmowid.Finances.Validations.SyncableNow
  alias Firmowid.Scope

  # What the conversation learns about each account when it starts or follows a synchronization.
  @sync_fields [
    account: [type: :string, allow_nil?: true, description: "The account's name, or its bank."],
    currency: [type: :string, allow_nil?: false],
    last_synced_at: [
      type: :utc_datetime_usec,
      allow_nil?: true,
      description: "UTC time of the last successful synchronization, or null when there was none."
    ],
    sync_again_after: [
      type: :utc_datetime,
      allow_nil?: true,
      description: "UTC time from which the account can be asked again; only with fresh and bank_limit."
    ]
  ]

  # GoCardless: banks limit the calls "down to 4 API calls per day for every account", each kind of data
  # apart. https://docs.gocardless.com/docs/bank-account-data#rate-limits
  @sync_refusals "fresh: fetched less than an hour ago, so the bank is not asked again before sync_again_after. bank_limit: the bank lets an account be read only a few times a day, some banks four, and that is used up " <>
                   "until sync_again_after. paused_by_plan: the billing plan covers fewer banks. " <>
                   "disconnected: the bank's consent ended or was never given, so an administrator connects the " <>
                   "bank again in Firmowid."

  actions do
    update :sync_now do
      # Writes nothing: a running sync locks the row until the bank answers. The trigger's job is
      # unique per account, so asking again while one waits or runs adds no other.
      require_atomic? false
      accept []

      description """
      Synchronizes the account with the bank as soon as possible instead of waiting for the schedule.
      Refused when the bank's daily limit is used up.
      """

      validate SyncableNow
      change run_oban_trigger(:sync_transactions)
    end

    action :start_syncs, {:array, :map} do
      description "Synchronize every connected account with its bank, except those fetched within the last hour."

      constraints items: [
                    fields:
                      Keyword.put(@sync_fields, :state,
                        type: :atom,
                        allow_nil?: false,
                        constraints: [
                          one_of: [
                            :started,
                            :already_running,
                            :fresh,
                            :bank_limit,
                            :paused_by_plan,
                            :disconnected
                          ]
                        ],
                        description:
                          "started: the bank is being asked now, in the background. already_running: it was asked before " <>
                            "and has not answered yet. The rest was not started. " <>
                            @sync_refusals
                      )
                  ]

      run fn _input, context ->
        {:ok, BankSync.start(Scope.new!(context.actor, context.tenant))}
      end
    end

    action :sync_status, {:array, :map} do
      description "Tell of every connected account whether it synchronizes and when it last did."

      constraints items: [
                    fields:
                      Keyword.put(@sync_fields, :state,
                        type: :atom,
                        allow_nil?: false,
                        constraints: [
                          one_of: [
                            :synchronizing,
                            :ready,
                            :failed,
                            :fresh,
                            :bank_limit,
                            :paused_by_plan,
                            :disconnected
                          ]
                        ],
                        description:
                          "synchronizing: the bank has not answered yet. ready: nothing is running. failed: the last " <>
                            "synchronization failed for good and may be started again. " <>
                            @sync_refusals
                      )
                  ]

      run fn _input, context ->
        {:ok, BankSync.status(Scope.new!(context.actor, context.tenant))}
      end
    end
  end
end
