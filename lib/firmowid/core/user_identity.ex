defmodule Firmowid.Core.UserIdentity do
  @moduledoc """
  OAuth identity resource for `ash_authentication`.

  Stores the link between a user and an external OAuth provider (see `Firmowid.Core.IdentityProvider`).

  The `AshAuthentication.UserIdentity` extension auto-generates all attributes,
  actions, and internal plumbing.
  """
  use Ash.Resource,
    domain: Firmowid.Core,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAuthentication.UserIdentity]

  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Core
  alias Firmowid.Resource

  require Ash.Query
  require Resource

  @authentication_context %{private: %{ash_authentication?: true}}

  @doc """
  The connection of a provider account to whichever account has it, `nil` when none does. Read in the
  authentication context, as a user may not see another account's.
  """
  @spec connected(atom(), String.t()) :: Ash.Resource.Record.t() | nil
  def connected(provider, uid) do
    strategy = to_string(provider)

    __MODULE__
    |> Ash.Query.filter(strategy == ^strategy and uid == ^uid)
    |> Ash.Query.set_context(@authentication_context)
    |> Ash.read_one!()
  end

  @doc "Disconnects the user's accounts of a provider, but the one with the `:except` id."
  @spec disconnect(Ash.Resource.Record.t(), atom(), keyword()) :: :ok
  def disconnect(user, provider, opts \\ []) do
    user.id
    |> Core.read_user_identity_for_strategy!(to_string(provider), actor: user)
    |> Enum.reject(&(&1.uid == opts[:except]))
    |> Enum.each(&destroy!(&1, actor: user))
  end

  postgres do
    table "user_identities"
    repo Firmowid.Repo
  end

  user_identity do
    user_resource Firmowid.Core.User
  end

  code_interface do
    define :read, action: :read
    define :destroy, action: :destroy
    define :upsert, action: :upsert
  end

  actions do
    read :read_for_user_and_strategy do
      description "Fetch a user identity for a specific user and auth strategy."
      argument :user_id, :uuid, allow_nil?: false
      argument :strategy, :string, allow_nil?: false

      filter expr(user_id == ^arg(:user_id) and strategy == ^arg(:strategy))
    end
  end

  policies do
    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if expr(user_id == ^actor(:id))
      authorize_if {SystemActorRole, roles: [:sign_up_follower]}
    end

    policy action_type(:destroy) do
      authorize_if expr(user_id == ^actor(:id))
    end

    policy action(:upsert) do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    Resource.firmowid_timestamps()
  end
end
