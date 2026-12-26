defmodule Firmowid.Finances.Transaction.Policies do
  @moduledoc "Authorization policies for bank transactions."
  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.SystemActorRole

  policies do
    bypass [{SystemActorRole, roles: [:invoice_matcher]}, action_type(:read)] do
      authorize_if always()
    end

    bypass {SystemActorRole, roles: [:salary_matcher]} do
      authorize_if action([:match_salaries, :salary_suggestions, :connect_salary])
      authorize_if action_type(:read)
    end

    policy action(:match_salaries_after_sync) do
      authorize_if signal_in(Firmowid.Finances.Signals, :bank_account_synced)
    end

    bypass {SystemActorRole, roles: [:bank_sync]} do
      authorize_if action(:upsert_from_sync)
      authorize_if action_type(:read)
    end

    bypass {SystemActorRole, roles: [:analysis_reader, :ksef_digest, :tax_forecaster]} do
      authorize_if action_type(:read)
    end

    # :invoicing and :accountant: read-only
    policy [action_type(:read), {AtLeastRole, role: :invoicing}] do
      authorize_if always()
    end

    policy [action(:invoice_suggestions), {AtLeastRole, role: :invoicing}] do
      authorize_if always()
    end

    # The inbox shows missing invoices to accountants and administrators only.
    policy [action(:missing_invoices), {AtLeastRole, role: :accountant}] do
      authorize_if always()
    end

    # :accountant+: internal notes, skipping and restoring transactions for matching
    policy [
      action([
        :set_skip_invoicing,
        :skip_for_matching,
        :restore_for_matching,
        :update_internal_note
      ]),
      {AtLeastRole, role: :accountant}
    ] do
      authorize_if always()
    end

    policy action([
             :connect_salary,
             :disconnect_salary,
             :salary_suggestions,
             :monthly_salaries,
             :connect_delegation,
             :disconnect_delegation,
             :delegation_suggestions
           ]) do
      authorize_if {ActorRole, role: :admin}
    end

    policy action_type([:create, :destroy]) do
      authorize_if {ActorRole, role: :admin}
    end
  end
end
