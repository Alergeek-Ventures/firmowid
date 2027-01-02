defmodule Firmowid.Guidance.News.Approval do
  @moduledoc """
  That a person approved an issue of the news email (`Firmowid.Guidance.News`) for sending.
  The fingerprint is of what they saw: once the issue's texts, post or day change, the approval
  no longer counts and the issue waits for a new one. Withdrawing it stops the emails not sent yet.
  """
  use Ash.Resource,
    domain: Firmowid.Guidance,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Resource

  require Resource

  postgres do
    table "news_approvals"
    repo Firmowid.Repo

    references do
      # The approval stays after the account of the person who gave it is deleted.
      reference :approved_by, on_delete: :nilify
    end
  end

  actions do
    defaults [:read]

    create :approve do
      description "Approve an issue of the news email for sending, as it is now."
      accept [:issue, :fingerprint]
      upsert? true
      upsert_identity :unique_issue
      upsert_fields [:fingerprint, :approved_by_id, :updated_at]

      change relate_actor(:approved_by)
    end

    destroy :withdraw do
      description "Withdraw the approval: nobody else gets the issue until it is approved again."
    end
  end

  policies do
    # The dispatcher and the mailer check that the issue is approved.
    bypass {SystemActorRole, roles: [:cross_tenant_reader, :guidance_mailer]} do
      authorize_if action_type(:read)
    end

    policy always() do
      description "Only a superuser in their own session, never one working as a customer."
      forbid_if expr(not is_nil(^actor([:__metadata__, :token_claims, "impersonator_id"])))
      authorize_if actor_attribute_equals(:system_role, :superuser)
    end
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :issue, :string,
      allow_nil?: false,
      public?: true,
      description: "The issue's key in `Firmowid.Guidance.News.issues/0`."

    attribute :fingerprint, :string,
      allow_nil?: false,
      public?: true,
      description: "What was approved (`Firmowid.Guidance.News.fingerprint/1`)."

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :approved_by, Firmowid.Core.User do
      allow_nil? true
    end
  end

  identities do
    identity :unique_issue, [:issue]
  end
end
