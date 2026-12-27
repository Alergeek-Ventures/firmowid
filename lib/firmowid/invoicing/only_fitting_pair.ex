defmodule Firmowid.Invoicing.OnlyFittingPair do
  @moduledoc """
  A likely pair of an invoice and a payment that `Firmowid.Invoicing.InvoiceMatching` would link by
  itself if it were not only recording them.

  It waits for a person as every other pair, so what the person does tells whether the link would
  have been right. Nobody sees these records in Firmowid; they are to be counted before linking is
  switched on, and removed with their table afterwards.

  What became of them, for a read-only query on production:

      WITH links AS (
        SELECT cost_invoice_id AS invoice_id, transaction_id FROM cost_invoices_transactions
        UNION ALL
        SELECT sales_invoice_id, transaction_id FROM sales_invoices_transactions
      ), invoices AS (
        SELECT id, skip_invoicing FROM cost_invoices
        UNION ALL
        SELECT id, skip_invoicing FROM sales_invoices
      ), judged AS (
        SELECT
          p.organization_id,
          CASE
            WHEN EXISTS (SELECT 1 FROM links l WHERE l.invoice_id = p.invoice_id AND l.transaction_id = p.transaction_id)
              THEN CASE
                WHEN e.metadata->>'source' = 'manual' THEN 'linked the same way, by a person'
                WHEN e.metadata->>'source' IS NULL THEN 'linked the same way, by whom unknown'
                ELSE 'linked the same way, by Firmowid'
              END
            WHEN e.action LIKE 'disconnect%' OR EXISTS (
              SELECT 1 FROM inbox_snoozes s
              WHERE s.organization_id = p.organization_id AND s.until IS NULL AND s.item_id IN (
                'match-' || p.invoice_id || '-' || p.transaction_id,
                'overdue-cost-' || p.invoice_id || '-' || p.transaction_id,
                'overdue-sales-' || p.invoice_id || '-' || p.transaction_id))
              THEN 'refused by a person'
            WHEN i.id IS NULL OR t.id IS NULL THEN 'deleted'
            WHEN EXISTS (SELECT 1 FROM links l WHERE l.invoice_id = p.invoice_id OR l.transaction_id = p.transaction_id)
              OR t.salary_month IS NOT NULL OR t.delegation_id IS NOT NULL
              OR EXISTS (SELECT 1 FROM expected_transaction_fulfilments f WHERE f.transaction_id = p.transaction_id)
              OR EXISTS (SELECT 1 FROM sales_invoices_expected_transactions f WHERE f.sales_invoice_id = p.invoice_id)
              THEN 'linked otherwise'
            WHEN i.skip_invoicing OR t.skip_invoicing THEN 'skipped'
            ELSE 'still waiting'
          END AS outcome
        FROM only_fitting_pairs p
        LEFT JOIN invoices i ON i.id = p.invoice_id
        LEFT JOIN transactions t ON t.id = p.transaction_id
        LEFT JOIN LATERAL (
          SELECT action, metadata FROM ash_events
          WHERE record_id = p.invoice_id
            AND action IN ('connect_transactions', 'disconnect_transactions', 'disconnect_all_transactions')
            AND (data->'transaction_ids' @> to_jsonb(p.transaction_id::text)
              OR metadata->'transaction_ids' @> to_jsonb(p.transaction_id::text))
          ORDER BY occurred_at DESC, id DESC LIMIT 1
        ) e ON true
      )
      SELECT outcome, count(*) AS pairs, count(DISTINCT organization_id) AS organizations
      FROM judged GROUP BY outcome ORDER BY pairs DESC
  """

  use Ash.Resource,
    otp_app: :firmowid,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Resource

  require Resource

  postgres do
    table "only_fitting_pairs"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :record do
      description "Record the pair, unless it is recorded already."
      accept [:invoice_kind, :invoice_id, :transaction_id, :score]

      upsert? true
      upsert_identity :unique_pair
      upsert_fields []
      upsert_condition expr(false)
      return_skipped_upsert? true
    end
  end

  policies do
    bypass {SystemActorRole, roles: [:invoice_matcher]} do
      authorize_if action([:read, :record])
    end

    policy always() do
      forbid_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :invoice_kind, :atom, allow_nil?: false, constraints: [one_of: [:cost, :sales]]

    # Without references, so a pair whose invoice or transaction was deleted still counts.
    attribute :invoice_id, :uuid, allow_nil?: false
    attribute :transaction_id, :uuid, allow_nil?: false
    attribute :score, :float, allow_nil?: false

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end
  end

  identities do
    identity :unique_pair, [:organization_id, :invoice_id, :transaction_id]
  end
end
