# credo:disable-for-this-file AshCredo.Check.Refactor.LargeResource
defmodule Firmowid.Core.Organization do
  @moduledoc """
  Ash resource for the `organizations` table.

  No multitenancy — organizations are the identity layer.
  Owns members, invites, and organization configuration.
  """
  use Ash.Resource,
    domain: Firmowid.Core,
    authorizers: [Ash.Policy.Authorizer],
    simple_notifiers: [
      Firmowid.Core.Notifiers.InboxChanged,
      Firmowid.Core.Notifiers.OnboardingStarted
    ],
    fragments: [
      Firmowid.Core.Organization.Persistence,
      Firmowid.Core.Organization.NipCheck,
      Firmowid.Core.Organization.Usage
    ]

  use Gettext, backend: Firmowid.Gettext

  alias Ash.Resource.Change.Builtins
  alias Firmowid.Analysis.IndustryTemplate
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Billing.PlanLimits
  alias Firmowid.Blobs.Blob
  alias Firmowid.Blobs.Validations.NotDocumentBlob
  alias Firmowid.Blobs.Validations.ReadableBlob
  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.PlanIncludes
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Core
  alias Firmowid.Core.Changes.CancelStripeSubscription
  alias Firmowid.Core.Changes.CleanupOldAvatarBlob
  alias Firmowid.Core.Changes.DefaultDisplayName
  alias Firmowid.Core.Changes.EnqueueNipCheck
  alias Firmowid.Core.Changes.FollowStripeSubscription
  alias Firmowid.Core.Changes.GenerateAvatarVariants
  alias Firmowid.Core.Terms
  alias Firmowid.Core.User
  alias Firmowid.Core.Validations.InvoiceNumberExample
  alias Firmowid.Core.Validations.ValidateNip
  alias Firmowid.Guidance
  alias Firmowid.Invoicing.VatExemption
  alias Firmowid.Resource
  alias Firmowid.Taxes.Changes.RecalculateForecasts

  require Resource

  @welcome_period_days 60

  # One plain address: a comma, a colon (a pasted "mailto:"), a bracket or a quote would make Resend
  # read another address or none in the Reply-To of every invoice e-mail.
  @invoice_email_format ~r/^[^\s@,;:<>"()\[\]\\]+@[^\s@,;:<>"()\[\]\\]+\.[^\s@,;:<>"()\[\]\\]+$/

  code_interface do
    define :destroy, action: :destroy
  end

  actions do
    defaults [:read]

    read :current do
      description "The organization the caller works in now, also for a person who belongs to several."
      get? true
      filter expr(id == ^tenant())
    end

    read :list do
      description "List organizations with optional search and plan filters."

      pagination keyset?: true, required?: false

      argument :search, :string

      argument :billing_plan, :atom do
        constraints one_of: PlanCatalog.plans()
      end

      prepare build(filter: expr(billing_plan == ^arg(:billing_plan))) do
        where present(:billing_plan)
      end

      prepare {Firmowid.Preparations.ParadeDBSearch, columns: ~w(name nip)a, argument: :search}
    end

    # ── Create ──────────────────────────────────────────────────────
    create :create do
      description "Create a new organization and assign its owner."

      accept [
        :name,
        :display_name,
        :nip,
        :address,
        :is_vat_payer,
        :vat_exemption_type,
        :vat_exemption_basis,
        :industry,
        :legal_form,
        :invoice_email
      ]

      argument :owner_name, :string,
        allow_nil?: false,
        description: "The owner's name, stored on their member."

      argument :start_onboarding, :boolean,
        default: false,
        description: "Whether the owner still takes the first steps, which the app leads them back to."

      pipe_through [:company_details]

      validate match(:invoice_email, @invoice_email_format),
        message: gettext_noop("must be a valid e-mail address")

      change set_attribute(:owner_id, actor(:id))

      change set_attribute(:onboarding_completed_at, &DateTime.utc_now/0),
        where: [argument_equals(:start_onboarding, false)]

      change after_action(fn changeset, organization, _context ->
               owner_name = Ash.Changeset.get_argument(changeset, :owner_name)

               with {:ok, _member} <-
                      Core.join_organization(
                        organization.owner_id,
                        organization.id,
                        :admin,
                        owner_name
                      ) do
                 {:ok, organization}
               end
             end)

      # The admins of a new company get the welcome email an hour later, worded for
      # what they connected by then.
      change after_action(fn _changeset, organization, _context ->
               with {:ok, _job} <-
                      Guidance.send_later(organization.id, Guidance.Emails.Welcome, 60 * 60) do
                 {:ok, organization}
               end
             end),
             where: [argument_equals(:start_onboarding, true)]
    end

    # ── General update ──────────────────────────────────────────────
    update :update do
      description "Update general organization settings."
      primary? true
      require_atomic? false

      accept [
        :name,
        :display_name,
        :nip,
        :address,
        :correspondence_address,
        :is_vat_payer,
        :industry,
        :vat_exemption_type,
        :vat_exemption_basis,
        :legal_form
      ]

      pipe_through [:company_details]

      change RecalculateForecasts,
        where: any([changing(:legal_form), changing(:is_vat_payer), changing(:is_cash_account)])
    end

    # ── Scoped updates ──────────────────────────────────────────────
    update :update_basic_info do
      description "Update the basic business details for an organization."
      require_atomic? false

      accept [
        :nip,
        :address,
        :correspondence_address,
        :name,
        :display_name,
        :is_vat_payer,
        :industry,
        :vat_exemption_type,
        :vat_exemption_basis,
        :invoice_email
      ]

      argument :is_same_correspondence_address, :boolean

      pipe_through [:company_details]

      # One plain address: a comma, a colon (a pasted "mailto:"), a bracket or a quote would
      # make Resend read another address or none in the Reply-To of every invoice e-mail.
      validate match(:invoice_email, @invoice_email_format),
        message: gettext_noop("must be a valid e-mail address")

      change RecalculateForecasts,
        where: any([changing(:legal_form), changing(:is_vat_payer), changing(:is_cash_account)])

      change set_attribute(:correspondence_address, nil),
        where: [argument_equals(:is_same_correspondence_address, true)]
    end

    update :complete_onboarding do
      description "Mark the first steps of a just created organization as done."
      accept []
      change set_attribute(:onboarding_completed_at, &DateTime.utc_now/0)
    end

    update :remember_cash_accounting do
      description "Remember whether the last domestic invoice used cash accounting, for the next one to start with."
      require_atomic? false
      accept [:is_cash_account]

      change RecalculateForecasts, where: changing(:is_cash_account)
    end

    update :update_billing_plan do
      description "Set the organization's plan by hand; a Stripe subscription it had is cancelled."
      accept [:billing_plan]
      require_atomic? false

      # The caller's record may be older than a purchase: cancel what the organization has now.
      # Every write of this row conflicts with this lock, while a token exchange can still
      # save a grant referencing it: the plan change goes on to archive members, which waits
      # for their accounts (see `Firmowid.Core.OauthConsent`). A member joining meanwhile
      # references the row too and is not held back, so a switch-off may miss them; the next
      # `PlanLimits` worker run catches them, as after a plan Stripe changed.
      change get_and_lock("FOR NO KEY UPDATE")
      change CancelStripeSubscription
      pipe_through [:plan_change]
    end

    update :link_stripe_customer do
      description "Remember the organization's customer at Stripe."
      accept [:stripe_customer_id]
    end

    update :follow_stripe_subscription do
      description "Make the plan follow a Stripe subscription as Stripe reports it now."
      accept []
      require_atomic? false

      argument :stripe_subscription, :map, allow_nil?: false

      # The change compares the locked row with the caller's record; the lock is the one of
      # `:update_billing_plan`.
      change get_and_lock("FOR NO KEY UPDATE")
      change FollowStripeSubscription
      pipe_through [:plan_change]
    end

    update :update_invoice_branding do
      description "Choose whether the company's invoices carry Firmowid's logo and link."
      accept [:hide_firmowid_branding]
    end

    update :set_payment_reminders do
      description "Choose whether clients get automatic reminders about the company's overdue invoices."
      accept [:payment_reminders_enabled]
    end

    update :set_ksef_invoice_emails do
      description "Choose whether the company's administrators get emails about new cost invoices from KSeF."
      accept [:ksef_invoice_emails_enabled]
    end

    update :set_invoice_numbering do
      description "Choose the format of the numbers suggested for new invoices, by a sample number, and whether private persons have their own."
      require_atomic? false

      accept [
        :invoice_number_example,
        :separate_individual_numbering,
        :individual_invoice_number_example,
        :stripe_invoice_number_example
      ]

      validate {InvoiceNumberExample,
                attributes: [
                  :invoice_number_example,
                  :individual_invoice_number_example,
                  :stripe_invoice_number_example
                ]}
    end

    update :update_plan_limit_decision do
      description "Record when admins must decide about usage above the plan limits, or that it fits the plan again."
      accept [:plan_limit_decision_on, :plan_limit_free_month_used_at]
    end

    update :update_avatar do
      description "Replace the organization's avatar blob."
      accept [:avatar_blob_id]
      require_atomic? false

      validate ReadableBlob
      # Says nothing about a file the actor may not read.
      validate NotDocumentBlob, only_when_valid?: true

      change CleanupOldAvatarBlob
      change GenerateAvatarVariants
    end

    # ── Destroy ─────────────────────────────────────────────────────
    destroy :destroy do
      description "Delete an organization and its dependent data."
      require_atomic? false

      # The caller's record may be older than a purchase: cancel what the organization has now.
      change get_and_lock_for_update()
      change CancelStripeSubscription
    end
  end

  policies do
    bypass [{SystemActorRole, roles: [:avatar_cleanup]}, action(:read)] do
      authorize_if expr(id == ^actor(:org_id) and avatar_blob_id == ^actor(:blob_id))
    end

    bypass actor_attribute_equals(:system_role, :superuser) do
      authorize_if always()
    end

    bypass [
      {SystemActorRole, roles: [:vat_id_checker]},
      action([:read, :record_nip_check])
    ] do
      authorize_if expr(id == ^actor(:org_id))
    end

    bypass {SystemActorRole, roles: [:cross_tenant_reader]} do
      authorize_if action_type(:read)
    end

    # The digest asks its organization whether to say it is the last one after the welcome
    # period, the onboarding tracker whether its setup is still pending (see Firmowid.Analytics),
    # and the guidance mailer what its emails say (see Firmowid.Guidance).
    bypass [
      {SystemActorRole, roles: [:ksef_digest, :onboarding_tracker, :guidance_mailer]},
      action(:read)
    ] do
      authorize_if expr(id == ^actor(:org_id))
    end

    bypass [
      {SystemActorRole, roles: [:plan_limits]},
      action([:read, :update_plan_limit_decision])
    ] do
      authorize_if expr(id == ^actor(:org_id))
    end

    bypass [
      {SystemActorRole, roles: [:billing]},
      action([:read, :link_stripe_customer, :follow_stripe_subscription])
    ] do
      authorize_if expr(id == ^actor(:org_id))
    end

    # Actors built for one organization read only that organization; the classifier reads the
    # industry whose categories it chooses from, the invoice processor the seller of its invoices,
    # the document processor the NIP that tells the buyer of a cost invoice from its seller, the
    # invoice matcher the NIP that tells the organization's own KSeF numbers.
    bypass [
      {SystemActorRole,
       roles: [
         :analysis_classifier,
         :billing_snapshotter,
         :document_blob_processor,
         :invoice_matcher,
         :item_suggester,
         :ksef_session,
         :recurring_invoicer,
         :sales_invoice_processor,
         :tax_forecaster
       ]},
      action_type(:read)
    ] do
      authorize_if expr(id == ^actor(:org_id))
    end

    # Names the organizations the account can switch between.
    bypass [{SystemActorRole, roles: [:actor_member_loader]}, action_type(:read)] do
      authorize_if expr(exists(members, user_id == ^actor(:user_id) and is_nil(archived_at)))
    end

    # A company API key's account (the only actor with an `organization_id`) belongs to its
    # organization the way a member does.
    policy action_type(:read) do
      authorize_if expr(id == ^actor([:member, :organization_id]))
      authorize_if expr(id == ^actor(:organization_id))
    end

    # Any authenticated user may create an organization, also next to the ones
    # they already belong to. The owner is always the acting user.
    policy action_type(:create) do
      authorize_if actor_present()
    end

    policy [
      action([
        :update,
        :update_basic_info,
        :update_avatar,
        :complete_onboarding
      ]),
      {ActorRole, role: :admin}
    ] do
      authorize_if expr(id == ^actor([:member, :organization_id]))
    end

    policy [action(:update_invoice_branding), {ActorRole, role: :admin}] do
      forbid_unless {PlanIncludes, feature: :unbranded_invoices}
      authorize_if expr(id == ^actor([:member, :organization_id]))
    end

    policy [
      action([:set_payment_reminders, :set_ksef_invoice_emails, :set_invoice_numbering]),
      {ActorRole, role: :admin}
    ] do
      authorize_if expr(id == ^actor([:member, :organization_id]))
    end

    # Whoever issues an invoice records its cash accounting for the next one.

    policy [action(:remember_cash_accounting), {AtLeastRole, role: :accountant}] do
      authorize_if expr(id == ^actor([:member, :organization_id]))
      authorize_if expr(id == ^actor(:organization_id))
    end

    policy [action(:remember_cash_accounting), {ActorRole, role: :sales_invoicing}] do
      authorize_if expr(id == ^actor([:member, :organization_id]))
      authorize_if expr(id == ^actor(:organization_id))
    end

    policy action(:update_billing_plan) do
      authorize_if actor_attribute_equals(:system_role, :superuser)
    end

    policy [action_type(:destroy), {ActorRole, role: :admin}] do
      authorize_if expr(id == ^actor([:member, :organization_id]))
    end
  end

  validations do
    validate present(:vat_exemption_basis) do
      where [attribute_equals(:vat_exemption_type, :other)]
      message gettext_noop("Provide the legal basis for the VAT exemption.")
    end
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :name, :string,
      public?: true,
      allow_nil?: false,
      description: "The full registered name, which invoices and KSeF carry."

    attribute :display_name, :string,
      public?: true,
      allow_nil?: false,
      description: "The short name the app shows, the full `name` unless set."

    attribute :nip, :string, public?: true, allow_nil?: false
    attribute :address, :string, public?: true
    attribute :correspondence_address, :string, public?: true
    attribute :is_vat_payer, :boolean, public?: true, default: true

    attribute :legal_form, :atom,
      public?: true,
      description:
        "How the company is organized, which decides who pays income tax: a sole proprietorship (JDG) or civil " <>
          "partnership (spółka cywilna) owner, or a limited company (sp. z o.o.); nil until answered.",
      constraints: [one_of: [:sole_proprietorship, :civil_partnership, :limited_company]]

    attribute :industry, :atom,
      public?: true,
      allow_nil?: false,
      default: :services,
      description: "The industry template the financial analysis follows.",
      constraints: [one_of: IndustryTemplate.industries()]

    attribute :onboarding_completed_at, :utc_datetime_usec,
      public?: true,
      description: "When the owner finished the first steps; until then the app leads admins back to them."

    # A new organization starts it on creation; the ones that existed before got the
    # moment the column was added (the migration's default).
    attribute :welcome_period_started_at, :utc_datetime_usec,
      public?: true,
      allow_nil?: false,
      default: &DateTime.utc_now/0,
      source: :trial_started_at,
      description: "When the welcome period began: 60 days in which every plan gets the emails about new KSeF invoices."

    attribute :avatar_blob_id, :uuid, public?: true

    attribute :billing_plan, :atom,
      public?: true,
      allow_nil?: false,
      default: :free,
      constraints: [one_of: PlanCatalog.plans()]

    attribute :stripe_customer_id, :string,
      public?: true,
      description: "The organization's customer at Stripe, created with its first checkout or by a superuser."

    attribute :stripe_subscription_id, :string,
      public?: true,
      description:
        "The Stripe subscription that gives the organization its plan; none while the plan is free or set by hand."

    attribute :plan_limit_decision_on, :date,
      public?: true,
      description:
        "The day from which admins must buy a higher plan or choose what stays switched on; nil while usage fits the plan."

    attribute :plan_limit_free_month_used_at, :utc_datetime_usec,
      public?: true,
      description: "When usage first went above a plan limit, which postponed the decision to the next month, once."

    # The company's choice, kept when the plan drops; `Invoicing.firmowid_branding?/1`
    # applies it only while the plan includes `:unbranded_invoices`.
    attribute :hide_firmowid_branding, :boolean,
      public?: true,
      allow_nil?: false,
      default: false,
      description: "Whether the company asked to leave Firmowid's logo and link off its invoices."

    attribute :payment_reminders_enabled, :boolean,
      public?: true,
      allow_nil?: false,
      default: true,
      description: "Whether clients get a reminder every week about the company's overdue invoices sent by e-mail."

    # The company's choice, apart from whether its plan has these emails (`ksef_invoice_emails?`);
    # `SendKsefInvoiceDigestWorker` applies it.
    attribute :ksef_invoice_emails_enabled, :boolean,
      public?: true,
      allow_nil?: false,
      default: true,
      description: "Whether the company's administrators want the emails about new cost invoices from KSeF."

    attribute :invoice_email, :string,
      public?: true,
      allow_nil?: true,
      constraints: [max_length: 255, trim?: true, allow_empty?: false],
      description: "Where clients' replies to the company's invoice e-mails go; the owner's address when not set."

    # A sample number shows the format (`Invoicing.SalesInvoice.NumberFormat`); without one a new
    # invoice continues the latest (`Invoicing.SalesInvoice.Numbering.new_invoice_format/3`).
    attribute :invoice_number_example, :string,
      public?: true,
      constraints: [max_length: 50, trim?: true, allow_empty?: false],
      description:
        "A sample number in the format suggested for new invoices; nil to continue the format of the latest one."

    attribute :separate_individual_numbering, :boolean,
      public?: true,
      allow_nil?: false,
      default: true,
      description: "Whether invoices to private persons are numbered in a format of their own."

    attribute :individual_invoice_number_example, :string,
      public?: true,
      constraints: [max_length: 50, trim?: true, allow_empty?: false],
      description:
        "A sample number for invoices to private persons, used only with a numbering of their own; nil to continue the latest one's."

    attribute :stripe_invoice_number_example, :string,
      public?: true,
      constraints: [max_length: 50, trim?: true, allow_empty?: false],
      description:
        "A sample number for the invoices issued for Stripe payments; nil to number them like the others. Other invoices never continue its format."

    attribute :vat_exemption_type, :atom,
      public?: true,
      allow_nil?: true,
      constraints: [one_of: VatExemption.valid_types()]

    attribute :vat_exemption_basis, :string,
      public?: true,
      allow_nil?: true,
      constraints: [max_length: 256, trim?: true, allow_empty?: false]

    attribute :is_cash_account, :boolean,
      public?: true,
      allow_nil?: false,
      default: false,
      description: "Whether the last domestic invoice used cash accounting (metoda kasowa); a new one starts with it."

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :owner, User do
      allow_nil? false
      attribute_writable? true
    end

    belongs_to :avatar_blob, Blob do
      allow_nil? true
      attribute_writable? true
      define_attribute? false
      source_attribute :avatar_blob_id
    end

    has_many :members, Firmowid.Core.Member
    has_many :terms_decisions, Firmowid.Core.TermsDecision
  end

  pipelines do
    # Normalizes and validates the company details in every action that edits them.
    pipeline :company_details do
      change set_attribute(:vat_exemption_type, nil),
        where: [attribute_equals(:is_vat_payer, true)]

      change set_attribute(:vat_exemption_basis, nil),
        where: [attribute_does_not_equal(:vat_exemption_type, :other)]

      change DefaultDisplayName
      validate match(:nip, ~r/^[0-9]{10}$/)
      validate {ValidateNip, field: :nip}

      # A changed NIP has not been checked yet; `VatIdCheckWorker` checks it right away.
      change set_attribute(:nip_status, nil), where: [changing(:nip)]
      change set_attribute(:nip_checked_at, nil), where: [changing(:nip)]
      change set_attribute(:nip_registers, nil), where: [changing(:nip)]
      change EnqueueNipCheck, where: [changing(:nip)]
    end

    # Every change of the plan brings back what a lower plan switched off.
    pipeline :plan_change do
      # Before this row is locked for its update, after the transaction holds it (see
      # `Firmowid.Core`): switching members off locks each member, then their OAuth
      # connections and account.
      change Builtins.before_action(
               fn changeset, _context ->
                 case PlanLimits.lock_members(changeset.data.id) do
                   :ok -> changeset
                   {:error, error} -> Ash.Changeset.add_error(changeset, error)
                 end
               end,
               prepend?: true
             )

      # Qualified: the section also imports the preparation `after_action/1`.
      change Builtins.after_action(fn changeset, organization, _context ->
               PlanLimits.plan_changed(organization, changeset.data.billing_plan)
             end)
    end
  end

  calculations do
    calculate :vat_eu, :string, expr("PL" <> nip)

    # The owner's latest decision counts; without one, an owner who created their account
    # under the current version accepted it then.
    calculate :terms_accepted?,
              :boolean,
              expr(
                if is_nil(terms_decision) do
                  not is_nil(owner_terms_version) and owner_terms_version == ^Terms.version()
                else
                  terms_decision == :accepted
                end
              ),
              allow_nil?: false

    # The versions are ISO dates, so an owner who registered under a later one accepted no less.
    calculate :previous_terms_accepted?,
              :boolean,
              expr(
                if is_nil(previous_terms_decision) do
                  not is_nil(owner_terms_version) and
                    owner_terms_version >= ^Terms.previous_version()
                else
                  previous_terms_decision == :accepted
                end
              ),
              allow_nil?: false

    # `Terms.accepted?/1` for filters. `lazy` reads the day before each query, not at compile time.
    calculate :binding_terms_accepted?,
              :boolean,
              expr(
                terms_accepted? or
                  (previous_terms_accepted? and not lazy({Terms, :in_effect?, []}))
              ),
              allow_nil?: false

    calculate :welcome_period_ends_at,
              :utc_datetime_usec,
              expr(datetime_add(welcome_period_started_at, ^@welcome_period_days, :day))

    calculate :in_welcome_period?, :boolean, expr(welcome_period_ends_at > now())

    # The welcome email promises these emails for the first 60 days on every plan.
    calculate :ksef_invoice_emails?,
              :boolean,
              expr(
                billing_plan in ^PlanCatalog.plans_including(:ksef_invoice_emails) or
                  in_welcome_period?
              )

    # A paid plan nobody pays for: set by hand, not bought.
    calculate :plan_granted?,
              :boolean,
              expr(billing_plan in ^PlanCatalog.paid_plans() and is_nil(stripe_subscription_id))
  end

  # Whether the organization may work under the current legal texts is everyone's business in
  # it, not only the owner's, who alone reads the decisions themselves (with their addresses).
  aggregates do
    first :owner_terms_version, :owner, :terms_accepted_version do
      authorize? false
    end

    first :terms_decision, :terms_decisions, :decision do
      description "The owner's latest decision on the current version of the legal texts."
      filter expr(version == ^Terms.version())
      sort inserted_at: :desc, id: :desc
      authorize? false
      # The relationship already keeps it to this organization, the decisions' tenant.
      multitenancy :bypass
    end

    first :previous_terms_decision, :terms_decisions, :decision do
      description "The owner's latest decision on the version before it, in effect until the current one is."
      filter expr(version == ^Terms.previous_version())
      sort inserted_at: :desc, id: :desc
      authorize? false
      multitenancy :bypass
    end

    first :latest_terms_decision, :terms_decisions, :decision do
      description "The owner's latest decision on any version of the legal texts."
      sort inserted_at: :desc, id: :desc
      authorize? false
      multitenancy :bypass
    end
  end
end
