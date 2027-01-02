defmodule Firmowid.Guidance.News.Delivery do
  @moduledoc """
  That an issue of the news email (`Firmowid.Guidance.News`) goes to a person: one per person and
  issue, also when they belong to several companies. It is created before the email is sent and
  gets `sent_at` once it was accepted for delivery, so a person with a delivery is never picked
  again, whatever happened to the sending.
  """
  use Ash.Resource,
    domain: Firmowid.Guidance,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Resource

  require Resource

  postgres do
    table "news_deliveries"
    repo Firmowid.Repo

    references do
      reference :user, on_delete: :delete, index?: true
    end
  end

  actions do
    defaults [:read]

    create :claim do
      description "Record that the issue goes to the person, or return the record there already is."
      accept [:issue, :user_id]
      upsert? true
      upsert_identity :unique_issue_per_user
      upsert_fields []
      upsert_condition expr(false)
      return_skipped_upsert? true
    end

    update :mark_sent do
      description "Record that the email was accepted for delivery."
      accept []
      change set_attribute(:sent_at, &DateTime.utc_now/0)
    end
  end

  policies do
    # The dispatcher leaves out everyone who already has the issue.
    bypass {SystemActorRole, roles: [:cross_tenant_reader]} do
      authorize_if action_type(:read)
    end

    bypass [{SystemActorRole, roles: [:guidance_mailer]}, action(:claim)] do
      authorize_if always()
    end

    # The mailer bound to one organization touches only its members' deliveries.
    bypass [{SystemActorRole, roles: [:guidance_mailer]}, action([:read, :mark_sent])] do
      authorize_if expr(exists(user.member, organization_id == ^actor(:org_id)))
    end

    # The admin panel tells how many people got the issue.
    policy action_type(:read) do
      authorize_if actor_attribute_equals(:system_role, :superuser)
    end
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :issue, :string,
      allow_nil?: false,
      public?: true,
      description: "The issue's key in `Firmowid.Guidance.News.issues/0`."

    attribute :sent_at, :utc_datetime,
      public?: true,
      description: "When the email was accepted for delivery; empty until then."

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :user, Firmowid.Core.User do
      allow_nil? false
    end
  end

  identities do
    identity :unique_issue_per_user, [:issue, :user_id]
  end
end
