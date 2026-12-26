defmodule Firmowid.Finances.BankAccount.SyncStatus do
  @moduledoc """
  Whether a bank account synchronizes and how its synchronizations ended, derived from its
  requisition and from the sync events AshEvents records:
  - `has_successful_sync?` — exists aggregate, true if any sync succeeded
  - `broken?` — expression calculation over `latest_sync_action` first aggregate

  Only administrators read the synchronizations in the event log. Whether and when an account last
  synchronized is part of the account, so whoever reads the account reads that: without
  `authorize? false` an account that works would look never synchronized to everyone else.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource

  alias Firmowid.Events.Event
  alias Firmowid.Finances.BankAccount

  calculations do
    calculate :syncable?,
              :boolean,
              expr(
                not is_nil(gocardless_id) and is_nil(suspended_by_plan_at) and
                  (is_nil(requisition_id) or
                     exists(requisition, status == :accepted and is_nil(remote_deleted_at)))
              )

    calculate :counted_by_plan?,
              :boolean,
              expr(not is_nil(gocardless_id) and is_nil(suspended_by_plan_at)) do
      description "Whether the plan limit on banks counts the account: not when it paused it or it was added by hand."
    end

    calculate :broken?, :boolean, expr(latest_sync_action == :mark_sync_failed) do
      public? true
      description "True if the most recent sync failed permanently."
    end

    calculate :sync_stopped?,
              :boolean,
              expr(
                cond do
                  is_nil(gocardless_id) -> false
                  exists(requisition, status in [:rejected, :expired]) or broken? -> true
                  true -> false
                end
              )
  end

  # Only administrators read the synchronization events themselves; whoever reads the account may know
  # when it was synchronized, instead of being told that it never was.
  aggregates do
    exists :has_successful_sync?, Event do
      authorize? false

      filter expr(
               record_id == parent(id) and
                 resource == BankAccount and
                 action == :sync_from_gocardless
             )

      public? true
      description "True if at least one sync has succeeded."
    end

    first :latest_sync_action, Event, :action do
      authorize? false

      filter expr(
               record_id == parent(id) and
                 resource == BankAccount and
                 action in [:sync_from_gocardless, :mark_sync_failed]
             )

      sort occurred_at: :desc
      description "The action name of the most recent sync-related event."
    end

    first :latest_successful_sync_at, Event, :occurred_at do
      authorize? false

      filter expr(
               record_id == parent(id) and
                 resource == BankAccount and
                 action == :sync_from_gocardless
             )

      sort occurred_at: :desc
      public? true
      description "Timestamp of the latest successful synchronization."
    end
  end
end
