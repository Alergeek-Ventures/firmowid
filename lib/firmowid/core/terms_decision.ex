# The primary read serves the Organization's aggregate of the latest decision.
# credo:disable-for-this-file AshCredo.Check.Design.MissingCodeInterface
defmodule Firmowid.Core.TermsDecision do
  @moduledoc """
  The owner's decision on a version of the Terms of Service and the Privacy Policy
  (`Firmowid.Core.Terms`), taken on behalf of their organization: accepted or
  rejected, with when, from which IP address and in which browser, as proof of the
  acceptance.

  Append-only: the owner may change their mind until the version takes effect, and
  each change is a new record. The latest one for the current version counts (the
  Organization `:terms_accepted?` calculation).
  """
  use Ash.Resource,
    domain: Firmowid.Core,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    simple_notifiers: [Firmowid.Core.Notifiers.InboxChanged]

  alias Firmowid.Checks.ActorRole
  alias Firmowid.Core.Terms

  postgres do
    table "terms_decisions"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete, index?: true
      # The decision stays the organization's after its former owner deletes their account.
      reference :user, on_delete: :nilify
    end
  end

  actions do
    defaults [:read]

    create :decide do
      description "Record the owner's decision on the current version of the legal texts for their organization."
      accept [:decision, :ip_address, :user_agent]

      change set_attribute(:version, &Terms.version/0)
      change relate_actor(:user)
    end
  end

  policies do
    bypass actor_attribute_equals(:system_role, :superuser) do
      authorize_if action_type(:read)
    end

    policy action_type(:read) do
      description "The owner reads the decisions on their organization."
      authorize_if expr(organization.owner_id == ^actor(:id))
    end

    # The actor's member comes with its organization (see `Firmowid.Core.load_member/2`), and
    # `ActorRole` keeps it to the organization the decision is recorded in.
    policy action(:decide) do
      description "Only the owner decides for their organization, never a superuser working as them."
      forbid_if expr(not is_nil(^actor([:__metadata__, :token_claims, "impersonator_id"])))
      forbid_unless {ActorRole, role: :admin}
      authorize_if expr(^actor([:member, :organization, :owner_id]) == ^actor(:id))
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  # Decisions are append-only with no update action, so only their creation time is meaningful.
  # credo:disable-for-next-line AshCredo.Check.Design.MissingTimestamps
  attributes do
    uuid_v7_primary_key :id

    attribute :version, :string,
      allow_nil?: false,
      public?: true,
      description: "The version of the legal texts decided on (`Firmowid.Core.Terms.version/0`)."

    attribute :decision, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:accepted, :rejected]]

    attribute :ip_address, :string,
      allow_nil?: false,
      public?: true,
      description: "The address the decision came from."

    attribute :user_agent, :string,
      public?: true,
      description: "The browser's `User-Agent` header; nil when it sent none."

    create_timestamp :inserted_at, type: :utc_datetime_usec, public?: true
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :user, Firmowid.Core.User do
      allow_nil? true
      public? true
      description "The owner who decided; nil once they deleted their account."
    end
  end
end
