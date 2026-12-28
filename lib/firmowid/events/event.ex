# credo:disable-for-this-file AshCredo.Check.Design.MissingTimestamps
# AshEvents.EventLog injects the `:id` primary key via extension transformer.
defmodule Firmowid.Events.Event do
  @moduledoc """
  Centralized event log resource for AshEvents.

  Stores action events for resources that opt into event tracking: bank
  account synchronizations, from which their sync status is derived, and
  matches of transactions to invoices and expected payments.

  This resource uses AshEvents for derivation only — not for replay.
  """
  use Ash.Resource,
    domain: Firmowid.Events,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshEvents.EventLog]

  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice

  postgres do
    table "ash_events"
    repo Firmowid.Repo
  end

  event_log do
    primary_key_type Ash.Type.UUIDv7
    record_id_type :uuid
    public_fields [:id, :record_id, :resource, :action, :occurred_at, :metadata]
  end

  code_interface do
    define :create, action: :create

    define :latest_successful_sync,
      action: :latest_successful_sync,
      args: [:organization_id, :record_id, :resource]

    define :replay, action: :replay
  end

  actions do
    defaults [:read]

    read :list do
      description "List the events of given records of one resource, for the given actions."

      argument :record_ids, {:array, :uuid}, allow_nil?: false
      argument :resource, :atom, allow_nil?: false
      argument :actions, {:array, :atom}, allow_nil?: false

      filter expr(
               record_id in ^arg(:record_ids) and resource == ^arg(:resource) and
                 action in ^arg(:actions)
             )

      prepare build(sort: [occurred_at: :desc])
    end

    read :undone_fulfilments do
      description "List the events that unlinked transactions from the company's expected payments."

      filter expr(resource == ^ExpectedTransaction and action == :disconnect_transactions)
    end

    read :latest_successful_sync do
      description "Read successful sync events for event-log lookups."

      argument :organization_id, :uuid, allow_nil?: false
      argument :record_id, :uuid, allow_nil?: false
      argument :resource, :atom, allow_nil?: false

      filter expr(
               action == :sync_from_gocardless and
                 resource == ^arg(:resource) and
                 record_id == ^arg(:record_id) and
                 organization_id == ^arg(:organization_id)
             )

      prepare build(sort: [occurred_at: :desc], limit: 1)
    end
  end

  policies do
    bypass {ActorRole, role: :admin} do
      authorize_if always()
    end

    bypass {SystemActorRole, roles: [:bank_sync]} do
      authorize_if action(:latest_successful_sync)
    end

    # Automatic matching leaves alone the pairs a person unlinked, and learns from those of costs a
    # person linked.
    bypass [{SystemActorRole, roles: [:invoice_matcher]}, action([:list, :undone_fulfilments])] do
      authorize_if expr(
                     resource in [^CostInvoice, ^SalesInvoice, ^ExpectedTransaction] and
                       action in [:disconnect_transactions, :disconnect_all_transactions]
                   )

      authorize_if expr(resource == ^CostInvoice and action == :connect_transactions)
    end

    # AshEvents writes events internally — they need bypass too
    # Other system actors: no read access (internal event log)
    policy Firmowid.Checks.IsSystemActor do
      forbid_if always()
    end

    # Only admins read the synchronizations
    policy action(:latest_successful_sync) do
      authorize_if {ActorRole, role: :admin}
    end

    policy action([:read, :list, :undone_fulfilments]) do
      description "The roles that read transactions see only the events that connect them to invoices and expected payments."

      forbid_unless {AtLeastRole, role: :invoicing}

      authorize_if expr(
                     resource in [^CostInvoice, ^SalesInvoice, ^ExpectedTransaction] and
                       action in [
                         :connect_transactions,
                         :disconnect_transactions,
                         :disconnect_all_transactions
                       ]
                   )
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    attribute :organization_id, :uuid, allow_nil?: false
  end
end
