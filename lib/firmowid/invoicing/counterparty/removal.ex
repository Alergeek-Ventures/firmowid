defmodule Firmowid.Invoicing.Counterparty.Removal do
  @moduledoc """
  The ways a counterparty leaves the active list: archiving, merging a duplicate into the one that
  stays, and deleting an unused one.

  A merged duplicate gives its invoices, projects and numbers to the counterparty that stays and is
  archived with `merged_into` naming it. A merge cannot be undone, so it is never restored. The
  actions filter on `merged_into_id` as well as validate it, because the caller may have read the
  counterparty before the merge.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Invoicing.Changes.EnqueueVatIdCheck
  alias Firmowid.Invoicing.Changes.MergeDuplicate
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.Services.CounterpartyReferences

  actions do
    update :archive do
      description "Archive a counterparty by setting archived_at to today."
      accept []
      require_atomic? false

      change filter(expr(is_nil(merged_into_id)))
      change set_attribute(:archived_at, &Date.utc_today/0)
    end

    update :unarchive do
      description "Unarchive a counterparty by clearing archived_at."
      accept []
      require_atomic? false

      validate absent(:merged_into_id),
        message: gettext_noop("This counterparty was merged into another one, so it cannot be restored.")

      change filter(expr(is_nil(merged_into_id)))
      change set_attribute(:archived_at, nil)
    end

    update :merge do
      description "Merge a duplicate into this counterparty: take over its invoices, projects, third-party relations, categories and numbers, and archive it."
      accept []
      require_atomic? false

      argument :duplicate_id, :uuid_v7, allow_nil?: false

      change MergeDuplicate
      change EnqueueVatIdCheck
    end

    update :close_merged do
      description "Internal step of `merge`: archive the duplicate and release its numbers, which are unique in the organization."
      accept [:merged_into_id]
      require_atomic? false

      change set_attribute(:archived_at, &Date.utc_today/0)

      change fn changeset, _context ->
        released = Map.new(MergeDuplicate.number_fields() -- [:country], &{&1, nil})
        Ash.Changeset.force_change_attributes(changeset, released)
      end
    end

    destroy :destroy do
      description "Delete a counterparty nothing uses (`used?`)."
      primary? true
      require_atomic? false

      validate absent(:merged_into_id),
        message: gettext_noop("This counterparty was merged into another one and shows where its data went.")

      validate fn changeset, context ->
        if Ash.load!(changeset.data, :used?, Ash.Context.to_opts(context)).used?,
          do:
            {:error,
             field: :id,
             message:
               gettext_noop(
                 "This counterparty is in use: by an invoice, a project, a third party or a merged duplicate. Archive it instead of deleting it."
               )},
          else: :ok
      end

      change filter(expr(is_nil(merged_into_id)))

      change before_action(fn changeset, _context ->
               CounterpartyReferences.clear(changeset.data)
               changeset
             end)
    end
  end

  attributes do
    attribute :merged_into_id, :uuid_v7,
      description: "The counterparty that took over this one's invoices, projects and numbers."
  end

  relationships do
    belongs_to :merged_into, Counterparty do
      define_attribute? false
      allow_nil? true
    end

    has_many :pro_forma_invoices, Firmowid.Invoicing.ProFormaInvoice
    has_many :expected_invoices, Firmowid.Invoicing.ExpectedInvoice
    has_many :recurring_invoices, Firmowid.Invoicing.RecurringInvoice
    has_many :projects, Firmowid.Timetracker.Project

    has_many :merged_duplicates, Counterparty do
      destination_attribute :merged_into_id
    end
  end

  aggregates do
    count :sales_invoice_count, :sales_invoices
    count :cost_invoice_count, :cost_invoices
    count :pro_forma_count, :pro_forma_invoices
    count :expected_invoice_count, :expected_invoices
    count :project_count, :projects
  end

  calculations do
    calculate :has_invoices,
              :boolean,
              expr(exists(sales_invoices, true) or exists(cost_invoices, true))

    calculate :used?,
              :boolean,
              expr(
                sales_invoice_count + cost_invoice_count + pro_forma_count +
                  expected_invoice_count +
                  project_count > 0 or
                  exists(recurring_invoices, true) or exists(merged_duplicates, true) or
                  exists(third_parties, true) or exists(third_party_of, true) or
                  fragment(
                    "EXISTS (SELECT 1 FROM sales_invoice_third_parties AS party WHERE party.organization_id = ? AND party.counterparty_id = ?)",
                    organization_id,
                    id
                  ) or
                  fragment(
                    "EXISTS (SELECT 1 FROM pro_forma_invoices AS p, unnest(p.third_parties) AS party WHERE p.organization_id = ? AND party->>'counterparty_id' = ?::text)",
                    organization_id,
                    id
                  ) or
                  fragment(
                    "EXISTS (SELECT 1 FROM expected_invoices AS e, unnest(e.third_parties) AS party WHERE e.organization_id = ? AND party->>'counterparty_id' = ?::text)",
                    organization_id,
                    id
                  ) or
                  fragment(
                    "EXISTS (SELECT 1 FROM recurring_invoices AS r, unnest(r.third_parties) AS party WHERE r.organization_id = ? AND party->>'counterparty_id' = ?::text)",
                    organization_id,
                    id
                  )
              ) do
      description "Whether an invoice, a pro forma, an expected or recurring invoice or a project names it, as the other party or as a third party, " <>
                    "or it has third parties, is one of another buyer, or took over a merged duplicate."
    end
  end
end
