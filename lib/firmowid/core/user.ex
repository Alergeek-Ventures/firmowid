# credo:disable-for-this-file AshCredo.Check.Refactor.LargeResource
defmodule Firmowid.Core.User do
  @moduledoc """
  An account: the person who signs in.

  Handles authentication (password, code and provider accounts) and organization
  membership; the person's name, avatar, role and profile details live on the
  organization `member`.
  No multitenancy — users sit above tenancy; the account may work in the
  organization of each of its active (non-archived) members, the session
  selects which one, and an account without one is in onboarding.

  Authentication is managed by `ash_authentication`:
  - Password strategy with Argon2 hashing
  - Google, Facebook, Microsoft and Apple (see `Firmowid.Core.IdentityProvider`), with
    `UserIdentity` for provider links
  - A sign-in code sent by email, which also creates the account
  - Token-based confirmation and password reset
  """
  use Ash.Resource,
    domain: Firmowid.Core,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAuthentication, AshRateLimiter]

  use Gettext, backend: Firmowid.Gettext

  alias AshAuthentication.Strategy.OAuth2.IdentityChange
  alias AshAuthentication.Strategy.Password.PasswordValidation
  alias AshAuthentication.Strategy.RememberMe.MaybeGenerateTokenChange
  alias AshAuthentication.Strategy.RememberMe.MaybeGenerateTokenPreparation
  alias Firmowid.Checks.OrganizationMemberAdmin
  alias Firmowid.Checks.RecentSignIn
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Core.IdentityProvider
  alias Firmowid.Core.Member
  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Core.Secrets
  alias Firmowid.Core.Services.GoogleAvatarImporter
  alias Firmowid.Core.Services.SignInCodeRateLimiter
  alias Firmowid.Core.Terms
  alias Firmowid.Core.User.Actions.UpdateCurrentProfile
  alias Firmowid.Core.User.Changes.ConnectToSignedInAccount
  alias Firmowid.Core.User.Changes.KeepRememberedChoice
  alias Firmowid.Core.User.Changes.RejectBlockedProviderAccount
  alias Firmowid.Core.User.Changes.RevokeAuthentication
  alias Firmowid.Core.User.Changes.RevokeEmailedAccessOnEmailChange
  alias Firmowid.Core.User.Changes.SignInWithProvider
  alias Firmowid.Core.UserIdentity
  alias Firmowid.Core.UserRole
  alias Firmowid.Resource

  require Ash.Query
  require Resource

  @account_creating_actions [
    :register_with_password,
    :register_with_google,
    :register_with_facebook,
    :register_with_microsoft,
    :register_with_apple,
    :sign_in_with_otp
  ]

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

      # The `email_verified` these three trust is never the provider's own claim: `SignInWithProvider`
      # replaces it with `IdentityProvider.proven_email?/2`, which is false for all of Facebook, and
      # `ConnectToSignedInAccount` with the signed-in holder's own address.
      oauth2 :facebook do
        client_id Secrets
        client_secret Secrets
        redirect_uri Secrets
        identity_resource UserIdentity
        base_url "https://graph.facebook.com/v26.0"
        authorize_url "https://www.facebook.com/v26.0/dialog/oauth"
        token_url "/oauth/access_token"
        user_url "/me?fields=id,email"
        authorization_params scope: "email"
        trust_email_verified? true
      end

      microsoft do
        client_id Secrets
        client_secret Secrets
        redirect_uri Secrets
        identity_resource UserIdentity
        trust_email_verified? true
      end

      apple do
        client_id Secrets
        team_id Secrets
        private_key_id Secrets
        private_key Secrets
        redirect_uri Secrets
        identity_resource UserIdentity
      end

      remember_me :remember_me do
        token_lifetime {30, :days}
      end

      # A code sent to the address signs in, or creates the account when there is none.
      otp :otp do
        identity_field :email
        registration_enabled? true
        otp_lifetime {15, :minutes}
        brute_force_strategy :rate_limit
        sender Firmowid.Core.Senders.SignInCodeSender
      end
    end

    add_ons do
      confirmation :confirm do
        # Monitor email changes. The Google action also checks the returned account:
        # skipped upserts can bypass the confirmation add-on's conflict filter.
        monitor_fields [:email]

        # Google OAuth users are already verified by Google — skip the confirmation
        # flow and set confirmed_at immediately on registration. The other providers' actions
        # take only a proven address (see `SignInWithProvider`). A password reset
        # proves the mailbox and replaces any password set before (with its sessions),
        # so it confirms the account too. So does a sign-in code, which reached the
        # mailbox (see `ClaimUnconfirmedAccount` for an account created before).
        auto_confirm_actions [
          :register_with_google,
          :register_with_facebook,
          :register_with_microsoft,
          :register_with_apple,
          :password_reset_with_password,
          :sign_in_with_otp
        ]

        # Keep the existing address until the new owner confirms the change.
        confirm_on_update? true

        # Required since GHSA-3988-q8q7-p787: prevents email clients / security
        # scanners from auto-confirming accounts by pre-fetching confirmation links.
        require_interaction? true

        sender Firmowid.Core.Senders.ConfirmationSender
      end
    end
  end

  # The sign-in code strategy requires a limit on its actions. Both count per address:
  # requests, so the form cannot flood a mailbox, and attempts, so a code cannot be guessed.
  rate_limit do
    backend SignInCodeRateLimiter

    action :request_otp,
      limit: 3,
      per: to_timeout(minute: 10),
      key: &SignInCodeRateLimiter.key/2

    action :sign_in_with_otp,
      limit: 5,
      per: to_timeout(minute: 15),
      key: &SignInCodeRateLimiter.key/2
  end

  code_interface do
    define :get, action: :read, get_by: [:id]
    define :destroy, action: :destroy
    define :confirm, action: :confirm
    define :sign_in_with_remember_me, action: :sign_in_with_remember_me
    define :remember_browser, action: :remember_browser, args: [:id]
    define :password_reset_with_password, action: :password_reset_with_password
    define :request_password_reset_with_password, action: :request_password_reset_with_password
    define :sign_in_with_token, action: :sign_in_with_token
    define :sign_in_with_password, action: :sign_in_with_password
    define :get_by_subject, action: :get_by_subject
    define :get_by_email, action: :get_by_email
    define :register_with_google, action: :register_with_google, args: [:user_info, :oauth_tokens]

    define :register_with_facebook,
      action: :register_with_facebook,
      args: [:user_info, :oauth_tokens]

    define :register_with_microsoft,
      action: :register_with_microsoft,
      args: [:user_info, :oauth_tokens]

    define :register_with_apple, action: :register_with_apple, args: [:user_info, :oauth_tokens]
    define :request_otp, action: :request_otp, args: [:email]
    define :sign_in_with_otp, action: :sign_in_with_otp, args: [:email, :otp]
    define :claim_unconfirmed, action: :claim_unconfirmed
    define :sign_ups_to_check, action: :sign_ups_to_check
    define :sign_ups_finished_late, action: :sign_ups_finished_late
    define :check_sign_up, action: :check_sign_up
    define :close_sign_up_follow_up, action: :close_sign_up_follow_up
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

    # Its own action rather than a mode of :list: that one is tenant-bound and open to
    # organization admins, while this one reads across organizations and only the Firmowid
    # team may use it.
    read :list_customer_accounts do
      description "Customer accounts across organizations, with those that belong to none."
      argument :search, :string

      argument :without_organization?, :boolean do
        description "Only the accounts without a membership: sign-ups that stopped before creating a company."
      end

      filter expr(system_role == :user)

      prepare build(filter: expr(contains(email, ^arg(:search)))) do
        where present(:search)
      end

      prepare build(filter: expr(not exists(member, true))) do
        where argument_equals(:without_organization?, true)
      end
    end

    # ── Unfinished sign-ups (see `Firmowid.Core.Workers.SignUpFollowUpWorker`) ──
    # A draft of the sign-up flow lives 30 days, so an older account has nothing left that
    # says where its holder stopped.
    read :sign_ups_to_check do
      description "Customer accounts between 24 hours and 30 days old whose sign-up nobody has checked yet."

      filter expr(
               system_role == :user and is_nil(sign_up_follow_up) and
                 inserted_at <= ago(24, :hour) and inserted_at > ago(30, :day)
             )
    end

    read :sign_ups_finished_late do
      description "Accounts reported as unfinished sign-ups that belong to a company by now."
      filter expr(sign_up_follow_up == :unfinished and exists(member, true))
    end

    update :check_sign_up do
      description "Settle, once per account, whether its sign-up ended with a company."
      accept []

      change atomic_update(
               :sign_up_follow_up,
               expr(if exists(member, true), do: :not_needed, else: :unfinished)
             )
    end

    update :close_sign_up_follow_up do
      description "Record that an account reported as an unfinished sign-up has a company after all."
      accept []
      change set_attribute(:sign_up_follow_up, :finished_late)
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
      # Every sign-in keeps the browser signed in (see `FirmowidWeb.Auth.Plugs.KeepSignedIn`);
      # the strategy's dispatcher sets the cookie. Public, so that a form rendered with the
      # former "Remember me" box still signs in.
      argument :remember_me, :boolean, default: true

      prepare AshAuthentication.Strategy.Password.SignInPreparation
      prepare MaybeGenerateTokenPreparation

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

    # A signed-in browser stays signed in until it has not been used for the :remember_me
    # strategy's lifetime: each day of use replaces its cookie with a new one (see
    # `FirmowidWeb.Auth.Plugs.KeepSignedIn`).
    read :remember_browser do
      description "Issue a new remember-me token for a signed-in user's browser."
      get_by [:id]
      argument :remember_me, :boolean, default: true, public?: false

      prepare MaybeGenerateTokenPreparation

      metadata :remember_me, :map, allow_nil?: false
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

      change RevokeEmailedAccessOnEmailChange
      change AshAuthentication.GenerateTokenChange

      metadata :token, :string, allow_nil?: false
    end

    # ── Google OAuth action ─────────────────────────────────────────
    create :register_with_google do
      description "Register or sign in a user through the Google OAuth strategy."
      primary? true
      argument :user_info, :map, allow_nil?: false
      argument :oauth_tokens, :map, allow_nil?: false, sensitive?: true
      # Like a sign-in code, Google always keeps the browser signed in (the :remember_me
      # strategy's lifetime); the strategy's dispatcher sets the cookie.
      argument :remember_me, :boolean, default: true, public?: false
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

      change KeepRememberedChoice
      change MaybeGenerateTokenChange
      change {ConnectToSignedInAccount, provider: :google}
      change {RejectBlockedProviderAccount, provider: :google}
      change IdentityChange
    end

    # ── Facebook, Microsoft and Apple ───────────────────────────────
    # Like Google's, but an address the provider does not vouch for waits for a code.
    create :register_with_facebook do
      description "Register or sign in a user through the Facebook strategy."
      argument :user_info, :map, allow_nil?: false
      argument :oauth_tokens, :map, allow_nil?: false, sensitive?: true
      argument :remember_me, :boolean, default: true, public?: false
      upsert? true
      upsert_identity :unique_email
      upsert_fields []
      upsert_condition expr(false)
      return_skipped_upsert? true

      change {SignInWithProvider, provider: :facebook}
      change AshAuthentication.GenerateTokenChange
      change KeepRememberedChoice
      change MaybeGenerateTokenChange
      change {ConnectToSignedInAccount, provider: :facebook}
      change {RejectBlockedProviderAccount, provider: :facebook}
      change IdentityChange
    end

    create :register_with_microsoft do
      description "Register or sign in a user through the Microsoft strategy."
      argument :user_info, :map, allow_nil?: false
      argument :oauth_tokens, :map, allow_nil?: false, sensitive?: true
      argument :remember_me, :boolean, default: true, public?: false
      upsert? true
      upsert_identity :unique_email
      upsert_fields []
      upsert_condition expr(false)
      return_skipped_upsert? true

      change {SignInWithProvider, provider: :microsoft}
      change AshAuthentication.GenerateTokenChange
      change KeepRememberedChoice
      change MaybeGenerateTokenChange
      change {ConnectToSignedInAccount, provider: :microsoft}
      change {RejectBlockedProviderAccount, provider: :microsoft}
      change IdentityChange
    end

    create :register_with_apple do
      description "Register or sign in a user through the Apple strategy."
      argument :user_info, :map, allow_nil?: false
      argument :oauth_tokens, :map, allow_nil?: false, sensitive?: true
      argument :remember_me, :boolean, default: true, public?: false
      upsert? true
      upsert_identity :unique_email
      upsert_fields []
      upsert_condition expr(false)
      return_skipped_upsert? true

      change {SignInWithProvider, provider: :apple}
      change AshAuthentication.GenerateTokenChange
      change KeepRememberedChoice
      change MaybeGenerateTokenChange
      change {ConnectToSignedInAccount, provider: :apple}
      change {RejectBlockedProviderAccount, provider: :apple}
      change IdentityChange
    end

    # ── Sign-in code actions ────────────────────────────────────────
    # As the OTP strategy defines it, with the address for the code's stored token.
    action :request_otp do
      description "Send a sign-in code to an address, whether or not it has an account."
      argument :email, :ci_string, allow_nil?: false

      prepare fn input, _context ->
        address = Ash.ActionInput.get_argument(input, :email)
        Ash.ActionInput.set_context(input, %{shared: %{sign_in_code_address: address}})
      end

      run AshAuthentication.Strategy.Otp.Request
    end

    # Defined here instead of by the OTP strategy, so that like Google's it never writes an
    # existing account: a skipped conflict returns it with Ash's :upsert_skipped metadata,
    # which tells a sign-in from a new account.
    create :sign_in_with_otp do
      description "Sign in with a code sent by email, creating the account when there is none."
      argument :email, :ci_string, allow_nil?: false
      argument :otp, :string, allow_nil?: false, sensitive?: true
      # Typing a code on every visit would be a chore, so the browser stays signed in for
      # the :remember_me strategy's lifetime; the strategy's dispatcher sets the cookie.
      argument :remember_me, :boolean, default: true, public?: false
      upsert? true
      upsert_identity :unique_email
      upsert_fields []
      upsert_condition expr(false)
      return_skipped_upsert? true

      # Before the strategy's change, which needs the stored address and whose hook checks
      # the code and only then issues the session, after the claim revoked the old ones.
      change Firmowid.Core.User.Changes.UseAccountEmail
      change Firmowid.Core.User.Changes.SetPendingPassword
      change Firmowid.Core.User.Changes.ClaimUnconfirmedAccount
      change AshAuthentication.Strategy.Otp.SignInChange
      change Firmowid.Core.User.Changes.ConnectProvenIdentity
      change MaybeGenerateTokenChange

      metadata :token, :string, allow_nil?: false
      metadata :remember_me, :map, allow_nil?: true
    end

    update :claim_unconfirmed do
      description "Confirm an account and drop its password once a sign-in code proved its mailbox."
      accept []
      require_atomic? false

      change set_attribute(:confirmed_at, &DateTime.utc_now/0)
      # Ends the password's sessions and connections (see `RevokeAuthenticationOnPasswordChange`).
      change set_attribute(:hashed_password, nil)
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

      # The confirmation add-on clears `confirmed_at` on an email change it has not changed
      # itself, though the account keeps its proven address until the new one is confirmed.
      # Without this a code sign-in would take the account over (`ClaimUnconfirmedAccount`)
      # and Google would refuse it.
      change atomic_update(:confirmed_at, expr(confirmed_at))
    end

    update :set_locale do
      description "Set the language of the current user's interface."
      accept [:locale]
    end

    update :set_guidance_emails do
      description "Choose whether the current user gets the guidance emails (`Firmowid.Guidance`)."
      accept [:guidance_emails_enabled]
    end

    update :set_news_emails do
      description "Choose whether the account gets the monthly news email (`Firmowid.Guidance.News`)."
      accept [:news_emails_enabled]
    end

    update :record_sign_in do
      description "Record that the account was just signed in."
      accept []
      change set_attribute(:last_signed_in_at, &DateTime.utc_now/0)
    end

    read :with_email do
      description "The account of an address; read only to tell whether there is one (see :email_registered?)."
      argument :email, :ci_string, allow_nil?: false
      filter expr(email == ^arg(:email))
    end

    action :email_registered?, :boolean do
      description """
      Whether an account exists for the address. Only the answer is returned, never the account.
      """

      argument :email, :ci_string, allow_nil?: false
      run Firmowid.Core.User.Actions.EmailRegistered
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

    update :leave_organization do
      description "Revoke the account's OAuth grants for the organization its member was archived from."
      accept []
      require_atomic? false
      argument :organization_id, :uuid, allow_nil?: false

      # Ends the organization's OAuth connections, locking them before this row as an
      # OAuth approval does (see `Firmowid.Core`), so no grant outlives the archival.
      change RevokeAuthentication
    end

    destroy :destroy do
      description "Delete a user record."
      require_atomic? false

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

    update :disconnect_provider do
      description "Disconnect a provider account; signing in with a code always remains."
      accept []
      require_atomic? false
      argument :provider, :atom, allow_nil?: false, constraints: [one_of: IdentityProvider.all()]

      change after_action(fn changeset, user, _context ->
               UserIdentity.disconnect(user, Ash.Changeset.get_argument(changeset, :provider))
               {:ok, user}
             end)
    end
  end

  policies do
    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      authorize_if always()
    end

    # The account being closed, read while its memberships are detached: its address
    # is the only name left for an employee whose name was blank.
    bypass [{SystemActorRole, roles: [:account_cleanup]}, action(:read)] do
      authorize_if expr(id == ^actor(:user_id))
    end

    # The accounts of the members the dispatcher of the news email lists.
    bypass [{SystemActorRole, roles: [:cross_tenant_reader]}, action(:read)] do
      authorize_if accessing_from(Member, :user)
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

    # The owner of the invoice processor's organization, whose address takes the replies to
    # an invoice e-mail when the company set none.
    bypass [{SystemActorRole, roles: [:sales_invoice_processor]}, action(:read)] do
      authorize_if expr(
                     not is_nil(^actor(:org_id)) and
                       exists(
                         member.organization,
                         id == ^actor(:org_id) and owner_id == parent(id)
                       )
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
                      :billing,
                      :stripe_invoicing,
                      :guidance_mailer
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

    bypass [
      {SystemActorRole, roles: [:sign_up_follower]},
      action([
        :sign_ups_to_check,
        :sign_ups_finished_late,
        :check_sign_up,
        :close_sign_up_follow_up
      ])
    ] do
      authorize_if always()
    end

    policy action(:list_customer_accounts) do
      authorize_if actor_attribute_equals(:system_role, :superuser)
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

    # The sign-up flow tells a visitor that their address has an account (see the action).
    bypass [{SystemActorRole, roles: [:account_lookup]}, action(:with_email)] do
      authorize_if always()
    end

    policy action(:email_registered?) do
      authorize_if {SystemActorRole, roles: [:account_lookup]}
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

    bypass action(:disconnect_provider) do
      authorize_if expr(id == ^actor(:id))
    end

    bypass action(:change_password) do
      authorize_if expr(id == ^actor(:id))
    end

    bypass [{SystemActorRole, roles: [:sign_in_recorder]}, action(:record_sign_in)] do
      authorize_if expr(id == ^actor(:user_id))
    end

    bypass [{SystemActorRole, roles: [:blocked_sign_in]}, action(:read)] do
      authorize_if expr(id == ^actor(:user_id))
    end

    # The link in the news email turns it off without signing in.
    bypass [{SystemActorRole, roles: [:news_opt_out]}, action([:read, :set_news_emails])] do
      authorize_if expr(id == ^actor(:user_id))
    end

    bypass action([:set_locale, :set_guidance_emails, :set_news_emails]) do
      authorize_if expr(id == ^actor(:id))
    end

    # A superuser working as the user (see `Firmowid.Core.impersonator_id/1`) cannot
    # delete the account, and its holder only right after signing in, so a stolen
    # session cannot.
    #
    # A superuser may delete a customer's account, but never one that owns a company: the
    # company's deletion is a decision of its own, and the database would delete it with
    # its owner.
    bypass action_type(:destroy) do
      forbid_if expr(not is_nil(^actor([:__metadata__, :token_claims, "impersonator_id"])))

      authorize_if expr(
                     ^actor(:system_role) == :superuser and system_role == :user and
                       not exists(Firmowid.Core.Organization, owner_id == parent(id))
                   )

      forbid_unless RecentSignIn
      authorize_if expr(id == ^actor(:id))
    end
  end

  preparations do
    prepare Firmowid.Core.User.Preparations.RequireActiveAccount
  end

  changes do
    change Firmowid.Core.User.Changes.RevokeAuthenticationOnPasswordChange, on: [:update]

    # Creating an account accepts the current terms (see `Terms`). The providers' and the sign-in
    # code's actions upsert on the email, and for an existing account the conflicting row is skipped
    # (`upsert_condition expr(false)`); the two fields are not among its upsert fields either
    # (the confirmation add-on adds only `confirmed_at`). So accounts created before keep
    # both fields empty.
    change set_attribute(:terms_accepted_at, &DateTime.utc_now/0),
      on: [:create],
      where: action_is(@account_creating_actions)

    change set_attribute(:terms_accepted_version, &Terms.version/0),
      on: [:create],
      where: action_is(@account_creating_actions)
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

    # The user's own choice, the same in every organization they belong to.
    attribute :guidance_emails_enabled, :boolean,
      public?: true,
      allow_nil?: false,
      default: true,
      description: "Whether the user gets the guidance emails about using Firmowid."

    attribute :news_emails_enabled, :boolean,
      public?: true,
      allow_nil?: false,
      default: true,
      description: "Whether the user gets the monthly email about what is new in Firmowid."

    # When the account accepted the Terms of Service and the Privacy Policy, on its
    # creation, and which version (see `Firmowid.Core.Terms`); nil for accounts created
    # before acceptance was recorded.
    attribute :terms_accepted_at, :utc_datetime
    attribute :terms_accepted_version, :string

    attribute :sign_up_follow_up, :atom,
      constraints: [one_of: [:not_needed, :unfinished, :finished_late]],
      description: """
      What the check a day after the sign-up found: `:not_needed` for an account that belonged to a
      company, `:unfinished` for one without any, which the team was told about, and `:finished_late`
      once such an account got a company and the team was told that too. Empty until the check.
      """

    Resource.firmowid_timestamps()
  end

  relationships do
    has_one :member, Member do
      public? true
      destination_attribute :user_id
    end

    has_many :identities, UserIdentity

    has_one :onboarding_draft, OnboardingDraft do
      description "The newest draft of the sign-up flow the account left unfinished."
      from_many? true
      sort last_activity_at: :desc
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
