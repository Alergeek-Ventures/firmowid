defmodule Firmowid.Core.OauthConsent do
  @moduledoc "OAuth consent grants, including account-bound deletion cleanup."
  use Ash.Resource,
    otp_app: :firmowid,
    domain: Firmowid.Core,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.AccountCleanup
  alias Firmowid.Core.Changes.RequireActiveOauthUser
  alias Firmowid.Core.OauthConsent.Changes.RevokeConnection
  alias Firmowid.Resource

  require Resource

  postgres do
    table "oauth_consents"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
    end
  end

  code_interface do
    define :read, action: :read
    define :list, action: :list
    define :destroy, action: :destroy
    define :disconnect, action: :disconnect
    define :grant, action: :grant
  end

  actions do
    defaults [:read, :destroy]

    read :list do
      description "List OAuth consents, optionally filtered by user."
      argument :user_id, :uuid

      prepare build(filter: expr(user_id == ^arg(:user_id))) do
        where present(:user_id)
      end
    end

    create :grant do
      description "Record or refresh a user's granted OAuth scopes for a client."
      upsert? true
      upsert_identity :by_user_client
      accept [:user_id, :client_id, :scope]
      change RequireActiveOauthUser
      change set_attribute(:granted_at, &DateTime.utc_now/0)
    end

    destroy :disconnect do
      description "Revoke the client's access in the consent's organization and remove the consent."
      # The change runs several bulk operations before the row is destroyed.
      require_atomic? false
      change RevokeConnection
    end
  end

  policies do
    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      authorize_if always()
    end

    # The superuser worksheet counts an organization's AI assistant connections.
    bypass action(:list) do
      authorize_if actor_attribute_equals(:system_role, :superuser)
    end

    # The cleanup system actor handles the records of the user it cleans up; a
    # person reads and disconnects their own connected AI apps. Checks inside a
    # policy are alternatives.
    policy action([:read, :list]) do
      authorize_if AccountCleanup
      authorize_if expr(user_id == ^actor(:id))
    end

    # Only the consent's own user disconnects the app, so the revocation runs for
    # the person who granted it.
    policy action(:disconnect) do
      authorize_if expr(user_id == ^actor(:id))
    end

    # Removing the row alone would leave the app's tokens alive, so only the
    # account cleanup path, which revokes the user's OAuth records first, destroys it.
    policy action(:destroy) do
      authorize_if AccountCleanup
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

    attribute :scope, :string do
      allow_nil? false
      public? true
    end

    attribute :granted_at, :utc_datetime_usec do
      allow_nil? false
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
    identity :by_user_client, [:user_id, :client_id]
  end
end
