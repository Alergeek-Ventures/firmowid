defmodule Firmowid.Core.SupportAccess do
  @moduledoc """
  A team member's entry into a customer's account: who entered, as whom, in which
  organization, when it started and when it ended.

  A row is written before the entry starts (see
  `FirmowidWeb.Admin.Controllers.Impersonation`) and ended when the server observes
  the entry ending. A browser closed without returning leaves the end unknown:
  `ended_at` stays nil and `expires_at` holds the latest moment the session could
  have ended, read from the issued token's expiry. That token lives an hour, so
  the latest end is an hour after the entry started. A server that observes the
  end only after that hour (a forgotten tab touched the next day) records
  `expires_at`, never a later time: the register does not claim the entry worked
  longer than its token could.

  The e-mail addresses are copied as text next to nullable references, so the
  register survives deleting either person's account. The organization's deletion
  removes its rows.
  """
  use Ash.Resource,
    domain: Firmowid.Core,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Core.User
  alias Firmowid.Resource
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Resource

  @register_limit 10

  postgres do
    table "support_accesses"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
      reference :owner, on_delete: :nilify
      reference :team_member, on_delete: :nilify
    end
  end

  code_interface do
    define :list, action: :list
    define :get, action: :read, get_by: [:id]
    define :record, action: :record
    define :end_access, action: :end_access
  end

  actions do
    defaults [:read]

    read :list do
      description "List the latest entries into the organization's account, newest first."
      prepare build(sort: [started_at: :desc, id: :desc], limit: @register_limit)
    end

    create :record do
      description "Record that the acting team member entered the organization's account."
      accept [:owner_id, :owner_email, :team_member_email, :started_at, :expires_at]

      change relate_actor(:team_member)
    end

    update :end_access do
      description "End the entry at the current time, or at its expiry when that already passed; an ended entry keeps its first end time."
      accept []

      # The data layer keeps the first end time, so two teardown paths racing on
      # the same session cannot move it. An entry found only after its token
      # expired ended at that expiry: the register never claims an end later than
      # the session could have worked.
      change atomic_update(
               :ended_at,
               expr(
                 if is_nil(ended_at) do
                   if now() > expires_at do
                     expires_at
                   else
                     now()
                   end
                 else
                   ended_at
                 end
               )
             )
    end
  end

  policies do
    # Session teardown runs after the impersonated owner is already the actor, or
    # with no actor at all when their token was revoked. The server-side session
    # names the row and its organization, so this internal role may read and end
    # only rows of that organization.
    bypass [{SystemActorRole, roles: [:support_access_recorder]}, action([:read, :end_access])] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    policy action_type(:read) do
      description "Only the team sees the register."
      authorize_if actor_attribute_equals(:system_role, :superuser)
    end

    policy action(:record) do
      description "Only a superuser entering the account starts an entry."
      authorize_if actor_attribute_equals(:system_role, :superuser)
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :team_member_email, :string,
      public?: true,
      allow_nil?: false,
      description: "The team member's e-mail at the time of the entry, kept after their account is deleted."

    attribute :owner_email, :string,
      public?: true,
      allow_nil?: false,
      description: "The owner's e-mail at the time of the entry, kept after their account is deleted."

    attribute :started_at, :utc_datetime_usec,
      public?: true,
      allow_nil?: false,
      description: "When the entry started."

    attribute :ended_at, :utc_datetime_usec,
      public?: true,
      description:
        "When the entry ended: the time the server observed it, never later than `expires_at`; nil when never observed."

    attribute :expires_at, :utc_datetime_usec,
      public?: true,
      allow_nil?: false,
      description: "The latest moment the entry could end: the expiry of the issued session token."

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :team_member, User do
      allow_nil? true
      public? true
      description "The team member who entered; nil once their account is deleted."
    end

    belongs_to :owner, User do
      allow_nil? true
      public? true
      description "The owner whose account was entered; nil once their account is deleted."
    end
  end

  @doc """
  Records that the superuser started using the owner's account, keeping the end
  unknown no later than the issued token's expiry.
  """
  @spec record_entry!(User.t(), User.t(), binary(), map()) :: t()
  def record_entry!(%User{} = team_member, %User{} = owner, organization_id, claims) when is_binary(organization_id) do
    expires_at =
      claims
      |> Map.fetch!("exp")
      |> DateTime.from_unix!()

    record!(
      %{
        owner_id: owner.id,
        owner_email: to_string(owner.email),
        team_member_email: to_string(team_member.email),
        started_at: DateTime.utc_now(),
        expires_at: expires_at
      },
      scope: %Scope{actor: team_member, tenant: organization_id}
    )
  end

  @doc """
  Ends the entry identified by the impersonated session, if it is still open.

  The organization comes from the same server-side session as the id, so a row of
  another organization is never touched.
  """
  @spec end_entry(binary(), binary()) :: :ok
  def end_entry(access_id, organization_id) when is_binary(access_id) and is_binary(organization_id) do
    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :support_access_recorder},
      tenant: organization_id
    }

    case get(access_id, scope: scope, not_found_error?: false) do
      # The organization was deleted with its rows.
      {:ok, nil} ->
        :ok

      # Another tab ended it first.
      {:ok, %{ended_at: %DateTime{}}} ->
        :ok

      {:ok, access} ->
        end_access!(access, %{}, scope: scope)
        :ok
    end
  end

  @doc "Lists the latest entries into the organization's account for the team."
  @spec list_register(binary(), User.t()) :: [t()]
  def list_register(organization_id, %User{} = actor) when is_binary(organization_id) do
    list!(%{}, scope: %Scope{actor: actor, tenant: organization_id})
  end
end
