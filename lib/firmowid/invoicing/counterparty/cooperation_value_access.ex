defmodule Firmowid.Invoicing.Counterparty.CooperationValueAccess do
  @moduledoc """
  Who reads a counterparty's cooperation value. It totals the invoices matched to
  payments, which `:sales_invoicing` does not see.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.ActorRole

  # The calculation reads the payment status itself, so the field policy on the invoice
  # does not cover it. A calculation is private, hence `:include`.
  field_policies do
    private_fields :include

    field_policy :cooperation_value do
      forbid_if {ActorRole, role: :sales_invoicing}
      authorize_if always()
    end

    field_policy :* do
      authorize_if always()
    end
  end
end
