defmodule Firmowid.Core.Organization.Usage do
  @moduledoc """
  What an organization uses, as aggregates: one query answers for many organizations, where
  the superuser list would otherwise query every organization on its own.

  The counts the plans limit (see `Firmowid.Billing.PlanCatalog.usage/1`) are also what
  `Firmowid.Billing.SnapshotCalculator` freezes each month.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource

  relationships do
    has_many :bank_accounts, Firmowid.Finances.BankAccount
    has_many :projects, Firmowid.Timetracker.Project
    has_many :sales_invoices, Firmowid.Invoicing.SalesInvoice
  end

  # Every relationship already keeps its aggregates to this organization, the tenant of the
  # rows they read, so they bypass multitenancy.
  aggregates do
    count :synced_bank_institutions_count, :bank_accounts do
      description "Distinct banks behind the accounts the plan limit counts."
      field :institution_id
      uniq? true
      filter expr(counted_by_plan? and not is_nil(institution_id))
      authorize? false
      multitenancy :bypass
    end

    count :active_non_owner_users_count, :members do
      filter expr(is_nil(archived_at) and not is_nil(user_id) and user_id != parent(owner_id))
      authorize? false
      multitenancy :bypass
    end

    count :active_accountants_count, :members do
      description "Those of active_non_owner_users_count with the accountant role; the plans leave the first of them out."

      filter expr(
               is_nil(archived_at) and not is_nil(user_id) and user_id != parent(owner_id) and
                 role == :accountant
             )

      authorize? false
      multitenancy :bypass
    end

    count :active_projects_count, :projects do
      filter expr(is_nil(archived_at))
      authorize? false
      multitenancy :bypass
    end

    exists :bank_connected?, :bank_accounts do
      description "Whether a bank was ever connected; accounts typed in by hand are no connection."
      filter expr(not is_nil(gocardless_id))
      authorize? false
      multitenancy :bypass
    end

    # The requisition turns :expired only when a sync, run every two days, finds the consent
    # ended, so its date counts too.
    count :syncing_bank_accounts_count, :bank_accounts do
      description "Accounts whose transactions still come in, unlike the count of the plan limit."

      filter expr(
               syncable? and not sync_stopped? and
                 (is_nil(requisition.access_expires_at) or requisition.access_expires_at >= now())
             )

      authorize? false
      multitenancy :bypass
    end

    exists :bank_consent_expired?, :bank_accounts do
      filter expr(
               not is_nil(gocardless_id) and
                 (requisition.status == :expired or requisition.access_expires_at < now())
             )

      authorize? false
      multitenancy :bypass
    end

    max :last_sales_invoice_at, :sales_invoices, :inserted_at do
      authorize? false
      multitenancy :bypass
    end
  end
end
