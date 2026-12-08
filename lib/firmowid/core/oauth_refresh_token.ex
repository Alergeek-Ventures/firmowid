defmodule Firmowid.Core.OauthRefreshToken do
  @moduledoc "OAuth refresh tokens, removed with their account or company."
  use Ash.Resource,
    otp_app: :firmowid,
    domain: Firmowid.Core,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshAuthentication.Oauth2Server.RefreshTokenResource],
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Core.Changes.ExpungeExpiredRefreshTokens
  alias Firmowid.Core.Changes.RequireActiveOauthUser
  alias Firmowid.Resource

  require Resource

  postgres do
    table "oauth_refresh_tokens"
    repo Firmowid.Repo

    references do
      reference :user, on_delete: :delete
      reference :organization, on_delete: :delete
    end
  end

  code_interface do
    define :read, action: :read
    define :list, action: :list
    define :issue, action: :issue
    define :rotate, action: :rotate
    define :revoke, action: :revoke
    define :expunge_expired, action: :expunge_expired
  end

  actions do
    defaults [:read]

    read :list do
      description "List refresh tokens, optionally filtered by user."
      argument :user_id, :uuid

      prepare build(filter: expr(user_id == ^arg(:user_id))) do
        where present(:user_id)
      end
    end

    create :issue do
      description "Persist a newly issued OAuth refresh token."

      accept [
        :id,
        :chain_id,
        :generation,
        :token_hash,
        :client_id,
        :user_id,
        :scope,
        :resource_uri,
        :expires_at
      ]

      change RequireActiveOauthUser
    end

    update :rotate do
      description "Rotate a refresh token onto a successor and mark the predecessor used."
      primary? true
      argument :rotated_to_id, :uuid_v7, allow_nil?: false
      accept []

      change filter(
               expr(
                 exists(
                   user.member,
                   is_nil(archived_at) and
                     (is_nil(parent(organization_id)) or
                        organization_id == parent(organization_id))
                 )
               )
             )

      change Firmowid.Core.Changes.RequireGrantTenant

      change AshAuthentication.Oauth2Server.Changes.RotateRefreshToken
    end

    update :revoke do
      description "Revoke a refresh token so it can no longer be exchanged."
      accept []
      change atomic_update(:revoked_at, expr(now()))
    end

    destroy :expunge_expired do
      description "Remove expired, revoked and rotated refresh tokens without waiting for a lock."
      change ExpungeExpiredRefreshTokens
    end
  end

  policies do
    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      authorize_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
    # Grants issued before the organization was chosen on the consent screen have none.
    global? true
  end

  attributes do
    attribute :id, :uuid_v7 do
      primary_key? true
      allow_nil? false
      default &Ash.UUIDv7.generate/0
      writable? true
      public? true
    end

    attribute :token_hash, :string do
      allow_nil? false
      public? true
    end

    attribute :client_id, :uuid_v7 do
      allow_nil? false
      public? true
    end

    attribute :scope, :string do
      allow_nil? false
      public? true
    end

    attribute :resource_uri, :string do
      allow_nil? false
      public? true
    end

    attribute :expires_at, :utc_datetime_usec do
      allow_nil? false
      public? true
    end

    attribute :chain_id, :uuid_v7 do
      allow_nil? false
      public? true
    end

    attribute :rotated_to_id, :uuid_v7 do
      public? true
    end

    attribute :rotated_at, :utc_datetime_usec do
      public? true
    end

    attribute :revoked_at, :utc_datetime_usec do
      public? true
    end

    attribute :generation, :integer do
      allow_nil? false
      default 0
      public? true
    end

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :user, Firmowid.Core.User do
      allow_nil? false
      attribute_public? true
      attribute_writable? true
    end

    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? true
      public? true
    end
  end

  identities do
    identity :by_token_hash, [:token_hash], all_tenants?: true
  end
end
