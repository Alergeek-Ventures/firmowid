defmodule Firmowid.Finances.Transaction.Refunds do
  @moduledoc """
  What an incoming transfer has left after the sales invoices it pays, and the outgoing transfers
  that give an overpayment back.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource

  alias AshMoney.Types.Money
  alias Firmowid.Finances.Transaction
  alias Firmowid.Finances.Transaction.Types

  actions do
    update :connect_refund do
      description "Link an outgoing transfer to the overpaid incoming one it gives money back from."
      accept [:refunded_transaction_id]
      require_attributes [:refunded_transaction_id]
      require_atomic? false

      change get_and_lock_for_update()
      change Firmowid.Finances.Changes.ConnectRefund
    end

    update :disconnect_refund do
      description "Unlink a refund from the overpaid transfer without changing either bank transaction."
      accept []
      change set_attribute(:refunded_transaction_id, nil)
    end

    action :refund_suggestions, {:array, Types.RefundSuggestion} do
      description "Find overpaid incoming transfers a pending outgoing one may give back, best match first."

      argument :transaction_id, :uuid,
        allow_nil?: false,
        description: "ID of a pending outgoing transfer."

      run Firmowid.Finances.Transaction.Actions.RefundSuggestions
    end
  end

  relationships do
    belongs_to :refunded_transaction, Transaction do
      description "The overpaid incoming transfer this outgoing one gives money back from."
      allow_nil? true
      attribute_writable? true
    end

    has_many :refunds, Transaction do
      description "Outgoing transfers that gave back a part of this one."
      destination_attribute :refunded_transaction_id
    end
  end

  aggregates do
    sum :assigned_amount, :sales_invoices_join_assoc, :amount do
      description "What the transfer paid of its sales invoices, without links that settle a whole invoice."
    end

    # Outgoing transfers have negative amounts.
    sum :refunds_amount, :refunds, :amount
  end

  calculations do
    calculate :unassigned_amount,
              Money,
              expr(
                if amount[:amount] <= 0 or exists(cost_invoices, true) or
                     exists(sales_invoices_join_assoc, is_nil(amount)) or
                     exists(expected_transactions, true) do
                  composite_type(%{currency: amount[:currency], amount: 0}, Money)
                else
                  composite_type(
                    %{
                      currency: amount[:currency],
                      amount:
                        amount[:amount] -
                          if(is_nil(assigned_amount), do: 0, else: assigned_amount[:amount]) +
                          if(is_nil(refunds_amount), do: 0, else: refunds_amount[:amount])
                    },
                    Money
                  )
                end
              ) do
      public? true

      description "What an incoming transfer has left after the invoices it pays and the refunds made from it. " <>
                    "Zero when it settled something whole: then the parts are not known."
    end

    calculate :overpaid?,
              :boolean,
              expr(exists(sales_invoices, true) and unassigned_amount[:amount] > 0) do
      public? true

      description "Whether the transfer paid its sales invoices and still has money left to assign or give back."
    end

    calculate :has_refunded_transaction?, :boolean, expr(not is_nil(refunded_transaction_id)) do
      public? true
      description "Whether the transfer gives back an overpayment."
    end
  end
end
