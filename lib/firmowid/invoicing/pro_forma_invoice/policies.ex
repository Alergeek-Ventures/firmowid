defmodule Firmowid.Invoicing.ProFormaInvoice.Policies do
  @moduledoc "Authorization policies for pro formas."
  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.IsSystemActor
  alias Firmowid.Checks.SystemActorRole

  policies do
    bypass {SystemActorRole, roles: [:sales_invoice_processor]} do
      authorize_if action_type(:read)
      authorize_if action(:record_email)
    end

    # A payment may be for a pro forma, so automatic matching leaves it to a person.
    bypass {SystemActorRole, roles: [:invoice_matcher]} do
      authorize_if action(:without_invoice)
    end

    policy IsSystemActor do
      forbid_if always()
    end

    policy action_type(:read) do
      # Refused, not filtered to nothing, so `Ash.can?/2` tells who may open the pages.
      access_type :strict
      authorize_if {AtLeastRole, role: :invoicing}
      authorize_if {ActorRole, role: :sales_invoicing}
    end

    policy action_type([:create, :update, :destroy, :action]) do
      authorize_if {AtLeastRole, role: :accountant}
      authorize_if {ActorRole, role: :sales_invoicing}
    end

    # Only the e-mail job knows how the sending ended.
    policy action(:record_email) do
      forbid_if always()
    end
  end
end
