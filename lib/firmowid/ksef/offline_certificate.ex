defmodule Firmowid.Ksef.OfflineCertificate do
  @moduledoc """
  The organization's KSeF certificate of type Offline. Its key signs the issuer link
  (KOD II) printed on invoices issued in offline24 mode, before KSeF has received them.

  KSeF issues it only in a session authenticated with a certificate, so it exists only next
  to a certificate credential and is deleted with it. It is never revoked: the key goes with
  the row, and a revoked certificate would void KOD II on invoices already handed over.

  It has its own row rather than fields on `Firmowid.Ksef.Credential`, whose certificate
  rollover binds its jobs to the credential's `updated_at`.

  A row exists from the first request on: `requested_at` is set while KSeF issues a
  certificate, and `certificate` holds the issued one, kept while a renewal runs.

  Not multitenant: `request` sets `organization_id` from the tenant and the reads filter by it.
  """

  use Ash.Resource,
    domain: Firmowid.Ksef,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshOban]

  use Gettext, backend: Firmowid.Gettext

  alias AshOban.Checks.AshObanInteraction
  alias Firmowid.Checks.OrganizationAdmin
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.CredentialMetadata
  alias Firmowid.Ksef.Workers.CertificateEnrollmentWorker
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  postgres do
    table "ksef_offline_certificates"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
      reference :credential, on_delete: :delete
    end
  end

  # The key is for the KSeF session, which issues and renews the certificate, only.
  field_policies do
    private_fields :include

    field_policy :certificate do
      authorize_if {SystemActorRole, roles: [:ksef_session]}
      authorize_if AshObanInteraction
    end

    field_policy :* do
      authorize_if always()
    end
  end

  code_interface do
    define :read
    define :renewable
    define :request
    define :renew
    define :store, args: [:certificate]
    define :abandon_renewal
    define :abandon_request
    define :set_enabled, args: [:enabled]
    define :get, get?: true, not_found_error?: false
  end

  oban do
    triggers do
      trigger :renew do
        action :renew
        read_action :renewable

        # Only while the connection has not expired: an expired one would fail the renewal every day.
        where expr(
                is_nil(requested_at) and expires_on <= from_now(30, :day) and
                  (is_nil(credential.expires_on) or credential.expires_on >= today())
              )

        scheduler_cron "0 4 * * *"
        max_attempts 3
        queue :ksef_sessions

        worker_module_name Firmowid.Ksef.OfflineCertificate.Worker.Renew
        scheduler_module_name Firmowid.Ksef.OfflineCertificate.Scheduler.Renew
      end
    end
  end

  actions do
    defaults [:read]

    create :request do
      description "Start issuing the organization's KSeF Offline certificate, which offline24 invoices need."

      change set_attribute(:organization_id, tenant())
      change set_attribute(:requested_at, &DateTime.utc_now/0)

      # KSeF issues certificates only in a session authenticated with one.
      change fn changeset, context ->
        tenant = context.tenant
        scope = %Scope{actor: %SystemActor{org_id: tenant, role: :ksef_session}, tenant: tenant}

        case Credential.get_internal!(scope: scope, query: [select: [:id, :status, :auth_type]]) do
          # A rollover of the login certificate updates this very credential, so the row stays.
          %Credential{status: status, auth_type: auth_type} = credential
          when status in [:working, :refreshing] and
                 auth_type in [:certificate, :generated_certificate] ->
            Ash.Changeset.force_change_attribute(changeset, :credential_id, credential.id)

          _not_a_certificate_connection ->
            Ash.Changeset.add_error(changeset,
              field: :credential_id,
              message: gettext_noop("Offline mode needs a KSeF connection with a certificate.")
            )
        end
      end

      change after_action(fn _changeset, offline_certificate, _context ->
               with {:ok, _job} <-
                      CertificateEnrollmentWorker.enqueue_offline(offline_certificate),
                    do: {:ok, offline_certificate}
             end)
    end

    update :renew do
      description "AshOban trigger action — start issuing a new Offline certificate before the current one expires."
      require_atomic? false
      # Another request may have started since the caller read the certificate.
      change filter(expr(is_nil(requested_at)))
      change set_attribute(:requested_at, &DateTime.utc_now/0)

      change after_action(fn _changeset, offline_certificate, _context ->
               with {:ok, _job} <-
                      CertificateEnrollmentWorker.enqueue_offline(offline_certificate),
                    do: {:ok, offline_certificate}
             end)
    end

    # The certificate it renews is not revoked: KSeF checks revocation when a buyer scans KOD II,
    # so revoking would void the link on invoices already handed over. It expires within 30 days.
    update :store do
      description "Persist an issued Offline certificate, replacing the one it renews."
      primary? true
      require_atomic? false
      accept [:certificate]

      change set_attribute(:requested_at, nil)

      change fn changeset, _context ->
        %{"certificate" => pem} =
          changeset |> Ash.Changeset.get_attribute(:certificate) |> Jason.decode!()

        Ash.Changeset.force_change_attribute(
          changeset,
          :expires_on,
          CredentialMetadata.valid_until(pem)
        )
      end

      # Enrollment jobs may outlive their request: finish only the one still pending.
      change fn changeset, _context ->
        Ash.Changeset.filter(changeset, requested_at: changeset.data.requested_at)
      end
    end

    update :abandon_renewal do
      description "End a renewal that cannot finish; the current certificate stays in use."
      require_atomic? false
      change set_attribute(:requested_at, nil)

      # Enrollment jobs may outlive their request: finish only the one still pending.
      change fn changeset, _context ->
        Ash.Changeset.filter(changeset, requested_at: changeset.data.requested_at)
      end
    end

    destroy :abandon_request do
      description "Remove a first request KSeF could not fulfil, so offline mode stays off."
      require_atomic? false

      # Enrollment jobs may outlive their request: finish only the one still pending.
      change fn changeset, _context ->
        Ash.Changeset.filter(changeset, requested_at: changeset.data.requested_at)
      end
    end

    update :set_enabled do
      description "Turn offline24 mode on or off; the certificate is kept for turning it on again."
      accept [:enabled]
    end

    read :get do
      description "Fetch the current organization's Offline certificate state, without the key."
      get? true
      filter expr(organization_id == ^tenant())
    end

    read :renewable do
      description "List Offline certificates for automatic renewal before they expire."
      pagination keyset?: true
    end
  end

  policies do
    bypass AshObanInteraction do
      authorize_if always()
    end

    # admin: what the KSeF connection screen does (turn offline mode on and off, show its state)
    bypass [OrganizationAdmin, action([:request, :set_enabled, :get])] do
      authorize_if always()
    end

    # ksef_session: issue and renew the certificate of the organization the actor is bound to
    bypass [
      {SystemActorRole, roles: [:ksef_session]},
      action([:renew, :store, :abandon_renewal, :abandon_request, :get])
    ] do
      authorize_if expr(organization_id == ^actor(:org_id))
    end
  end

  # The connection screen shows the end of a request that ran in the background.
  pub_sub do
    module FirmowidWeb.Core.Endpoint
    prefix "offline_certificate"
    # The record holds the decrypted key; subscribers reload what they may see.
    transform fn notification -> notification.data.organization_id end

    publish :store, [:organization_id]
    publish :abandon_request, [:organization_id]
    publish :abandon_renewal, [:organization_id]
  end

  attributes do
    uuid_v7_primary_key :id

    # JSON in the format of `Credential.credentials`: PEM "certificate" and "private_key".
    attribute :certificate, Firmowid.Ksef.EncryptedBinaryType do
      allow_nil? true
      sensitive? true
      public? false
    end

    # Persisted rather than calculated: the AshOban renewal trigger filters it in Postgres.
    attribute :expires_on, :date do
      allow_nil? true
      public? true
    end

    attribute :requested_at, :utc_datetime_usec do
      allow_nil? true
      public? true
    end

    # The organization's choice to issue invoices in offline24 mode.
    attribute :enabled, :boolean do
      allow_nil? false
      default true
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

    belongs_to :credential, Credential do
      allow_nil? false
      attribute_writable? true
    end
  end

  identities do
    identity :unique_organization, [:organization_id]
  end
end
