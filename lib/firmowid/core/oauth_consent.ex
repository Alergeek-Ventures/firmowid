defmodule Firmowid.Core.OauthConsent do
  @moduledoc """
  An OAuth connection: the consent a person gave an app (an OAuth client) in one
  company, shown in the settings as a connected app. Consents granted before the
  company was chosen on the consent screen have none.

  A connection is either absent or connected with a scope. The OAuth server's
  approval (`AshAuthentication.Oauth2Server.Authorize.grant_consent!/5`) creates it
  through `:grant`, or widens its scope by the newly approved one; a scope never
  narrows. It ends in one of five ways, all through
  `Firmowid.Core.OauthConsent.Disconnection`:

  | Ending | Connections |
  | --- | --- |
  | the person disconnects the app (`:disconnect`) | that one |
  | the person leaves a company (their member is archived) | the company's and those without one |
  | the person's password changes or is reset | all of the person's |
  | the person's account is deleted | all of the person's |
  | the company is deleted | all in the company |

  The person may set a connection to read only (`:set_read_only`). From the app's next call
  on, everything that changes something is refused: tools of the MCP server
  (`FirmowidMcp.Router`), issuing in a widget it opened before
  (`FirmowidMcp.Invoicing.Views.Issue`), ending a session from its card
  (`FirmowidMcp.Timetracker.Views.CurrentSession`) and the routes of the `api` scope
  (`FirmowidMcp.Utilities.ReadOnlyConnection`). A new connection may read and write, and a
  repeated approval leaves the setting as it is.

  The grants live only while their connection is connected: an authorization code
  is issued only while the consent covers its scope, and ending the connection
  revokes its refresh tokens and registered access tokens and deletes its codes.
  Exchanging a code or a refresh token does not read the consent again; the ending's
  revocation reaches every grant the exchange saved. Deleting a company locks its
  row before it ends the connections, and an approval or exchange in the company
  holds that row first, so none of them saves a grant while the deletion runs.

  Every path in this lifecycle, and every path that changes memberships or
  invitations, takes a person's locks in the order `Firmowid.Core` describes.
  """
  use Ash.Resource,
    otp_app: :firmowid,
    domain: Firmowid.Core,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Core.Changes.RequireActiveOauthUser
  alias Firmowid.Core.OauthConsent.Disconnection
  alias Firmowid.Resource

  require Resource

  postgres do
    table "oauth_consents"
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
    define :set_read_only, action: :set_read_only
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

    update :set_read_only do
      description "Set whether the app may only read."
      accept [:read_only]
    end

    destroy :disconnect do
      description "Revoke the client's access in the consent's organization and remove the consent."
      # The revocation runs several bulk operations before the row is destroyed.
      require_atomic? false

      change before_action(fn changeset, _context ->
               case Disconnection.revoke_grants({:connection, changeset.data}) do
                 :ok -> changeset
                 {:error, error} -> Ash.Changeset.add_error(changeset, error)
               end
             end)
    end
  end

  # The OAuth server grants a connection with no actor, so a policy cannot refuse an
  # entry here; `FirmowidWeb.Auth.Utilities.ConsentOrganization` refuses the authorization.
  policies do
    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      authorize_if always()
    end

    # The superuser worksheet counts an organization's AI assistant connections.
    bypass action(:list) do
      authorize_if actor_attribute_equals(:system_role, :superuser)
    end

    # The guidance email about the ChatGPT plugin skips the members of its organization who
    # connected it.
    bypass [{Firmowid.Checks.SystemActorRole, roles: [:guidance_mailer]}, action(:read)] do
      authorize_if expr(organization_id == ^actor(:org_id))
    end

    # A person reads, limits to reading and disconnects their own connected AI apps. Only the consent's
    # own user disconnects the app, so the revocation runs for the person who granted
    # it. Removing the row alone would leave the app's tokens alive, so `:destroy` is
    # left to the disconnection, under the authentication context.
    policy action([:read, :list, :set_read_only, :disconnect]) do
      authorize_if expr(user_id == ^actor(:id))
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

    attribute :read_only, :boolean do
      allow_nil? false
      default false
      public? true
      description "Whether the app may only read."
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
