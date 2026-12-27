defmodule Firmowid.Finances.Transaction.Skipping do
  @moduledoc "Leaving bank transactions out of invoice matching and taking them back."
  use Spark.Dsl.Fragment, of: Ash.Resource

  alias Firmowid.Finances.Transaction.Validations.NotMatched
  alias Firmowid.Taxes.Changes.RecalculateForecasts

  actions do
    update :set_skip_invoicing do
      description "Set whether this transaction should be skipped during matching and invoicing."
      primary? true
      accept [:skip_invoicing]

      # Written even when the record was read before Firmowid skipped it, so the answer stays a person's.
      change atomic_update(:auto_skipped, expr(false)) do
        where attribute_equals(:skip_invoicing, true)
      end

      change filter(expr(invoice_matchable?))
      change RecalculateForecasts
    end

    update :skip_for_matching do
      description "Exclude a pending transaction from matching; a skipped one stays unchanged."
      accept []
      require_atomic? false
      validate NotMatched
      change set_attribute(:skip_invoicing, true)
      # As above.
      change atomic_update(:auto_skipped, expr(false))
      change filter(expr(reconciliation_status != :matched))
      change RecalculateForecasts
    end

    update :auto_skip do
      description "Exclude a pending transfer to a payee whose transfers people keep skipping."
      accept []
      require_atomic? false
      change set_attribute(:skip_invoicing, true)
      change set_attribute(:auto_skipped, true)
      change filter(expr(reconciliation_status == :pending))
      change RecalculateForecasts
    end

    update :auto_restore do
      description "Take back Firmowid's own skip; a transfer somebody settled meanwhile stays as it is."
      accept []
      require_atomic? false
      change set_attribute(:skip_invoicing, false)
      change set_attribute(:auto_skipped, false)
      change filter(expr(reconciliation_status == :skipped and auto_skipped))
      change RecalculateForecasts
    end

    update :restore_for_matching do
      description "Return a skipped transaction to pending matching; a pending one stays unchanged."
      accept []
      require_atomic? false
      validate NotMatched
      change set_attribute(:skip_invoicing, false)
      change filter(expr(reconciliation_status != :matched))
      change RecalculateForecasts
    end
  end
end
