defmodule Firmowid.Invoicing.RecurringInvoice do
  @moduledoc """
  A cycle: an invoice the company issues every month, quarter or year.

  It holds the pattern of the invoice and the rhythm. Its occurrences are ordinary
  `Firmowid.Invoicing.ExpectedInvoice` records, kept about three months ahead by
  `Firmowid.Invoicing.RecurringInvoice.Occurrences`. An occurrence a person edited is left alone
  until they restore it. `issue_date` is the day of the first invoice, and an item name may hold a
  month that moves with each occurrence (`Firmowid.Invoicing.RecurringInvoice.MonthInName`).

  ## Actions

    * `:start` — begin a cycle with an invoice just issued or saved, its first occurrence
    * `:repeat_invoice` — begin a monthly cycle with an invoice issued earlier
    * `:update` — change the pattern or the rhythm from a chosen day on
    * `:pause` / `:resume` — hide the occurrences; those missed in between are never issued
    * `:finish` — end it and remove what was not issued
    * `:refresh` — add the occurrences that came into view, run daily
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    simple_notifiers: [Firmowid.Core.Notifiers.InboxChanged],
    fragments: [Firmowid.Invoicing.PlannedInvoice]

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Checks
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.ExpectedInvoice.Changes.ApplyInput
  alias Firmowid.Invoicing.Types.ExpectedInvoiceInput
  alias Firmowid.LocalDate
  alias Firmowid.Resource

  require Resource

  postgres do
    table "recurring_invoices"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete, index?: true
      reference :counterparty, on_delete: :nilify, index?: true
    end
  end

  actions do
    defaults [:read]

    create :start do
      description "Begin a cycle whose first invoice already exists."
      primary? true
      accept [:rhythm, :issue_day, :ends_on]
      argument :expected_invoice, ExpectedInvoiceInput, allow_nil?: false
      argument :sales_invoice_id, :uuid, allow_nil?: false
      argument :automatic, :boolean

      change ApplyInput
      change __MODULE__.Changes.SetAutomaticFrom
      change {__MODULE__.Changes.SyncOccurrences, step: :start}
    end

    create :repeat_invoice do
      description "Begin a monthly cycle with an invoice issued before, its first occurrence."
      accept [:issue_day]
      argument :sales_invoice_id, :uuid, allow_nil?: false
      argument :expected_invoice, ExpectedInvoiceInput, public?: false

      change set_attribute(:rhythm, :monthly)
      change __MODULE__.Changes.RepeatInvoice
      change {ApplyInput, past?: true}
      change {__MODULE__.Changes.SyncOccurrences, step: :start}
    end

    update :update do
      description "Change the cycle; occurrences nobody edited follow from `changes_from` on."
      primary? true
      require_atomic? false
      accept [:rhythm, :issue_day, :ends_on, :changes_from]
      argument :expected_invoice, ExpectedInvoiceInput, allow_nil?: false
      argument :cleared, {:array, :atom}, default: []
      argument :automatic, :boolean

      change get_and_lock_for_update()

      validate {Firmowid.Invoicing.Validations.NotInPast, field: :ends_on},
        where: [changing(:ends_on), present(:ends_on)]

      change ApplyInput
      change __MODULE__.Changes.SetAutomaticFrom
      change {__MODULE__.Changes.SyncOccurrences, step: :update}
    end

    update :pause do
      description "Hide the occurrences until the cycle is resumed."
      require_atomic? false
      accept []
      change get_and_lock_for_update()
      change set_attribute(:paused_on, &LocalDate.today/0)
    end

    update :resume do
      description "Bring the occurrences back, with their edits. Those missed meanwhile are skipped."
      require_atomic? false
      accept []
      change get_and_lock_for_update()
      change set_attribute(:paused_on, nil)
      change {__MODULE__.Changes.SyncOccurrences, step: :resume}
    end

    update :finish do
      description "End the cycle and remove every occurrence that was not issued."
      require_atomic? false
      accept []
      change get_and_lock_for_update()
      change set_attribute(:paused_on, nil)
      change set_attribute(:ends_on, &__MODULE__.yesterday/0)
      change {__MODULE__.Changes.SyncOccurrences, step: :finish}
    end

    update :refresh do
      description "Add the occurrences that came into view."
      require_atomic? false
      accept []
      change get_and_lock_for_update()
      change {__MODULE__.Changes.SyncOccurrences, step: :refresh}
    end
  end

  policies do
    bypass [{Checks.SystemActorRole, roles: [:recurring_invoicer]}, action([:read, :refresh])] do
      authorize_if always()
    end

    policy Checks.IsSystemActor do
      forbid_if always()
    end

    policy action_type(:read) do
      access_type :strict
      authorize_if {Checks.AtLeastRole, role: :invoicing}
      authorize_if {Checks.ActorRole, role: :sales_invoicing}
    end

    policy action_type(:create) do
      authorize_if {Checks.PlanIncludes, feature: :expected_invoices}
    end

    policy action_type([:create, :update]) do
      authorize_if {Checks.AtLeastRole, role: :accountant}
      authorize_if {Checks.ActorRole, role: :sales_invoicing}
    end
  end

  pub_sub do
    module FirmowidWeb.Core.Endpoint
    prefix "recurring_invoice"
    publish_all :update, ["updated", :_tenant]
  end

  validations do
    validate compare(:ends_on, greater_than_or_equal_to: :issue_date),
      on: [:create],
      where: present(:ends_on),
      message: gettext_noop("The last invoice cannot come before the first one.")
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :rhythm, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:monthly, :quarterly, :yearly]
    end

    attribute :issue_day, :integer do
      allow_nil? false
      public? true
      constraints min: 1, max: 31
      description "The day of the month, or its last day when the month is shorter."
    end

    attribute :ends_on, :date,
      public?: true,
      description: "The last day an invoice may fall on; null for no end."

    attribute :changes_from, :date,
      public?: true,
      description: "The first day the last change applies to; occurrences planned before it keep the earlier data."

    attribute :automatic_from, :date,
      public?: true,
      description: "The first day Firmowid issues the occurrences by itself; null when a person issues each one."

    attribute :paused_on, :date,
      public?: true,
      description: "The day the cycle was paused; null while it runs."

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    has_many :occurrences, ExpectedInvoice, sort: [period: :asc]
  end

  @doc false
  @spec yesterday() :: Date.t()
  def yesterday, do: Date.add(LocalDate.today(), -1)
end
