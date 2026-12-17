defmodule Firmowid.Core.OnboardingDraft.Integrations do
  @moduledoc """
  The KSeF and bank connections of `Firmowid.Core.OnboardingDraft`: the actions of steps 06 and 07
  of the sign-up flow, which run before the visitor's company exists, and the system actions that
  record their outcome and hand them over to the company (see the resource's documentation).
  """
  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Core.OnboardingDraft.Changes.OnlyCurrentKsefAttempt
  alias Firmowid.Core.OnboardingDraft.Token
  alias Firmowid.Finances.Institution
  alias Firmowid.Ksef.Validations.ValidateOnboardingSignedAuthTokenRequest
  alias Firmowid.Ksef.Validations.ValidateUploadedCertificate
  alias Firmowid.Ksef.Workers.OnboardingConnectionWorker

  actions do
    read :for_connection do
      description "Finds the draft a KSeF connection job works on, also after its company was founded."
      get? true
      argument :id, :uuid, allow_nil?: false
      filter expr(id == ^arg(:id))
    end

    read :by_bank_requisition do
      description "Finds the unexpired draft that sent its visitor to the bank with a requisition."
      get? true
      argument :requisition_id, :uuid, allow_nil?: false

      filter expr(
               bank_requisition_id == ^arg(:requisition_id) and is_nil(founded_organization_id) and
                 last_activity_at > ago(30, :day)
             )
    end

    read :expired do
      description "Lists the drafts that nobody has changed for 30 days."
      argument :token_hash, :binary, description: "Lists only the draft with this token hash."
      filter expr(last_activity_at <= ago(30, :day))

      prepare build(filter: expr(token_hash == ^arg(:token_hash))) do
        where present(:token_hash)
      end
    end

    update :ksef_connect_certificate do
      description """
      Starts connecting KSeF with the certificate and key a visitor uploaded. The files must pass
      the checks of a KSeF connection (see `ValidateUploadedCertificate`), then the draft keeps
      them encrypted and a job signs in to KSeF with them once. `ksef_state` is `:connecting`
      until KSeF answers.
      """

      require_atomic? false
      argument :certificate, :string, allow_nil?: false, sensitive?: true
      argument :private_key, :string, allow_nil?: false, sensitive?: true
      argument :private_key_password, :string, sensitive?: true

      validate present(:nip)
      validate ValidateUploadedCertificate

      change set_attribute(:ksef_state, :connecting)
      change set_attribute(:ksef_attempt, &Ash.UUID.generate/0)
      change set_attribute(:ksef_auth_type, :certificate)
      change set_attribute(:ksef_failure, nil)
      change set_attribute(:ksef_challenge, nil)
      change set_attribute(:last_activity_at, &DateTime.utc_now/0)

      change fn changeset, _context ->
               credentials =
                 Jason.encode!(%{
                   "certificate" => Ash.Changeset.get_argument(changeset, :certificate),
                   "private_key" => Ash.Changeset.get_argument(changeset, :private_key),
                   "private_key_password" => Ash.Changeset.get_argument(changeset, :private_key_password)
                 })

               Ash.Changeset.force_change_attribute(changeset, :ksef_credentials, credentials)
             end,
             only_when_valid?: true

      change after_action(fn _changeset, draft, _context ->
               with {:ok, _job} <- OnboardingConnectionWorker.enqueue_verification(draft),
                    do: {:ok, draft}
             end)
    end

    update :ksef_connect_signed_document do
      description """
      Starts connecting KSeF with the document a visitor signed with Profil Zaufany, the one
      `:ksef_request_document` returned. A job takes it through the KSeF authentication and
      certificate enrollment; `ksef_state` is `:connecting` until the certificate is issued.
      """

      require_atomic? false
      argument :signed_auth_token_request, :string, allow_nil?: false, sensitive?: true

      validate ValidateOnboardingSignedAuthTokenRequest

      change set_attribute(:ksef_state, :connecting)
      change set_attribute(:ksef_attempt, &Ash.UUID.generate/0)
      change set_attribute(:ksef_auth_type, :generated_certificate)
      change set_attribute(:ksef_failure, nil)
      change set_attribute(:last_activity_at, &DateTime.utc_now/0)

      change after_action(fn changeset, draft, _context ->
               signed_xml = Ash.Changeset.get_argument(changeset, :signed_auth_token_request)

               with {:ok, _job} <-
                      OnboardingConnectionWorker.enqueue_enrollment(draft, signed_xml),
                    do: {:ok, draft}
             end)
    end

    action :ksef_request_document, :string do
      description """
      Prepares the KSeF authentication request for the draft's NIP, which the visitor signs with
      Profil Zaufany, and answers its XML. The draft remembers the challenge it carries.
      """

      argument :draft, :struct,
        allow_nil?: false,
        constraints: [instance_of: OnboardingDraft]

      run Firmowid.Ksef.Actions.RequestOnboardingDocument
    end

    update :record_ksef do
      description "Records how the KSeF connection of the draft stands. Run by its connection job."
      require_atomic? false
      accept [:ksef_state, :ksef_failure, :ksef_auth_type, :ksef_credentials, :ksef_challenge]
    end

    update :record_ksef_result do
      description """
      Records how the KSeF connection of the draft ended. Run by its connection job. It is refused
      (`StaleRecord`) unless the draft is still `:connecting` the NIP the job read and waits for the
      attempt it names (the visitor skipped KSeF, gave the attempt up, started another or changed the
      NIP meanwhile), so a late result never overwrites what the visitor did.
      """

      require_atomic? false
      argument :attempt, :uuid
      accept [:ksef_state, :ksef_failure, :ksef_auth_type, :ksef_credentials, :ksef_challenge]
      change OnlyCurrentKsefAttempt

      change fn changeset, _context ->
        Ash.Changeset.filter(changeset, expr(nip == ^changeset.data.nip))
      end
    end

    action :bank_institutions, {:array, :struct} do
      description "Lists the banks a visitor can connect, with their logos, the way the settings do."
      constraints items: [instance_of: Institution]

      argument :draft, :struct,
        allow_nil?: false,
        constraints: [instance_of: OnboardingDraft]

      run Firmowid.Finances.Actions.ListOnboardingInstitutions
    end

    action :bank_start, :string do
      description """
      Creates the GoCardless requisition for the bank the visitor chose and answers the link to
      send them to. GoCardless brings the visitor back to `return_url`, with the requisition as `ref`
      or with an error, for `:bank_handle_return`.
      """

      argument :draft, :struct,
        allow_nil?: false,
        constraints: [instance_of: OnboardingDraft]

      argument :institution_id, :string, allow_nil?: false
      argument :max_transaction_days, :integer, allow_nil?: false
      argument :return_url, :string, allow_nil?: false

      run Firmowid.Finances.Actions.StartOnboardingRequisition
    end

    action :bank_handle_return, :map do
      description """
      Takes the visitor's return from the bank. The requisition names the draft, so it needs no
      cookie. Answers `nil` for a requisition no draft is waiting for (a repeated or late
      return), else `%{draft_id: id, bank_state: state}`: `:connected` once GoCardless has linked
      the accounts, `:failed` when the bank refused or the requisition is gone, and still
      `:connecting` while GoCardless is processing, which a second return checks again.
      """

      argument :requisition_id, :uuid, allow_nil?: false

      argument :error, :string, description: "The error code GoCardless sent the visitor back with."

      argument :details, :string, description: "The description GoCardless sent with the error code."

      run Firmowid.Finances.Actions.HandleOnboardingBankReturn
    end

    update :record_bank do
      description "Records how the bank connection of the draft stands. Run by the actions above."
      require_atomic? false
      accept [:bank_state, :bank_requisition_id]
    end

    update :hand_over do
      description """
      Keeps a draft whose KSeF connection is still running after its company was founded: the
      draft no longer opens by its token, and the connection job hands the connection to the
      company when KSeF answers.
      """

      require_atomic? false
      argument :organization_id, :uuid, allow_nil?: false

      change set_attribute(:founded_organization_id, arg(:organization_id))

      change fn changeset, _context ->
        # The visitor's cookie may start another draft: it must not meet this one's token.
        Ash.Changeset.force_change_attribute(changeset, :token_hash, Token.hash(Token.generate()))
      end
    end
  end

  policies do
    # The visitor holds the draft these actions take, which is the credential (see the resource).
    policy action([
             :ksef_connect_certificate,
             :ksef_connect_signed_document,
             :ksef_request_document,
             :bank_institutions,
             :bank_start
           ]) do
      authorize_if always()
    end

    # GoCardless sends the visitor back with the requisition as the only reference, and a mobile
    # bank app may open it in another browser: the requisition id, which only GoCardless and the
    # visitor's browser know, is the credential. The action reads and writes as the connection actor.
    policy action(:bank_handle_return) do
      authorize_if always()
    end

    policy action([
             :for_connection,
             :by_bank_requisition,
             :record_ksef,
             :record_ksef_result,
             :record_bank
           ]) do
      authorize_if {SystemActorRole, roles: [:onboarding_connection]}
    end

    policy action(:hand_over) do
      authorize_if {SystemActorRole, roles: [:onboarding_link]}
    end
  end
end
