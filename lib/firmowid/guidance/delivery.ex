defmodule Firmowid.Guidance.Delivery do
  @moduledoc """
  That a guidance email (`Firmowid.Guidance`) went out to an organization's members, or
  that it does not apply to the organization. One per organization and email, so an email
  never goes out twice; the moment it went out spaces out the next one.
  """
  use Ash.Resource,
    domain: Firmowid.Guidance,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Resource

  require Resource

  postgres do
    table "guidance_deliveries"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :record do
      description "Record that a guidance email went out to the organization, or does not apply to it."
      accept [:email, :outcome, :variant]
    end
  end

  policies do
    # The dispatcher reads every organization's deliveries to find the emails due.
    bypass {SystemActorRole, roles: [:cross_tenant_reader]} do
      authorize_if action_type(:read)
    end

    # The mailer bound to one organization reads and records only that organization's.
    bypass {SystemActorRole, roles: [:guidance_mailer]} do
      authorize_if action_type([:read, :create])
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :email, :atom,
      allow_nil?: false,
      public?: true,
      description: "The email's key in `Firmowid.Guidance.emails/0`."

    attribute :outcome, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:sent, :skipped]],
      description: "Whether the email went out, or was skipped as not applying to the organization."

    attribute :variant, :atom,
      public?: true,
      description: "Which variant of the email went out, as the email names it."

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end
  end

  identities do
    identity :unique_email, [:email]
  end
end
