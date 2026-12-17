defmodule Firmowid.Core.OnboardingDraft do
  @moduledoc """
  What a visitor has told the new sign-up flow so far, before they have an account.

  The flow collects the company (NIP and e-mail, industry, KSeF, bank, plan) first and asks for
  a login last, so the answers wait here. The visitor holds a random token in a cookie (see
  `Firmowid.Core.OnboardingDraft.Token`); the table keeps only its hash and the token is the
  only way to a draft: `:by_token` filters on the hash and no other action reads. A draft
  expires 30 days after `last_activity_at`; reading skips expired drafts and
  `Firmowid.Core.Workers.ExpungeExpiredOnboardingDraftsWorker` deletes them.

  `user_id` is set when a signed-in user starts a draft for another company, or when a visitor
  logs in in the middle of the steps. Such a draft is also its account's: `:own` finds it for that
  account and `:rekey` gives it a new token, so the account opens it again after signing out,
  which deletes the cookie, or in another browser.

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

  Every change of a state broadcasts `{:onboarding_draft_changed, %{id: ..., ksef_state: ...}}`
  (see `Firmowid.Core.subscribe_onboarding_draft/1`).

  A draft that expires takes its connections with it, since they are its own columns; the
  GoCardless requisition of an abandoned draft is left to lapse there.
  """
  use Ash.Resource,
    otp_app: :firmowid,
    domain: Firmowid.Core,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [Firmowid.Core.OnboardingDraft.Integrations]

  alias Firmowid.Analysis.IndustryTemplate
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Core
  alias Firmowid.Core.OnboardingDraft.Changes.Broadcast
  alias Firmowid.Core.OnboardingDraft.Changes.ResetConnections
  alias Firmowid.Core.OnboardingDraft.Changes.ResetForNewCompany
  alias Firmowid.Core.OnboardingDraft.Token
  alias Firmowid.Core.User
  alias Firmowid.Invoicing.VatExemption
  alias Firmowid.Ksef.EncryptedBinaryType
  alias Firmowid.Resource
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query
  require Resource

  @steps [:company, :industry, :ksef, :bank, :plan]
  @connection_states [:none, :connecting, :connected, :failed, :skipped]
  @ksef_failures [
    :invalid_credentials,
    :authentication_failed,
    :certificate_limit_exhausted,
    :connection_failed
  ]

  @fields [
    :nip,
    :registry_snapshot,
    :name,
    :address,
    :legal_form,
    :is_vat_payer,
    :vat_exemption_type,
    :vat_exemption_basis,
    :email,
    :industry,
    :bills_hourly,
    :ksef_state,
    :bank_state,
    :skipped_steps,
    :last_step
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

    read :by_id do
      description "Finds the unexpired draft that a signed sign-in link names."
      get? true
      argument :id, :uuid, allow_nil?: false

      filter expr(
               id == ^arg(:id) and is_nil(founded_organization_id) and
                 last_activity_at > ago(30, :day)
             )
    end

    read :own do
      description "Finds the actor's newest unexpired draft, the one their account left unfinished."
      get? true

      filter expr(
               user_id == ^actor(:id) and is_nil(founded_organization_id) and
                 last_activity_at > ago(30, :day)
             )

      prepare build(sort: [last_activity_at: :desc], limit: 1)
    end

    create :create do
      description """
      Starts a draft and returns its token once, in the `:token` metadata. A caller that keeps
      the token in a cookie before the first answer passes it as the argument instead.
      """

      primary? true
      accept @fields ++ [:user_id]

      argument :token, :string, sensitive?: true, constraints: [min_length: 32, max_length: 128]

      metadata :token, :string, allow_nil?: false

      change fn changeset, _context ->
        token = Ash.Changeset.get_argument(changeset, :token) || Token.generate()

        changeset
        |> Ash.Changeset.force_change_attribute(:token_hash, Token.hash(token))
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
      description "Saves the answers of a step and counts as activity."
      primary? true
      require_atomic? false
      accept @fields

      # Only the connection actions below say a connection works or is under way.
      validate attribute_in(:ksef_state, [:none, :skipped]), where: changing(:ksef_state)
      validate attribute_in(:bank_state, [:none, :skipped]), where: changing(:bank_state)

      change ResetConnections
      change ResetForNewCompany
      change set_attribute(:last_activity_at, &DateTime.utc_now/0)
    end

    update :assign_user do
      description "Ties the draft to the account of a visitor who logged in in the middle of the steps."
      require_atomic? false
      accept [:user_id]
      change set_attribute(:last_activity_at, &DateTime.utc_now/0)
    end

    update :rekey do
      description "Gives the draft a new token, which a browser of its account then holds instead of the old one."
      require_atomic? false
      accept []

      argument :token, :string,
        allow_nil?: false,
        sensitive?: true,
        constraints: [min_length: 32, max_length: 128]

      change fn changeset, _context ->
        Ash.Changeset.force_change_attribute(
          changeset,
          :token_hash,
          Token.hash(Ash.Changeset.get_argument(changeset, :token))
        )
      end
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

    # The visitor is anonymous: the token is the credential. `:read` and `:expired` have no
    # other rule, so nobody can list drafts.
    policy action([:by_token, :create, :update, :destroy]) do
      authorize_if always()
    end

    # A signed link names the draft: whoever holds one proved the draft's mailbox. The login
    # that began in the flow names it too, from the session (see `LoginIntent`).
    policy action([:by_id, :assign_user]) do
      authorize_if {SystemActorRole, roles: [:onboarding_link]}
    end

    # The account is the credential of its own draft.
    policy action([:own, :rekey]) do
      authorize_if expr(user_id == ^actor(:id))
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

    attribute :bills_hourly, :boolean, public?: true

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

    attribute :ksef_challenge, :string,
      description: "The challenge of the Profil Zaufany document the visitor was asked to sign."

    attribute :bank_state, :atom,
      public?: true,
      allow_nil?: false,
      default: :none,
      constraints: [one_of: @connection_states]

    attribute :bank_requisition_id, :uuid,
      description: "The GoCardless requisition the visitor was sent to the bank with."

    attribute :founded_organization_id, :uuid,
      description: "The company founded while the KSeF connection was still running."

    attribute :skipped_steps, {:array, :atom},
      public?: true,
      allow_nil?: false,
      default: [],
      constraints: [items: [one_of: @steps]]

    attribute :last_step, :atom, public?: true, constraints: [one_of: @steps]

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
