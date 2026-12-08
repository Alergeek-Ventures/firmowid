defmodule Firmowid.Core.OauthAuthorizationCode do
  @moduledoc "OAuth authorization codes, removed with their account or company."
  use Ash.Resource,
    otp_app: :firmowid,
    domain: Firmowid.Core,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshAuthentication.Oauth2Server.AuthorizationCodeResource],
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Core.Changes.ExpungeExpiredAuthorizationCodes
  alias Firmowid.Core.Changes.RequireActiveOauthUser
  alias Firmowid.Core.Changes.RequireOauthConsent
  alias Firmowid.Resource

  require Resource

  postgres do
    table "oauth_authorization_codes"
    repo Firmowid.Repo

    references do
      reference :user, on_delete: :delete
      reference :organization, on_delete: :delete
    end
  end

  code_interface do
    define :read, action: :read
    define :list, action: :list
    define :destroy, action: :destroy
    define :create, action: :create
    define :consume, action: :consume
    define :expunge_expired, action: :expunge_expired
  end

  actions do
    defaults [:read, :destroy]

    read :list do
      description "List authorization codes, optionally filtered by user."
      argument :user_id, :uuid

      prepare build(filter: expr(user_id == ^arg(:user_id))) do
        where present(:user_id)
      end
    end

    create :create do
      description "Issue a PKCE authorization code for an OAuth client and user."

      accept [
        :client_id,
        :user_id,
        :redirect_uri,
        :code_challenge,
        :scope,
        :resource_uri,
        :expires_at
      ]

      change RequireActiveOauthUser
      change RequireOauthConsent
    end

    update :consume do
      description "Mark an authorization code as used after a successful token exchange."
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

      validate absent(:consumed_at) do
        message "code already used"
      end

      change atomic_update(:consumed_at, expr(now()))
    end

    destroy :expunge_expired do
      description "Remove expired and consumed authorization codes without waiting for a lock."
      change ExpungeExpiredAuthorizationCodes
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
    uuid_v7_primary_key :id

    attribute :client_id, :uuid_v7 do
      allow_nil? false
      public? true
    end

    attribute :redirect_uri, :string do
      allow_nil? false
      public? true
    end

    attribute :code_challenge, :string do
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

    attribute :consumed_at, :utc_datetime_usec do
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
end
