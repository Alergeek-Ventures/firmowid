defmodule Firmowid.Finances.Transaction.Actions.MissingInvoices do
  @moduledoc "Reads `Firmowid.Invoicing.MissingInvoices` for whoever runs the action."
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Invoicing.MissingInvoices
  alias Firmowid.Scope

  # A company API key's account may run it too, which `Scope.new!/2` does not take.
  @impl true
  def run(input, _opts, context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}
    {:ok, MissingInvoices.summary(input.arguments[:month], scope)}
  end
end
