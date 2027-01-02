defmodule Firmowid.Core.OnboardingDraft do
  @moduledoc """
  What a visitor has told the sign-up flow so far, between making the account and founding the company.

  The flow makes the account first and then collects the company (NIP with its VAT status, KSeF,
  bank, plan), so the answers wait here until the plan step founds it. The visitor holds a random token in a cookie (see
  `Firmowid.Core.OnboardingDraft.Token`); the table keeps only its hash and the token is the
  only way to a draft: `:by_token` filters on the hash and no other action reads for a visitor. A draft
  expires 30 days after `last_activity_at`; reading skips expired drafts and
  `Firmowid.Core.Workers.ExpungeExpiredOnboardingDraftsWorker` deletes them.

  `user_id` is the account the draft was started for, or, for one begun without an account, the first to
  sign in with its token (`:claim`). The draft is also its account's: `:own` finds
  it for that account and `:rekey` gives it a new token, so the account opens it again after
  signing out, which deletes the cookie, or in another browser.

  Updating and destroying take a draft that `:create` or `:by_token` returned, so holding
  the record is holding the token; the resource offers no way to reach another visitor's draft.

  ## KSeF and the bank before the company exists

  A KSeF connection needs only the NIP, and a bank requisition needs no organization, so steps
  06 and 07 work on the draft and hand the result to the company once it is founded
  (`:finalize`, see `Firmowid.Core.OnboardingDraft.Connections`):

    * KSeF: the visitor uploads a certificate with its key, or signs a document with Profil
      Zaufany (`:ksef_request_document`, `:ksef_connect_signed_document`). The files pass the
      checks of a KSeF connection, then
      `Firmowid.Ksef.Workers.OnboardingConnectionWorker` signs in to KSeF with them and
      `ksef_state` answers: `:connecting`, then `:connected` or `:failed` with `ksef_failure`. The
      certificate stays in `ksef_credentials`, encrypted, and only the system actors that
      carry it over can read the field. A visitor who has gone on and logged in while KSeF was
      still connecting keeps the draft, marked with `founded_organization_id`, until the job
      hands the connection to the company.
    * Bank: `:bank_start` creates the GoCardless requisition and returns the bank's link;
      `bank_requisition_id` names it, and `:bank_handle_return` finds the draft by that
      reference when GoCardless sends the visitor back, so it works in another browser too.

  `:update` saves the visitor's answers and never a state: `last_step` moves as
  `Firmowid.Core.OnboardingDraft.Steps` says, `ksef_state` and `bank_state` only by the actions of
  `Firmowid.Core.OnboardingDraft.Integrations`.

  Every change of a state broadcasts `{:onboarding_draft_changed, %{id: ..., ksef_state: ...}}`
  (see `Firmowid.Core.subscribe_onboarding_draft/1`).

  A draft that expires takes its connections with it, since they are its own columns; a
  requisition no draft names any more is deleted from GoCardless within a day
  (`Firmowid.Finances.Workers.ReconcileRequisitionsWorker`).
  """
  use Ash.Resource,
    otp_app: :firmowid,
    domain: Firmowid.Core,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [Firmowid.Core.OnboardingDraft.Account, Firmowid.Core.OnboardingDraft.Integrations]

  alias Firmowid.Analysis.IndustryTemplate
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Core
  alias Firmowid.Core.OnboardingDraft.Changes.AsRead
  alias Firmowid.Core.OnboardingDraft.Changes.Broadcast
  alias Firmowid.Core.OnboardingDraft.Changes.ReachStep
  alias Firmowid.Core.OnboardingDraft.Changes.ResetConnections
  alias Firmowid.Core.OnboardingDraft.Changes.ResetForNewCompany
  alias Firmowid.Core.OnboardingDraft.Steps
  alias Firmowid.Core.OnboardingDraft.Token
  alias Firmowid.Core.User
  alias Firmowid.Invoicing.VatExemption
  alias Firmowid.Ksef.EncryptedBinaryType
  alias Firmowid.Resource
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query
  require Resource

  @connection_states [:none, :connecting, :connected, :failed, :skipped]
  @ksef_failures [
    :invalid_credentials,
    :authentication_failed,
    :certificate_limit_exhausted,
    :request_expired,
    :connection_failed
  ]

  # The visitor's answers; the states and the steps move only by the named actions below.
  @answers [
    :nip,
    :registry_snapshot,
    :name,
    :display_name,
    :address,
    :legal_form,
    :is_vat_payer,
    :vat_exemption_type,
    :vat_exemption_basis,
    :industry
  ]

  postgres do
    table "onboarding_drafts"
    repo Firmowid.Repo

    references do
      reference :user, on_delete: :delete, index?: true
    end
  end

  # The certificate is for the system actors that carry it from the draft to the company.
  field_policies do
    private_fields :include

    field_policy :ksef_credentials do
      authorize_if {SystemActorRole, roles: [:onboarding_link, :onboarding_connection]}
    end

    field_policy :* do
      authorize_if always()
    end
  end

  actions do
    defaults [:read]

    read :by_token do
      description "Finds the unexpired draft that the token opens."
      get? true

      argument :token, :string, allow_nil?: false, sensitive?: true

      prepare fn query, _context ->
        Ash.Query.filter(
          query,
          token_hash == ^Token.hash(Ash.Query.get_argument(query, :token)) and
            is_nil(founded_organization_id) and last_activity_at > ago(30, :day)
        )
      end
    end

    read :connecting_for_organization do
      description "Finds the draft handed to a company whose KSeF connection is still being made."
      get? true
      argument :organization_id, :uuid, allow_nil?: false

      filter expr(founded_organization_id == ^arg(:organization_id) and ksef_state == :connecting)
    end

    read :by_id do
      description "Finds the unexpired draft that a signed sign-in link names."
      get? true
      argument :id, :uuid, allow_nil?: false

      filter expr(
               id == ^arg(:id) and is_nil(founded_organization_id) and
                 last_activity_at > ago(30, :day)
             )
    end

    create :create do
      description """
      Starts a draft and returns its token once, in the `:token` metadata. A caller that keeps
      the token in a cookie before the first answer passes it as the argument instead.
      """

      primary? true
      accept @answers ++ [:user_id]

      argument :token, :string, sensitive?: true, constraints: [min_length: 32, max_length: 128]

      metadata :token, :string, allow_nil?: false

      change fn changeset, _context ->
        token = Ash.Changeset.get_argument(changeset, :token) || Token.generate()

        changeset
        |> Ash.Changeset.force_change_attribute(:token_hash, Token.hash(token))
        # The first answer is the company's, the first step.
        |> Ash.Changeset.force_change_attribute(:last_step, :company)
        # A cookie outlives its draft by up to a day: the expired row would still hold the
        # token's hash, so the first answer of the returning visitor replaces it.
        |> Ash.Changeset.before_action(fn changeset ->
          hash = Ash.Changeset.get_attribute(changeset, :token_hash)

          scope = %Scope{
            actor: %SystemActor{org_id: nil, role: :onboarding_draft_expunger},
            tenant: nil
          }

          # Only the expired row of this token's own hash goes, the one nobody can open any more.
          for draft <- Core.list_expired_onboarding_drafts!(%{token_hash: hash}, scope: scope) do
            Core.destroy_onboarding_draft!(draft, scope: scope)
          end

          changeset
        end)
        |> Ash.Changeset.after_action(fn _changeset, draft ->
          {:ok, Ash.Resource.put_metadata(draft, :token, token)}
        end)
      end
    end

    update :update do
      description """
      Saves the answers of a step and counts as activity; `step` names the step they finish (see
      `ReachStep`).
      """

      primary? true
      require_atomic? false
      accept @answers

      argument :step, :atom, constraints: [one_of: Steps.all()]

      change AsRead
      change ReachStep
      change ResetConnections
      change ResetForNewCompany
      change set_attribute(:last_activity_at, &DateTime.utc_now/0)
    end

    action :finalize, :map do
      description """
      Founds the company of a draft for the signed-in actor, which `user` must be, hands it the KSeF and bank connections the draft
      made, and deletes the draft, all or none. Answers `%{organization: organization, ksef_state: state,
      bank_state: state}`, the draft's states at that moment (a KSeF still `:connecting` finishes
      into the company), or `%{error: :incomplete | :not_yours}`: the draft has not got
      through the steps, or the draft belongs to another account.
      """

      transaction? true
      argument :draft_id, :uuid, allow_nil?: false
      argument :user, :struct, allow_nil?: false, constraints: [instance_of: User]

      run Firmowid.Core.OnboardingDraft.Actions.Finalize
    end

    destroy :destroy do
      description "Deletes a draft, for example once its company exists."
      primary? true
    end

    destroy :expunge do
      description "Deletes an expired draft."
    end
  end

  policies do
    bypass [
      {SystemActorRole, roles: [:onboarding_draft_expunger]},
      action([:expired, :expunge])
    ] do
      authorize_if always()
    end

    # Tells the team where a sign-up stopped (see `Firmowid.Core.Workers.SignUpFollowUpWorker`).
    bypass [{SystemActorRole, roles: [:sign_up_follower]}, action(:read)] do
      authorize_if always()
    end

    # The visitor is anonymous: the token is the credential. `:read` and `:expired` have no
    # other rule, so nobody can list drafts.
    policy action([:by_token, :create, :update, :destroy]) do
      authorize_if always()
    end

    # A signed link names the draft: whoever holds one proved the draft's mailbox. The login
    # that began in the flow names it too, from the session (see `LoginIntent`).
    policy action([:by_id, :connecting_for_organization]) do
      authorize_if {SystemActorRole, roles: [:onboarding_link]}
    end

    # Founding the company is the visitor's own act, now signed in.
    policy action(:finalize) do
      authorize_if actor_present()
    end
  end

  changes do
    change Broadcast, on: [:update]
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :token_hash, :binary, allow_nil?: false, sensitive?: true

    attribute :nip, :string, public?: true

    attribute :registry_snapshot, :map,
      public?: true,
      description: "What the public registers said about the NIP when the visitor entered it."

    attribute :name, :string,
      public?: true,
      constraints: [max_length: 255, trim?: true, allow_empty?: false],
      description: "The company name as the visitor corrected it, the registers' name until then."

    attribute :display_name, :string,
      public?: true,
      constraints: [max_length: 255, trim?: true, allow_empty?: true],
      description:
        "The name the app shows for the company, as the visitor wrote it; blank when they cleared it, so the full name stands."

    attribute :address, :string,
      public?: true,
      constraints: [max_length: 255, trim?: true, allow_empty?: false],
      description: "The company address as the visitor corrected it."

    attribute :legal_form, :atom,
      public?: true,
      constraints: [one_of: [:sole_proprietorship, :civil_partnership, :limited_company]]

    attribute :is_vat_payer, :boolean, public?: true

    attribute :vat_exemption_type, :atom,
      public?: true,
      constraints: [one_of: VatExemption.valid_types()]

    attribute :vat_exemption_basis, :string,
      public?: true,
      constraints: [max_length: 256, trim?: true, allow_empty?: false]

    attribute :email, :ci_string,
      public?: true,
      constraints: [max_length: 255],
      description: "The contact address the visitor will sign in with."

    attribute :industry, :atom,
      public?: true,
      constraints: [one_of: IndustryTemplate.industries()]

    attribute :ksef_state, :atom,
      public?: true,
      allow_nil?: false,
      default: :none,
      constraints: [one_of: @connection_states]

    attribute :ksef_failure, :atom,
      public?: true,
      constraints: [one_of: @ksef_failures],
      description: "Why the KSeF connection failed; set while `ksef_state` is `:failed`."

    attribute :ksef_auth_type, :atom, constraints: [one_of: [:certificate, :generated_certificate]]

    attribute :ksef_credentials, EncryptedBinaryType,
      sensitive?: true,
      description: "The certificate and its key as the credential of the company will hold them, encrypted."

    attribute :ksef_attempt, :uuid,
      description: "Marks the KSeF attempt under way, so a job of an abandoned attempt cannot record its outcome."

    attribute :ksef_challenge, :string,
      description: "The challenge of the Profil Zaufany document the visitor was asked to sign."

    attribute :bank_state, :atom,
      public?: true,
      allow_nil?: false,
      default: :none,
      constraints: [one_of: @connection_states]

    attribute :bank_requisition_id, :uuid,
      description: "The GoCardless requisition the visitor was sent to the bank with."

    attribute :bank_institution_id, :string,
      public?: true,
      description:
        "The GoCardless id of the bank the visitor last left for. It outlives the requisition, so a second try can offer the bank's other entry."

    attribute :founded_organization_id, :uuid,
      description: "The company founded while the KSeF connection was still running."

    attribute :last_step, :atom,
      public?: true,
      constraints: [one_of: Steps.all()],
      description:
        "The furthest step the visitor has been through; it moves on only from the step before it (see `ReachStep`)."

    attribute :last_activity_at, :utc_datetime_usec,
      public?: true,
      allow_nil?: false,
      default: &DateTime.utc_now/0,
      description: "When the visitor last changed the draft; it expires 30 days later."

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :user, User do
      public? true
      allow_nil? true
      attribute_writable? true
    end
  end

  identities do
    identity :unique_token_hash, [:token_hash]
  end
end
