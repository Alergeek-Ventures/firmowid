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

  The grants live only while their connection is connected: an authorization code
  is issued only while the consent covers its scope, and ending the connection
  revokes its refresh tokens and registered access tokens and deletes its codes.
  Exchanging a code or a refresh token does not read the consent again; the ending's
  revocation reaches every grant the exchange saved. Deleting a company has one
  exception: a connection approved while the deletion runs can still have an access
  token registered after the deletion revoked the company's tokens. The token stays
  registered but is refused, as it names a company in which its person has no member.

  Lock order: every path that ends, grants or uses a connection takes a person's
  locks in this order, several of a kind by id:

  1. members (the person's memberships in companies);
  2. the person's connections;
  3. the person's account row;
  4. the person's grants, then the app;
  5. the company's row.

  The OAuth server's approval locks the connection, then `:grant` locks the person
  (`Firmowid.Core.Changes.RequireActiveOauthUser`). Issuing a code and exchanging a
  grant lock the person and then their grants, and reference the company's row
  last; they never lock a member or a connection. Disconnecting an app and changing
  or resetting a password lock the connections, then the person. Leaving a company
  archives the member before it ends the connections. Deleting a company locks its
  members first and ends its connections, locking no person, before it locks its
  row. Deleting an account locks its members and those of every company it owns in
  one statement, then its connections and those in the companies it owns in
  another, then ends its connections, deletes the companies it owns and deletes its
  row last. A plan change locks the company's members, then its row only against
  other writes of it (`FOR NO KEY UPDATE`, so an exchange can still reference it),
  and switches members off one by one in id order.

  The order holds per person, not across people: deleting an owner's account takes
  other people's grants after the owner's row and after the row of a company it
  deleted earlier, and a switch-off locks one member, their connections and account
  before the next member. That closes no cycle. Such a path locks the members and
  connections of everyone it reaches before their account and grants, each kind in
  one statement or in id order, so a path that also locks members or connections
  queues on them first. The paths that lock neither (issuing a code, exchanging a
  grant) hold only their person's account and grants, and wait only for those
  grants and for a reference to the company's row; only the company's deletion
  locks that row against references, after it has taken the grants in it.

  The rule leaves out what deleting a company removes besides these rows
  (`Firmowid.Core.OrganizationCleanup.remove_dependents/1`: invoices, payments and
  the like) and redeeming an invitation, which locks the person before it restores
  their member.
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

    # A person reads and disconnects their own connected AI apps. Only the consent's
    # own user disconnects the app, so the revocation runs for the person who granted
    # it. Removing the row alone would leave the app's tokens alive, so `:destroy` is
    # left to the disconnection, under the authentication context.
    policy action([:read, :list, :disconnect]) do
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
