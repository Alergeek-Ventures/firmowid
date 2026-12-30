defmodule Firmowid.Core.Member.FieldAccess do
  @moduledoc "Who reads a member's name, contact details, bank account and tax profile."
  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.OrganizationAdmin
  alias Firmowid.Checks.SystemActorRole

  # The system actors that read a member's personal fields for their job.
  @personal_field_readers [
    :actor_member_loader,
    :organization_cleanup,
    :ksef_digest,
    :billing_snapshotter,
    :leave_notifier,
    :delegation_notifier,
    :hours_record_change_notifier,
    :document_blob_processor,
    :employment_contract_notifier
  ]

  # The same, plus the team presence and the welcome email, which show names.
  @name_readers [:presence_reader, :tax_forecaster, :guidance_mailer | @personal_field_readers]

  # The name, avatar and profile details carry the readers they had on the account:
  # the person, an organization admin, a superuser and the system actors that read
  # accounts. Other member readers (e.g. analysis) see only the membership itself.
  field_policies do
    private_fields :include

    field_policy :tax_profile do
      authorize_if expr(user_id == ^actor(:id))
      authorize_if OrganizationAdmin
      authorize_if {SystemActorRole, roles: [:document_blob_processor]}
    end

    field_policy [
      :display_name,
      :avatar_blob_id,
      :phone,
      :slack_url,
      :birthday,
      :birthday_visibility,
      :correspondence_address,
      :residence_address,
      :shared_birthday
    ] do
      authorize_if expr(user_id == ^actor(:id))
      authorize_if OrganizationAdmin
      authorize_if actor_attribute_equals(:system_role, :superuser)

      authorize_if {SystemActorRole, roles: @personal_field_readers}
    end

    field_policy [:bank_account_number, :bank_account_imported_on] do
      authorize_if expr(user_id == ^actor(:id))
      authorize_if OrganizationAdmin
      authorize_if actor_attribute_equals(:system_role, :superuser)

      authorize_if {SystemActorRole, roles: [:payout_recognizer | @personal_field_readers]}
    end

    # Not `display_name`: it falls back to the email.
    field_policy :name do
      authorize_if expr(user_id == ^actor(:id))
      authorize_if OrganizationAdmin
      authorize_if actor_attribute_equals(:system_role, :superuser)
      # Detaching keeps the name, and copies the account's address into it when blank.
      authorize_if {SystemActorRole, roles: [:account_cleanup]}

      authorize_if {SystemActorRole, roles: @name_readers}
    end

    field_policy :* do
      authorize_if always()
    end
  end
end
