# credo:disable-for-this-file AshCredo.Check.Refactor.LargeResource
# Credential's actions, state machine, policies, and code interfaces form one cohesive resource.
defmodule Firmowid.Ksef.Credential do
  @moduledoc """
  Ash resource for storing KSeF authentication credentials per organization.

  Credentials are stored encrypted and support token-based, uploaded-certificate,
  and Firmowid-generated certificate authentication methods.

  Not multitenant: creates set `organization_id` from the tenant, and `:get` and
  `:internal` read the tenant's credential.
  """

  use Ash.Resource,
    simple_notifiers: [
      Firmowid.Core.Notifiers.InboxChanged,
      Firmowid.Ksef.Notifiers.OnboardingStepCompleted
    ],
    domain: Firmowid.Ksef,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshStateMachine, AshOban],
    notifiers: [Ash.Notifier.PubSub]

  use Gettext, backend: Firmowid.Gettext

  alias AshOban.Checks.AshObanInteraction
  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.OrganizationAdmin
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Ksef.Actions.ConnectionStatus
  alias Firmowid.Ksef.Changes.RevokeSupersededCertificate
  alias Firmowid.Ksef.Changes.SetCredentialExpiration
  alias Firmowid.Ksef.Services.XadesSigner
  alias Firmowid.Ksef.Validations.ValidateKsefToken
  alias Firmowid.Ksef.Validations.ValidateSignedAuthTokenRequest
  alias Firmowid.Ksef.Workers.CertificateEnrollmentWorker
  alias Firmowid.Ksef.Workers.SessionWorker

  @failure_reasons ~w(authentication_failed certificate_limit_exhausted enrollment_failed invalid_credentials)a

  postgres do
    table "ksef_credentials"
    repo Firmowid.Repo
  end

  # The decrypted material is for the KSeF session and its certificate rollover only.
  field_policies do
    private_fields :include

    field_policy :credentials do
      authorize_if {SystemActorRole, roles: [:ksef_session]}
      authorize_if AshObanInteraction
    end

    field_policy :* do
      authorize_if always()
    end
  end

  state_machine do
    state_attribute :status
    initial_states [:authenticating, :authenticating_epuap]
    default_initial_state :authenticating

    transitions do
      transition :prepare_enrollment, from: :authenticating_epuap, to: :preparing_enrollment
      transition :wait_for_certificate, from: :preparing_enrollment, to: :wait_for_certificate

      transition :complete_certificate_enrollment,
        from: :wait_for_certificate,
        to: :authenticating

      transition :mark_working, from: [:authenticating, :working], to: :working
      transition :refresh_certificate, from: :working, to: :refreshing
      transition :supersede_certificate, from: :refreshing, to: :working
      transition :recover_certificate_refresh, from: :refreshing, to: :working
    end
  end

  oban do
    triggers do
      trigger :refresh_certificate do
        action :refresh_certificate
        read_action :refreshable_certificates

        where expr(
                status == :working and auth_type in [:certificate, :generated_certificate] and
                  expires_on <= from_now(30, :day)
              )

        scheduler_cron "0 3 * * *"
        max_attempts 3
        queue :ksef_sessions

        worker_module_name Firmowid.Ksef.Credential.Worker.RefreshCertificate
        scheduler_module_name Firmowid.Ksef.Credential.Scheduler.RefreshCertificate
      end
    end
  end

  code_interface do
    define :read
    define :destroy
    define :prepare_enrollment
    define :wait_for_certificate
    define :complete_certificate_enrollment, args: [:credentials]
    define :mark_working
    define :refresh_certificate
    define :supersede_certificate, args: [:credentials]
    define :recover_certificate_refresh
    define :delete_failed, args: [:reason]
    define :get_internal, action: :internal, get?: true, not_found_error?: false
    define :all_organization_ids
    define :connection_statuses, args: [:organization_ids]
    define :refreshable_certificates
    define :backfill_expiration_metadata
    define :authenticate_with_token, args: [:ksef_token]

    define :authenticate_with_uploaded_certificate,
      args: [:certificate, :private_key, :private_key_password]

    define :enroll_ksef_certificate, args: [:signed_auth_token_request, :challenge]
  end

  actions do
    # Default and lifecycle actions are internal; disconnect is exposed as Ksef.unauthenticate/1.
    defaults [:read, :destroy]

    action :connection_status, :map do
      description "Return only the current organization's KSeF connection metadata, never credentials."
      allow_nil? false

      constraints fields: [
                    status: [
                      type: :atom,
                      allow_nil?: false,
                      constraints: [one_of: [:disconnected, :connecting, :connected, :expired]]
                    ],
                    can_connect: [type: :boolean, allow_nil?: false],
                    auth_method: [
                      type: :atom,
                      constraints: [one_of: [:token, :certificate, :generated_certificate]]
                    ],
                    expires_on: [type: :date],
                    data_freshness: [
                      type: :atom,
                      allow_nil?: false,
                      constraints: [one_of: [:unknown]]
                    ]
                  ]

      run ConnectionStatus
    end

    update :prepare_enrollment do
      description "Mark generated-certificate enrollment as ready to submit a certificate request."
      require_atomic? false
      public? false
      change transition_state(:preparing_enrollment)
    end

    update :wait_for_certificate do
      description "Mark generated-certificate enrollment as waiting for KSeF certificate issuance."
      require_atomic? false
      public? false
      change transition_state(:wait_for_certificate)
    end

    update :complete_certificate_enrollment do
      description "Persist generated certificate material and mark the credential ready for KSeF authentication."
      primary? true
      require_atomic? false
      public? false
      accept [:credentials]
      change transition_state(:authenticating)

      change after_action(fn _changeset, credential, _context ->
               with {:ok, _job} <- SessionWorker.enqueue(credential.organization_id),
                    do: {:ok, credential}
             end)
    end

    update :mark_working do
      description "Mark a credential as connected and ready to use."
      require_atomic? false
      public? false
      change transition_state(:working)
    end

    update :refresh_certificate do
      description "AshOban trigger action — enqueue rollover for a KSeF certificate near expiration."
      require_atomic? false
      public? false

      validate attribute_in(:auth_type, [:certificate, :generated_certificate])

      change transition_state(:refreshing)

      change after_action(fn _changeset, credential, _context ->
               with {:ok, _job} <- CertificateEnrollmentWorker.enqueue_refresh(credential),
                    do: {:ok, credential}
             end)
    end

    update :supersede_certificate do
      description "Replace a working KSeF certificate after successful rollover."
      require_atomic? false
      public? false
      accept [:credentials]

      validate attribute_in(:auth_type, [:certificate, :generated_certificate])
      change set_attribute(:auth_type, :generated_certificate)
      change transition_state(:working)
      change {RevokeSupersededCertificate, []}

      # KSeF calls may outlive a refresh: finish only the one this credential is still in.
      change fn changeset, _context ->
        Ash.Changeset.filter(changeset, updated_at: changeset.data.updated_at)
      end
    end

    update :recover_certificate_refresh do
      description "Return a credential to working after its certificate rollover cannot continue."
      require_atomic? false
      public? false
      change transition_state(:working)

      # KSeF calls may outlive a refresh: finish only the one this credential is still in.
      change fn changeset, _context ->
        Ash.Changeset.filter(changeset, updated_at: changeset.data.updated_at)
      end

      # refresh can fail if KSeF limit of certificates is reached
    end

    update :backfill_expiration_metadata do
      description "Persist certificate expiration metadata for an existing credential."
      require_atomic? false
      public? false
    end

    destroy :delete_failed do
      description "Delete a credential workflow after final authentication or enrollment failure."
      argument :reason, :atom, allow_nil?: false, constraints: [one_of: @failure_reasons]
    end

    read :get do
      description "Fetch the active KSeF credential for the current organization."
      get? true
      filter expr(organization_id == ^tenant() and status in [:working, :refreshing])
      prepare build(load: [:expires_on])
    end

    read :internal do
      description "Fetch any internal KSeF credential for the current organization."
      get? true
      filter expr(organization_id == ^tenant())
      prepare build(load: [:expires_on])
    end

    read :all_organization_ids do
      description "List organization IDs that currently have stored KSeF credentials."
      filter expr(status in [:working, :refreshing])
      prepare build(select: [:organization_id])
    end

    read :connection_statuses do
      description "List only the connection metadata of the given organizations' credentials, never secrets."
      argument :organization_ids, {:array, :uuid}, allow_nil?: false

      filter expr(organization_id in ^arg(:organization_ids))
      prepare build(select: [:organization_id, :status, :expires_on])
    end

    read :refreshable_certificates do
      description "List working certificate credentials for automatic KSeF certificate rollover."
      filter expr(status == :working and auth_type in [:certificate, :generated_certificate])
      pagination keyset?: true
    end

    create :authenticate_with_token do
      description "Authenticate the organization with KSeF using a token."
      primary? true
      argument :ksef_token, :string, allow_nil?: false

      validate {ValidateKsefToken, []}

      change set_attribute(:auth_type, :token)
      change set_attribute(:organization_id, tenant())
      change set_attribute(:credentials, arg(:ksef_token))

      change after_action(fn _changeset, credential, _context ->
               with {:ok, _job} <- SessionWorker.enqueue(credential.organization_id),
                    do: {:ok, credential}
             end)
    end

    create :authenticate_with_uploaded_certificate do
      description "Authenticate with an uploaded KSeF certificate."
      argument :certificate, :string, allow_nil?: false
      argument :private_key, :string, allow_nil?: false
      argument :private_key_password, :string, allow_nil?: true

      # Both files arrive as the raw bytes the user uploaded. Bytes that are not
      # text (a DER file, or a PEM file with binary data after it) are refused here
      # rather than failing when stored as JSON below. A key that does not open with
      # the password or belongs to another certificate is refused here too, before
      # the session worker tries to sign in with it.
      validate fn changeset, _context ->
        certificate = Ash.Changeset.get_argument(changeset, :certificate)
        private_key = Ash.Changeset.get_argument(changeset, :private_key)
        password = Ash.Changeset.get_argument(changeset, :private_key_password)
        message = gettext_noop("Could not sign in to KSeF. Check the files and the key password.")

        cond do
          not String.valid?(certificate) or
              not match?({:ok, _certificate}, X509.Certificate.from_pem(certificate)) ->
            {:error, field: :certificate, message: message}

          not String.valid?(private_key) or
              XadesSigner.validate_credentials(certificate, private_key, password) != :ok ->
            {:error, field: :private_key, message: message}

          true ->
            :ok
        end
      end

      change set_attribute(:auth_type, :certificate)
      change set_attribute(:organization_id, tenant())

      change fn changeset, _context ->
               cert = Ash.Changeset.get_argument(changeset, :certificate)
               key = Ash.Changeset.get_argument(changeset, :private_key)
               password = Ash.Changeset.get_argument(changeset, :private_key_password)

               credentials =
                 Jason.encode!(%{
                   "certificate" => cert,
                   "private_key" => key,
                   "private_key_password" => password
                 })

               Ash.Changeset.force_change_attribute(changeset, :credentials, credentials)
             end,
             only_when_valid?: true

      change after_action(fn _changeset, credential, _context ->
               with {:ok, _job} <- SessionWorker.enqueue(credential.organization_id),
                    do: {:ok, credential}
             end)
    end

    create :enroll_ksef_certificate do
      description "Enqueue externally signed XAdES authentication and KSeF certificate enrollment."
      argument :signed_auth_token_request, :string, allow_nil?: false
      argument :challenge, :string, allow_nil?: false

      validate {ValidateSignedAuthTokenRequest, []}

      change set_attribute(:auth_type, :generated_certificate)
      change set_attribute(:status, :authenticating_epuap)
      change set_attribute(:organization_id, tenant())

      change after_action(fn changeset, credential, _context ->
               signed_xml = Ash.Changeset.get_argument(changeset, :signed_auth_token_request)

               with {:ok, _job} <-
                      CertificateEnrollmentWorker.enqueue(signed_xml, credential.organization_id),
                    do: {:ok, credential}
             end)
    end
  end

  policies do
    bypass AshObanInteraction do
      authorize_if always()
    end

    # admin: what the KSeF connection screen does (connect, show the status, disconnect)
    bypass [
      OrganizationAdmin,
      action([
        :authenticate_with_token,
        :authenticate_with_uploaded_certificate,
        :enroll_ksef_certificate,
        :get,
        :internal,
        :destroy
      ])
    ] do
      authorize_if always()
    end

    # ksef_session: manage the credential of the organization the actor is bound to
    bypass [
      {SystemActorRole, roles: [:ksef_session]},
      action([
        :destroy,
        :prepare_enrollment,
        :wait_for_certificate,
        :complete_certificate_enrollment,
        :mark_working,
        :refresh_certificate,
        :supersede_certificate,
        :recover_certificate_refresh,
        :backfill_expiration_metadata,
        :delete_failed,
        :get,
        :internal
      ])
    ] do
      authorize_if expr(organization_id == ^actor(:org_id))
    end

    # cross_tenant_reader: enumerate org ids and read their connection statuses without secrets
    bypass {SystemActorRole, roles: [:cross_tenant_reader]} do
      authorize_if action([:all_organization_ids, :connection_statuses])
    end

    # All other human access remains implicitly denied, including credential reads.
    # The action itself answers only for the actor's own organization.
    policy action(:connection_status) do
      authorize_if {AtLeastRole, role: :invoicing}
      authorize_if {ActorRole, role: :sales_invoicing}

      authorize_if {SystemActorRole,
                    roles: [
                      :sales_invoice_processor,
                      :welcome_mailer,
                      :analysis_mailer,
                      :chatgpt_plugin_mailer
                    ]}
    end
  end

  pub_sub do
    module FirmowidWeb.Core.Endpoint
    prefix "credential"

    # Each create and transition publishes to the state the credential enters.
    publish_all :create, [:status, :organization_id]
    publish_all :update, [:status, :organization_id], except: [:backfill_expiration_metadata]
    publish :delete_failed, ["failed", :organization_id]
  end

  changes do
    change {SetCredentialExpiration, []}, only_when_valid?: true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :status, :atom,
      constraints: [
        one_of: [
          :authenticating_epuap,
          :preparing_enrollment,
          :wait_for_certificate,
          :authenticating,
          :refreshing,
          :working
        ]
      ],
      default: :authenticating,
      allow_nil?: false,
      public?: false

    attribute :auth_type, :atom do
      constraints one_of: [:token, :certificate, :generated_certificate]
      allow_nil? false
      public? true
    end

    attribute :credentials, Firmowid.Ksef.EncryptedBinaryType do
      allow_nil? true
      sensitive? true
      public? false
    end

    # Persisted rather than calculated: the AshOban rollover trigger filters it in Postgres.
    attribute :expires_on, :date do
      allow_nil? true
      public? true
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
      attribute_writable? true
    end
  end

  identities do
    identity :unique_organization, [:organization_id]
  end
end
