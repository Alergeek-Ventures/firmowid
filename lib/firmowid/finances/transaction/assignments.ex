defmodule Firmowid.Finances.Transaction.Assignments do
  @moduledoc "Assigning a bank transaction to a monthly salary, or to the advance or settlement of a business trip."
  use Spark.Dsl.Fragment, of: Ash.Resource

  alias Firmowid.Finances.Transaction.Types
  alias Firmowid.Taxes.Changes.RecalculateForecasts

  actions do
    update :connect_salary do
      description "Manually assign an outgoing transaction to one employee's salary month."
      accept [:salary_user_id, :salary_member_id, :salary_month]
      require_attributes [:salary_month]
      require_atomic? false

      change get_and_lock_for_update()
      change Firmowid.Finances.Changes.ConnectSalary
      change RecalculateForecasts
    end

    update :disconnect_salary do
      description "Remove a monthly salary assignment without changing the bank transaction."
      accept []
      change set_attribute(:salary_user_id, nil)
      change set_attribute(:salary_member_id, nil)
      change set_attribute(:salary_month, nil)
      change RecalculateForecasts
    end

    update :connect_delegation do
      description "Manually assign a transfer to the advance or the settlement of a business trip."
      accept [:delegation_id, :delegation_payment]
      require_attributes [:delegation_id, :delegation_payment]
      require_atomic? false

      change get_and_lock_for_update()
      change Firmowid.Finances.Changes.ConnectDelegation
      change RecalculateForecasts
    end

    update :disconnect_delegation do
      description "Remove a business trip assignment without changing the bank transaction."
      accept []
      change set_attribute(:delegation_id, nil)
      change set_attribute(:delegation_payment, nil)
      change RecalculateForecasts
    end

    action :delegation_suggestions, {:array, Types.DelegationSuggestion} do
      description "Find unpaid advances and settlements of business trips a transfer may pay, best match first."

      argument :transaction_id, :uuid,
        allow_nil?: false,
        description: "ID of a pending or skipped PLN transfer."

      run Firmowid.Finances.Transaction.Actions.DelegationSuggestions
    end
  end

  attributes do
    attribute :delegation_payment, :atom do
      constraints one_of: [:advance, :settlement]

      description "What the transfer pays on its business trip: the advance or the balance settled afterwards."
    end
  end

  relationships do
    belongs_to :delegation, Firmowid.Delegations.Delegation do
      description "The business trip whose advance or settlement this transfer pays."
      allow_nil? true
      attribute_writable? true
    end
  end

  identities do
    identity :unique_delegation_payment, [:delegation_id, :delegation_payment, :organization_id]
  end
end
