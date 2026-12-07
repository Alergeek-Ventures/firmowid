# credo:disable-for-this-file AshCredo.Check.Refactor.LargeResource
defmodule Firmowid.Core.User do
  @moduledoc """
  An account: the person who signs in.

  Handles authentication (password + Google OAuth) and organization
  membership; the person's name, avatar, role and profile details live on the
  organization `member`.
  No multitenancy — users sit above tenancy; the account may work in the
  organization of each of its active (non-archived) members, the session
  selects which one, and an account without one is in onboarding.

  Authentication is managed by `ash_authentication`:
  - Password strategy with Argon2 hashing
  - Google OAuth2 with `UserIdentity` for provider links
  - Token-based confirmation and password reset
  """
  use Ash.Resource,
    domain: Firmowid.Core,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAuthentication],
    notifiers: [Ash.Notifier.PubSub]

  use Gettext, backend: Firmowid.Gettext

  alias AshAuthentication.Strategy.Password.PasswordValidation
  alias Firmowid.Checks.OrganizationMemberAdmin
  alias Firmowid.Checks.RecentSignIn
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Core.Member
  alias Firmowid.Core.Secrets
  alias Firmowid.Core.Services.GoogleAvatarImporter
  alias Firmowid.Core.Terms
  alias Firmowid.Core.User.Actions.UpdateCurrentProfile
  alias Firmowid.Core.User.Changes.RevokeAuthentication
  alias Firmowid.Core.UserIdentity
  alias Firmowid.Core.UserRole
  alias Firmowid.Resource

  require Ash.Query
  require Resource

  postgres do
    table "users"
    repo Firmowid.Repo
  end

  authentication do
    tokens do
      enabled? true
      token_resource Firmowid.Core.Token
      signing_secret Secrets
      store_all_tokens? true
      require_token_presence_for_authentication? true
    end

    strategies do
      password :password do
        identity_field :email
        hashed_password_field :hashed_password
        hash_provider AshAuthentication.Argon2Provider
        confirmation_required? false

        resettable do
          sender Firmowid.Core.Senders.PasswordResetSender
        end
      end

      google do
        client_id Secrets
        client_secret Secrets
        redirect_uri Secrets
        identity_resource UserIdentity
      end

      remember_me :remember_me do
        token_lifetime {30, :days}
      end
    end

    add_ons do
      confirmation :confirm do
        # Monitor email changes. The Google action also checks the returned account:
        # skipped upserts can bypass the confirmation add-on's conflict filter.
        monitor_fields [:email]

        # Google OAuth users are already verified by Google — skip the confirmation
        # flow and set confirmed_at immediately on registration. A password reset
        # proves the mailbox and replaces any password set before (with its sessions),
        # so it confirms the account too.
        auto_confirm_actions [:register_with_google, :password_reset_with_password]

        # Keep the existing address until the new owner confirms the change.
        confirm_on_update? true

        # Required since GHSA-3988-q8q7-p787: prevents email clients / security
        # scanners from auto-confirming accounts by pre-fetching confirmation links.
        require_interaction? true

        sender Firmowid.Core.Senders.ConfirmationSender
      end
    end
  end

  code_interface do
    define :get, action: :read, get_by: [:id]
    define :destroy, action: :destroy
    define :confirm, action: :confirm
    define :sign_in_with_remember_me, action: :sign_in_with_remember_me
    define :password_reset_with_password, action: :password_reset_with_password
    define :request_password_reset_with_password, action: :request_password_reset_with_password
    define :sign_in_with_token, action: :sign_in_with_token
    define :sign_in_with_password, action: :sign_in_with_password
    define :get_by_subject, action: :get_by_subject
    define :get_by_email, action: :get_by_email
    define :register_with_google, action: :register_with_google, args: [:user_info, :oauth_tokens]
  end

  actions do
    defaults [:read]

    read :list do
      description "List organization users with search, status, and role filters."
      argument :search, :string

      argument :status, :atom do
        constraints one_of: [:active, :archived]
      end

      argument :role, :atom do
        constraints one_of: UserRole.roles()
      end

      argument :limit, :integer, constraints: [min: 1, max: 100]

      prepare build(limit: arg(:limit)) do
        where present(:limit)
      end

      prepare fn query, _context ->
        tenant = query.tenant || raise "User :list action requires a tenant (organization_id)"
        Ash.Query.filter(query, exists(member, organization_id == ^tenant))
      end

      prepare build(
                filter:
                  expr(
                    contains(member.name, ^arg(:search)) or
                      contains(email, ^arg(:search))
                  )
              ) do
        where present(:search)
      end

      prepare build(filter: expr(is_nil(member.archived_at))) do
        where argument_equals(:status, :active)
      end

      prepare build(filter: expr(not is_nil(member.archived_at))) do
        where argument_equals(:status, :archived)
      end

      prepare build(filter: expr(member.role == ^arg(:role))) do
        where present(:role)
      end
    end

    read :get_org_user do
      description "Fetch a single user scoped to the current organization tenant."
      get_by [:id]

      prepare fn query, _context ->
        tenant =
          query.tenant || raise "User :get_org_user action requires a tenant (organization_id)"

        Ash.Query.filter(query, exists(member, organization_id == ^tenant))
      end
    end

    # ── Auth actions (auto-generated by ash_authentication) ─────────
    # :register_with_password,
    # :request_password_reset_with_password, :password_reset_with_password
    # are generated automatically by the password strategy.

    # Read-based sign-ins keep the user locked through the token-writing hooks,
    # so archival cannot revoke sessions before a concurrent sign-in saves one.
    read :sign_in_with_password do
      description "Sign in with a password while serializing token issuance with archival."
      get? true
      transaction? true

      argument :email, :ci_string, allow_nil?: false
      argument :password, :string, allow_nil?: false, sensitive?: true
      argument :remember_me, :boolean, allow_nil?: true

      prepare AshAuthentication.Strategy.Password.SignInPreparation
      # The "Remember me" box: the strategy's dispatcher sets the token as a cookie.
      prepare AshAuthentication.Strategy.RememberMe.MaybeGenerateTokenPreparation

      metadata :token, :string, allow_nil?: false
      metadata :remember_me, :map, allow_nil?: true
    end

    read :sign_in_with_token do
      description "Exchange a sign-in token while serializing session issuance with archival."
      get? true
      transaction? true

      argument :token, :string, allow_nil?: false, sensitive?: true

      prepare AshAuthentication.Strategy.Password.SignInWithTokenPreparation

      metadata :token, :string, allow_nil?: false
    end

    read :sign_in_with_remember_me do
      description "Restore a remembered session while serializing token issuance with archival."
      get? true
      transaction? true

      argument :token, :string, allow_nil?: false, sensitive?: true

      prepare AshAuthentication.Strategy.RememberMe.SignInPreparation

      # The session it mints is not a fresh sign-in (see `Firmowid.Checks.RecentSignIn`).
      prepare set_context(%{extra_token_claims: %{"remembered" => true}})

      metadata :token, :string, allow_nil?: false
    end

    update :confirm do
      description "Confirm the account, or a change of its email address, with an emailed token."
      accept [:email]
      require_atomic? false

      argument :confirm, :string, allow_nil?: false, public?: true

      change AshAuthentication.AddOn.Confirmation.ConfirmChange

      # The link proves the mailbox, not who holds the account: anyone can register an
      # account for an address they do not own, or point their own account at it. If
      # the owner of the mailbox then clicked the link, the account would carry their
      # address and the other person's credentials. So a confirmation counts only from
      # the account's holder, signed in to it.
      change before_action(fn changeset, context ->
               %{id: id} = changeset.data

               if match?(%{__struct__: __MODULE__, id: ^id}, context.actor),
                 do: changeset,
                 else:
                   Ash.Changeset.add_error(
                     changeset,
                     AshAuthentication.Errors.UnconfirmedUser.exception(
                       resource: __MODULE__,
                       field: :confirm,
                       confirmation_field: :confirmed_at
                     )
                   )
             end)

      change AshAuthentication.GenerateTokenChange

      metadata :token, :string, allow_nil?: false
    end

    # ── Google OAuth action ─────────────────────────────────────────
    create :register_with_google do
      description "Register or sign in a user through the Google OAuth strategy."
      primary? true
      argument :user_info, :map, allow_nil?: false
      argument :oauth_tokens, :map, allow_nil?: false, sensitive?: true
      # The "Remember me" box, set from the context below rather than taken as input.
      argument :remember_me, :boolean, allow_nil?: true, public?: false
      upsert? true
      upsert_identity :unique_email
      upsert_fields []
      # Existing Google identities and verified-email links must not count as new accounts.
      # A skipped conflict carries Ash's :upsert_skipped metadata on the returned user.
      upsert_condition expr(false)
      return_skipped_upsert? true

      # Canonical policy: auto-link only for provider-verified emails.
      # TODO: Make verified-email auto-linking configurable per organization
      # (opt-in policy) once org-level auth settings are introduced.

      change fn changeset, _ ->
        user_info = Ash.Changeset.get_argument(changeset, :user_info)
        email = Map.get(user_info, "email")

        verified_email =
          Map.get(user_info, "verified_email") || Map.get(user_info, "email_verified")

        cond do
          not is_binary(email) or email == "" ->
            Ash.Changeset.add_error(changeset,
              message: gettext_noop("Google sign-in failed: no email address.")
            )

          verified_email not in [true, "true", 1, "1"] ->
            Ash.Changeset.add_error(changeset,
              message: gettext_noop("Google sign-in failed: the Google email is not verified.")
            )

          true ->
            Ash.Changeset.change_attributes(changeset, Map.take(user_info, ["email"]))
        end
      end

      change fn changeset, _context ->
        Ash.Changeset.after_action(changeset, fn changeset, user ->
          # Check the persisted result before token issuance or identity linking,
          # independently of upsert filters (the conflict may have been skipped).
          if is_nil(user.confirmed_at) do
            {:error,
             AshAuthentication.Errors.CannotConfirmUnconfirmedUser.exception(
               resource: __MODULE__,
               confirmation_strategy: :confirm
             )}
          else
            user_info = Ash.Changeset.get_argument(changeset, :user_info)
            GoogleAvatarImporter.maybe_import(user, user_info)
          end
        end)
      end

      change AshAuthentication.GenerateTokenChange

      # The box comes back from Google as context (see
      # `FirmowidWeb.Auth.Utilities.GoogleRememberMe`); the strategy's dispatcher sets
      # the token as a cookie.
      change fn changeset, _context ->
        Ash.Changeset.set_private_argument(
          changeset,
          :remember_me,
          changeset.context[:remember_me]
        )
      end

      change AshAuthentication.Strategy.RememberMe.MaybeGenerateTokenChange
      change AshAuthentication.Strategy.OAuth2.IdentityChange
    end

    # ── Profile management ──────────────────────────────────────────
    update :change_email do
      description "Request a change to the current user's email address."
      primary? true
      accept [:email]
      require_atomic? false
      argument :current_password, :string, sensitive?: true

      # A session alone must not move the account to an address its holder controls.
      validate {PasswordValidation, strategy_name: :password, password_argument: :current_password},
        where: [attribute_does_not_equal(:hashed_password, nil)]
    end

    update :set_locale do
      description "Set the language of the current user's interface."
      accept [:locale]
    end

    update :record_sign_in do
      description "Record that the account was just signed in."
      accept []
      change set_attribute(:last_signed_in_at, &DateTime.utc_now/0)
    end

    action :update_current_profile, :struct do
      description "Update the acting user's member: name and profile details."
      transaction? true

      constraints instance_of: __MODULE__

      argument :name, :string
      argument :phone, :string
      argument :slack_url, :string
      argument :bank_account_number, :string
      argument :birthday, :date

      argument :birthday_visibility, :atom do
        constraints one_of: [:not_shared, :day_with_month, :full_date]
      end

      argument :correspondence_address, :string
      argument :residence_address, :string
      argument :is_same_correspondence_address, :boolean

      run &UpdateCurrentProfile.run/2
    end

    action :get_shared_birthday, :string do
      description "Returns the authenticated user's shared birthday (nil if not shared)."
      allow_nil? true

      run fn _input, context ->
        member = Ash.load!(context.actor.member, :shared_birthday, Ash.Context.to_opts(context))
        {:ok, member.shared_birthday}
      end
    end

    update :set_organization do
      description "Assign a user to an organization."
      accept []
      require_atomic? false
      argument :organization_id, :uuid, allow_nil?: false

      argument :role, :atom do
        allow_nil? false
        constraints one_of: UserRole.roles()
      end

      argument :name, :string

      # The organization becomes the changeset's tenant, which the `joined_org`
      # topic is published under.
      change fn changeset, _context ->
        Ash.Changeset.set_tenant(
          changeset,
          Ash.Changeset.get_argument(changeset, :organization_id)
        )
      end

      change after_action(fn changeset, user, context ->
               opts = Ash.Context.to_opts(context, tenant: changeset.to_tenant)

               attributes = %{
                 user_id: user.id,
                 role: Ash.Changeset.get_argument(changeset, :role),
                 name: Ash.Changeset.get_argument(changeset, :name)
               }

               # Restoring an archived membership keeps its name unless a new one is given,
               # and clears the plan's archive marker so a higher plan does not restore it.
               upsert_fields =
                 if attributes.name,
                   do: [:role, :name, :archived_at, :suspended_by_plan_at],
                   else: [:role, :archived_at, :suspended_by_plan_at]

               with {:ok, _member} <-
                      Member.create(attributes, Keyword.put(opts, :upsert_fields, upsert_fields)) do
                 {:ok, user}
               end
             end)
    end

    update :leave_organization do
      description "Revoke the account's OAuth grants for the organization its member was archived from."
      accept []
      require_atomic? false
      argument :organization_id, :uuid, allow_nil?: false

      # Serializes with OAuth issuance, which locks the account row (see
      # `RequireActiveOauthUser`), so no grant outlives the archival.
      change get_and_lock_for_update()
      change RevokeAuthentication
    end

    destroy :destroy do
      description "Delete a user record."
      require_atomic? false

      change get_and_lock_for_update()
      change RevokeAuthentication
    end

    update :change_password do
      description "Change a user's password after verifying the current password."
      accept []
      require_atomic? false
      argument :current_password, :string, sensitive?: true, allow_nil?: false
      argument :password, :string, sensitive?: true, allow_nil?: false
      argument :password_confirmation, :string, sensitive?: true, allow_nil?: false

      validate confirm(:password, :password_confirmation)

      validate {PasswordValidation, strategy_name: :password, password_argument: :current_password}

      change {AshAuthentication.Strategy.Password.HashPasswordChange, strategy_name: :password}
    end

    update :unlink_google do
      description "Remove the linked Google identity from a user account."
      accept []
      require_atomic? false

      change before_action(fn changeset, context ->
               opts = Ash.Context.to_opts(context)

               case Firmowid.Core.read_user_identity_for_strategy!(
                      changeset.data.id,
                      "google",
                      opts
                    ) do
                 [] ->
                   Ash.Changeset.add_error(changeset,
                     message: gettext_noop("The Google account is not connected.")
                   )

                 [identity | _] ->
                   case Ash.destroy(identity, opts) do
                     :ok ->
                       changeset

                     {:error, _error} ->
                       Ash.Changeset.add_error(changeset,
                         message: gettext_noop("Could not disconnect the Google account.")
                       )
                   end
               end
             end)
    end
  end

  policies do
    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      authorize_if always()
    end

    bypass [{SystemActorRole, roles: [:organization_owner_setup]}, action(:read)] do
      authorize_if expr(id == ^actor(:user_id))
    end

    # The account being closed, read while its memberships are detached: its address
    # is the only name left for an employee whose name was blank.
    bypass [{SystemActorRole, roles: [:account_cleanup]}, action(:read)] do
      authorize_if expr(id == ^actor(:user_id))
    end

    bypass [{SystemActorRole, roles: [:organization_owner_setup]}, action(:set_organization)] do
      authorize_if expr(id == ^actor(:user_id) and ^arg(:organization_id) == ^actor(:org_id))
    end

    # Default :read action — used for loading the current user and explicit admin access.
    bypass action(:read) do
      authorize_if expr(id == ^actor(:id))
      authorize_if OrganizationMemberAdmin
      authorize_if actor_attribute_equals(:system_role, :superuser)
    end

    # Accounts of the actor's organization: the people a notification or a processed
    # document names, and the members the plan limit archives.
    bypass [
      {SystemActorRole,
       roles: [
         :leave_notifier,
         :delegation_notifier,
         :hours_record_change_notifier,
         :document_blob_processor,
         :employment_contract_notifier,
         :plan_limits
       ]},
      action(:read)
    ] do
      authorize_if expr(
                     not is_nil(^actor(:org_id)) and
                       exists(member, organization_id == ^actor(:org_id))
                   )
    end

    # :list action — admin-only user listing, plus system actors that need
    # organization-wide factual user counts.
    bypass action(:list) do
      authorize_if OrganizationMemberAdmin
      authorize_if actor_attribute_equals(:system_role, :superuser)

      authorize_if {SystemActorRole,
                    roles: [
                      :ksef_digest,
                      :billing_snapshotter,
                      :leave_notifier,
                      :delegation_notifier,
                      :hours_record_change_notifier,
                      :employment_contract_notifier,
                      :plan_limits,
                      :stripe_invoicing,
                      :welcome_mailer
                    ]}
    end

    # The members of the reader's organization, for the team presence.
    bypass [{SystemActorRole, roles: [:presence_reader]}, action(:list)] do
      authorize_if expr(
                     not is_nil(^actor(:org_id)) and
                       exists(member, organization_id == ^actor(:org_id))
                   )
    end

    # Archiving a member above the plan revokes their access to that organization only.
    bypass [{SystemActorRole, roles: [:plan_limits]}, action(:leave_organization)] do
      authorize_if expr(
                     not is_nil(^actor(:org_id)) and ^arg(:organization_id) == ^actor(:org_id) and
                       exists(member, organization_id == ^actor(:org_id))
                   )
    end

    # :get_org_user — admin-only, tenant-scoped user lookup
    bypass action(:get_org_user) do
      authorize_if OrganizationMemberAdmin
      authorize_if actor_attribute_equals(:system_role, :superuser)
    end

    # An account with a password proves its holder with it (see the action). One without
    # has only the sign-in: confirming the new address mints a fresh session, so a stolen
    # session must not get that far.
    bypass action(:change_email) do
      forbid_unless expr(id == ^actor(:id))
      authorize_if expr(not is_nil(hashed_password))
      authorize_if RecentSignIn
    end

    policy action(:update_current_profile) do
      authorize_if actor_present()
    end

    policy action(:get_shared_birthday) do
      authorize_if actor_present()
    end

    # Runs after the member is archived, so the account is matched by its membership.
    policy action(:leave_organization) do
      forbid_unless expr(^arg(:organization_id) == ^actor([:member, :organization_id]))
      authorize_if OrganizationMemberAdmin
    end

    policy action(:set_organization) do
      forbid_if always()
    end

    bypass action(:unlink_google) do
      authorize_if expr(id == ^actor(:id))
    end

    bypass action(:change_password) do
      authorize_if expr(id == ^actor(:id))
    end

    bypass [{SystemActorRole, roles: [:sign_in_recorder]}, action(:record_sign_in)] do
      authorize_if expr(id == ^actor(:user_id))
    end

    bypass action(:set_locale) do
      authorize_if expr(id == ^actor(:id))
    end

    # A superuser working as the user (see `Firmowid.Core.impersonator_id/1`) cannot
    # delete the account, and its holder only right after signing in, so a stolen
    # session cannot.
    bypass action_type(:destroy) do
      forbid_if expr(not is_nil(^actor([:__metadata__, :token_claims, "impersonator_id"])))
      forbid_unless RecentSignIn
      authorize_if expr(id == ^actor(:id))
    end
  end

  pub_sub do
    module FirmowidWeb.Core.Endpoint
    prefix "user"

    # Used by admin employee list LiveView to refresh immediately after
    # invite consumption assigns a user to an organization.
    publish :set_organization, ["joined_org", :_tenant]
  end

  preparations do
    prepare Firmowid.Core.User.Preparations.RequireActiveAccount
  end

  changes do
    change Firmowid.Core.User.Changes.RevokeAuthenticationOnPasswordChange, on: [:update]

    # Creating an account accepts the current terms (see `Terms`). Google's action upserts on
    # the email, and for an existing account the conflicting row is skipped
    # (`upsert_condition expr(false)`); the two fields are not among its upsert fields either
    # (the confirmation add-on adds only `confirmed_at`). So accounts created before keep
    # both fields empty.
    change set_attribute(:terms_accepted_at, &DateTime.utc_now/0),
      on: [:create],
      where: action_is([:register_with_password, :register_with_google])

    change set_attribute(:terms_accepted_version, &Terms.version/0),
      on: [:create],
      where: action_is([:register_with_password, :register_with_google])
  end

  attributes do
    uuid_v7_primary_key :id

    # ── Auth fields ─────────────────────────────────────────────────
    attribute :email, :ci_string, public?: true, allow_nil?: false
    attribute :hashed_password, :string, sensitive?: true

    attribute :confirmed_at, :utc_datetime, public?: true

    # Set when a session is issued to the account itself (see `Token`); support
    # impersonation does not count.
    attribute :last_signed_in_at, :utc_datetime, public?: true

    attribute :system_role, :atom,
      public?: true,
      constraints: [one_of: [:user, :superuser]],
      default: :user

    # The interface language the user chose; nil until they choose one.
    attribute :locale, :atom, public?: true, constraints: [one_of: [:pl, :en, :uk]]

    # When the account accepted the Terms of Service and the Privacy Policy, on its
    # creation, and which version (see `Firmowid.Core.Terms`); nil for accounts created
    # before acceptance was recorded.
    attribute :terms_accepted_at, :utc_datetime
    attribute :terms_accepted_version, :string

    Resource.firmowid_timestamps()
  end

  relationships do
    has_one :member, Member do
      public? true
      destination_attribute :user_id
    end
  end

  calculations do
    # Why the account may not use the application: none of the organizations of its
    # active members has a billing plan. The owner of one is told to renew the
    # subscription; members are not.
    #
    # `:no_plan` deliberately serves both as the zero-plan catalog entry and as the
    # signal that organization access is blocked.
    calculate :access_block,
              :atom,
              expr(
                cond do
                  system_role == :superuser ->
                    nil

                  not exists(member, is_nil(archived_at)) ->
                    nil

                  exists(member, is_nil(archived_at) and organization.billing_plan != :no_plan) ->
                    nil

                  exists(member, is_nil(archived_at) and organization.owner_id == parent(id)) ->
                    :subscription_expired

                  true ->
                    :account_disabled
                end
              ) do
      constraints one_of: [:account_disabled, :subscription_expired]
    end
  end

  identities do
    identity :unique_email, [:email]
  end
end
