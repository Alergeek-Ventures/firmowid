defmodule Firmowid.Finances.ExpectedTransaction.Policies do
  @moduledoc "Authorization policies for expected transactions."
  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.SystemActorRole

  policies do
    # Issuing an invoice paid on issue records its payment, and returning it to a draft withdraws it.
    bypass {SystemActorRole, roles: [:sales_invoice_processor]} do
      authorize_if action_type([:read, :create, :destroy])
    end

    # A correction of an advance invoice changes the payment the bank has not brought yet.
    bypass [{SystemActorRole, roles: [:sales_invoice_processor]}, action(:follow_correction)] do
      authorize_if expr(is_invoice_payment and not is_fulfilled)
    end

    bypass [
      {SystemActorRole, roles: [:invoice_matcher, :analysis_reader, :tax_forecaster]},
      action_type(:read)
    ] do
      authorize_if always()
    end

    # The daily tax forecast adds, recalculates and removes only its own expectations that no bank
    # transaction fulfils and no person edited.
    bypass [{SystemActorRole, roles: [:tax_forecaster]}, action(:create)] do
      authorize_if always()
    end

    bypass [{SystemActorRole, roles: [:tax_forecaster]}, action([:update_forecast, :destroy])] do
      authorize_if expr(not is_nil(forecast_key) and not is_fulfilled and is_nil(edited_at))
    end

    # A synchronization replaces only what the bank reported before as not booked yet.
    bypass [{SystemActorRole, roles: [:bank_sync]}, action(:create_pending_at_bank)] do
      authorize_if always()
    end

    bypass [{SystemActorRole, roles: [:bank_sync]}, action([:read, :destroy])] do
      authorize_if expr(is_pending_at_bank)
    end

    # Only the automations write their expectations.
    policy action([:update_forecast, :follow_correction, :create_pending_at_bank]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AtLeastRole, role: :invoicing}
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if {AtLeastRole, role: :accountant}
    end
  end
end
