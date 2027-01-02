defmodule Firmowid.Core do
  @moduledoc """
  Core domain — accounts, organizations and their members.

  Owns the User, Member, Organization, OrganizationInvite, Token, UserIdentity,
  OAuth, ApiKey, ServiceAccount, RegisteredCompany, SupportAccess, SupportRequest, McpFeedback
  and TermsDecision resources.
  Authentication flows (password, provider accounts, confirmation, password reset) are
  handled by `ash_authentication` on the User resource.

  ## Lock order

  Every path that writes in a company, ends, grants or uses a connection, or that
  changes memberships or invitations, takes the locks it needs in this order, several
  of a kind by id:

  1. the company's row;
  2. members (the person's memberships in companies);
  3. the person's connections;
  4. the person's account row;
  5. the person's grants, then the app;
  6. the company's invitations.

  A transaction in a company names the company as its tenant. Every Ash transaction
  with a tenant, and every update of a company, starts by holding the company's row
  `FOR KEY SHARE` (`Firmowid.Repo.reference_organization/1`); a transaction opened
  another way takes that hold itself (`Checks.RequireTransactionTenant` reports those
  that may not). The hold lets the transaction update the company's row (`UPDATE`,
  `FOR NO KEY UPDATE`), but it never locks the row `FOR UPDATE`: two transactions
  raising their holds that way deadlock. Deleting a company locks its row
  `FOR UPDATE` before anything else, so a write in the company either ends before the
  deletion goes on or waits, holding nothing, until the deletion ends and then finds
  the company gone. A waiting deletion does not hold back new holds: it goes on once
  no write in the company runs.

  The OAuth server's approval holds the company chosen on the consent screen, locks
  the connection, then `:grant` locks the person
  (`Firmowid.Core.Changes.RequireActiveOauthUser`). Issuing a code and exchanging a
  grant hold the grant's company, lock the person and then their grants; they never
  lock a member or a connection. Disconnecting an app and changing or resetting a
  password lock the connections, then the person. Leaving a company archives the
  member before it ends the connections and deletes the company's pending
  invitations. Joining a company locks the person's membership in it, if any, then
  the person, writes the membership and consumes the invitation last. Creating a
  company joins its owner after it inserts the company's row, whose foreign key
  already holds the owner's account `FOR KEY SHARE`; joining therefore locks the
  account `FOR NO KEY UPDATE`, which lets that through and still queues behind
  another join of the account, its deletion and the OAuth paths. Deleting a company
  locks its row, then its members, ends its connections, locking no person, and
  deletes its invitations with it. Deleting an account locks the rows of the
  companies it owns, then its members and those of every company it owns in one
  statement, then its connections and those in the companies it owns in another,
  then ends its connections, deletes the companies it owns and deletes its row last;
  the invitations of those companies, and those the account issued or consumed, go
  with them. Its memberships in other companies are detached without holding those
  companies: the detachment writes only the membership, which references no company
  anew. A plan change locks the company's members, then updates its row
  (`FOR NO KEY UPDATE`), and switches members off one by one in id order. E-mailing an
  invoice on request locks only the company's row, the same way, so that requests at
  once count each other.

  The order holds per person, not across people: deleting an owner's account takes
  other people's grants after the owner's row and after the row of a company it
  deleted earlier, and a switch-off locks one member, their connections and account
  before the next member. That closes no cycle. Such a path locks the members and
  connections of everyone it reaches before their account and grants, each kind in
  one statement or in id order, so a path that also locks members or connections
  queues on them first. The paths that lock neither (issuing a code, exchanging a
  grant) hold only their company, their person's account and grants, and wait only
  for those grants and for the company's deletion.

  Numbering a sales invoice takes the company's issuance lock (an advisory one, see
  `Firmowid.Invoicing.Changes.LockIssuance`) right after the hold on the company's row,
  before it locks the invoice or references any other row. Adding a bank account takes
  another advisory lock of the company (`Firmowid.Finances.Changes.DefaultFirstInCurrency`)
  before it writes the account; accepting a bank connection holds its row by then.

  What deleting a company removes besides these rows
  (`Firmowid.Core.OrganizationCleanup.remove_dependents/1` and the cascade:
  invoices, payments and the like) needs no place in the list: every write in the
  company holds the company's row first.

  The token and code expungers take no place in it: they delete only rows they can
  lock at once and skip those another transaction holds locked, so they never wait.
  """
  use Ash.Domain, extensions: [AshPhoenix, AshAi]

  alias Firmowid.Analysis.TagDefinition
  alias Firmowid.Billing.Snapshot
  alias Firmowid.Core.ApiKey
  alias Firmowid.Core.CompanyBrief
  alias Firmowid.Core.McpFeedback
  alias Firmowid.Core.Member
  alias Firmowid.Core.OauthAuthorizationCode
  alias Firmowid.Core.OauthClient
  alias Firmowid.Core.OauthConsent
  alias Firmowid.Core.OauthConsent.Disconnection
  alias Firmowid.Core.OauthRefreshToken
  alias Firmowid.Core.Organization
  alias Firmowid.Core.OrganizationCleanup
  alias Firmowid.Core.OrganizationExternalCleanup
  alias Firmowid.Core.OrganizationInvite
  alias Firmowid.Core.RegisteredCompany
  alias Firmowid.Core.SupportAccess
  alias Firmowid.Core.SupportRequest
  alias Firmowid.Core.Terms
  alias Firmowid.Core.TermsDecision
  alias Firmowid.Core.User
  alias Firmowid.Invoicing.KsefInvoiceDigest
  alias Firmowid.Invoicing.KsefInvoiceDigestItem
  alias Firmowid.Invoicing.SalesInvoiceEmailDelivery
  alias Firmowid.Invoicing.SalesInvoiceKsefSubmission
  alias Firmowid.Payroll.UserEmploymentContract
  alias Firmowid.Payroll.UserSalary
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Timetracker.LeaveRequest
  alias Firmowid.Timetracker.Project
  alias Firmowid.Timetracker.Session

  require Ash.Query

  @impersonator_claim "impersonator_id"

  # Reads the OAuth grant tables and client rows as the flows that maintain them
  # do; callers narrow every query to the person's own consents first.
  @internal_context %{private: %{ash_authentication?: true}}

  tools do
    tool :update_profile, User, :update_current_profile,
      load: [:member],
      annotations: [
        title: "Update profile",
        read_only_hint: false,
        destructive_hint: true,
        open_world_hint: false
      ],
      description:
        "Update the authenticated user's own profile: name, phone, Slack URL, bank account number, birthday " <>
          "and its visibility, residence and correspondence addresses. Pass only the fields to change."

    tool :get_shared_birthday, User, :get_shared_birthday,
      annotations: [
        title: "Get shared birthday",
        read_only_hint: true,
        destructive_hint: false,
        open_world_hint: false
      ],
      description: "Returns the authenticated user's shared birthday (nil if not shared)"

    tool :list_members, Member, :list_management do
      annotations title: "List company members",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the company's memberships with each person's role in the organization, archive and plan " <>
                    "suspension state, contact details and tax profile assumptions. Role is one of employee, " <>
                    "sales_invoicing (invoice issuing only, ranking as an employee), invoicing, accountant or admin. " <>
                    "archived_at is the day the membership ended: the person no longer works in this company but their " <>
                    "records stay, and user_id nil means their account was deleted and detached, so nobody can sign " <>
                    "in as them. suspended_by_plan_at is set when a plan limit switched the member off; a higher plan " <>
                    "restores them. display_name falls back to the account email when name is blank, and user email " <>
                    "and user_id join to the person's account. Only an admin sees everyone's membership; other roles " <>
                    "see only their own."

      select [
        :id,
        :role,
        :archived_at,
        :suspended_by_plan_at,
        :name,
        :phone,
        :slack_url,
        :bank_account_number,
        :tax_profile,
        :avatar_blob_id,
        :user_id,
        :organization_id,
        :inserted_at,
        :updated_at
      ]

      load [:display_name, user: [:email]]
      load_strict? true
    end

    tool :list_organization_invites, OrganizationInvite, :read do
      annotations title: "List organization invites",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List invitations to join the company with the role each invite grants and whether it was used. " <>
                    "An invite with consumed_at set was accepted and that person joined, with consumed_by_id naming " <>
                    "their account; an unconsumed invite whose expires_at has passed expired unused, and one still " <>
                    "before expires_at can still be redeemed. issued_by_id names the account that created it. The " <>
                    "invite code itself is never returned. Only admins can read invites."

      select [
        :id,
        :role,
        :expires_at,
        :consumed_at,
        :issued_by_id,
        :consumed_by_id,
        :inserted_at,
        :updated_at
      ]
    end

    tool :create_organization_invite, OrganizationInvite, :create do
      annotations title: "Invite a person to the company",
                  read_only_hint: false,
                  destructive_hint: false,
                  open_world_hint: false

      description "Create an invitation to join the company with the given role: employee, sales_invoicing, " <>
                    "invoicing, accountant or admin. It works once and expires after a week. The result never " <>
                    "contains the invite code or link: the app shows both to the user under your answer, and the " <>
                    "user passes them on, as no email is sent. Only an admin can invite."

      select [:id, :role, :expires_at]
    end

    tool :delete_organization_invite, OrganizationInvite, :destroy do
      annotations title: "Delete an invitation",
                  read_only_hint: false,
                  destructive_hint: true,
                  open_world_hint: false

      description "Delete an unused invitation for good, so its code stops working. Pass the id from " <>
                    "list_organization_invites. Only an admin can delete invitations."

      select [:id, :role, :expires_at]
    end

    tool :change_member_role, Member, :update_role do
      annotations title: "Change a person's role",
                  read_only_hint: false,
                  destructive_hint: true,
                  open_world_hint: false

      description "Set a person's role in the company: employee, sales_invoicing, invoicing, accountant or " <>
                    "admin. Pass the membership id from list_members. An admin cannot change their own role or " <>
                    "the company owner's."

      select [:id, :role]
    end

    tool :archive_member, Member, :archive do
      annotations title: "Archive a person",
                  read_only_hint: false,
                  destructive_hint: true,
                  open_world_hint: false

      description "Archive a person: they lose access to the company at once, their records stay, and every " <>
                    "unused invitation of the company is deleted. Pass the membership id from list_members. An " <>
                    "admin cannot archive themselves or the company owner. restore_member undoes it, except for " <>
                    "the deleted invitations."

      select [:id, :archived_at]
    end

    tool :restore_member, Member, :unarchive do
      annotations title: "Restore an archived person",
                  read_only_hint: false,
                  destructive_hint: false,
                  open_world_hint: false

      description "Restore an archived person, who regains access to the company with the role they had. Pass " <>
                    "the membership id from list_members. A membership without user_id cannot be restored, " <>
                    "because its account was deleted."

      select [:id, :role, :archived_at]
    end

    tool :get_organization, Organization, :current do
      annotations title: "Get company settings",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Read this company's own data and settings: registered name and display name, NIP and addresses, " <>
                    "legal form, VAT payer status and exemption, industry template, invoice email, cash accounting " <>
                    "memory, payment reminders, branding choice, billing plan and plan limit decision date. " <>
                    "is_vat_payer false means the company does not charge VAT, and vat_exemption_type and " <>
                    "vat_exemption_basis then say why, with the basis kept only for type other. nip_status, " <>
                    "nip_checked_at and nip_registers are what the public registers last said about the NIP, where " <>
                    "unconfirmed alone contradicts nothing. " <>
                    "is_cash_account is only the method the last domestic invoice used, offered as the starting " <>
                    "choice on the next one. hide_firmowid_branding is the company's choice but applies only on " <>
                    "plans that include unbranded invoices. payment_reminders_enabled controls the weekly reminders " <>
                    "about overdue invoices sent by email. ksef_invoice_emails_enabled is whether the company wants the " <>
                    "emails to its administrators about new cost invoices from KSeF; none are sent when it is false. " <>
                    "ksef_invoice_emails? is whether its plan or welcome period includes them; without it only one " <>
                    "last email goes out after the welcome period. invoice_number_example, individual_invoice_number_example and " <>
                    "stripe_invoice_number_example are sample numbers showing the format suggested for new invoices, nil " <>
                    "to continue the latest one's. plan_granted? true means a paid plan set by hand rather " <>
                    "than bought, plan_limit_decision_on is nil while usage fits the plan, and owner_id joins to " <>
                    "list_members by user_id. Every member can read these settings."

      select [
        :id,
        :name,
        :display_name,
        :nip,
        :address,
        :correspondence_address,
        :is_vat_payer,
        :legal_form,
        :industry,
        :onboarding_completed_at,
        :welcome_period_started_at,
        :avatar_blob_id,
        :billing_plan,
        :plan_limit_decision_on,
        :plan_limit_free_month_used_at,
        :hide_firmowid_branding,
        :payment_reminders_enabled,
        :ksef_invoice_emails_enabled,
        :invoice_email,
        :invoice_number_example,
        :separate_individual_numbering,
        :individual_invoice_number_example,
        :stripe_invoice_number_example,
        :vat_exemption_type,
        :vat_exemption_basis,
        :is_cash_account,
        :nip_status,
        :nip_checked_at,
        :nip_registers,
        :owner_id,
        :inserted_at,
        :updated_at
      ]

      load [
        :terms_accepted?,
        :welcome_period_ends_at,
        :in_welcome_period?,
        :ksef_invoice_emails?,
        :plan_granted?
      ]
    end

    tool :get_company_brief, CompanyBrief, :get do
      annotations title: "Get what is new and waiting",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Answer what is new in the company and what needs the user: the matters waiting in the company's inbox " <>
                    "(/skrzynka), the cost invoices and transfers that reached Firmowid since a day, and when the bank " <>
                    "and KSeF were last fetched. Call it once for a morning or regular review instead of combining " <>
                    "lists. Start with what waits, name the most urgent and give the count of the rest, and always " <>
                    "say how fresh the data is. An administrator also gets the team's, settings' and connections' " <>
                    "matters. What the company put aside in the inbox is left out, and so are the user's own matters, " <>
                    "such as a contract to sign, which wait in the inbox under \"Ty\". For more than the few records " <>
                    "named here use list_cost_invoices, with inserted_from for the new ones, or list_transactions, " <>
                    "which filters by booking date only. Changes nothing. Requires an accountant or administrator."
    end

    tool :list_api_keys, ApiKey, :list do
      annotations title: "List API keys",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the API keys of this company that the caller may see, with each key's name, expiry, owner " <>
                    "and kind. A personal key has user_id set and acts as that person with their role at request " <>
                    "time; a company key has service_account_id set instead and acts as the company account with " <>
                    "the role in service_account.role, independent of any person. expires_at nil means the key " <>
                    "works until revoked, and valid is false once expires_at has passed. last_used_at is when a " <>
                    "request last used the key, to within an hour. When it is nil, a key with usage_recorded_since " <>
                    "nil was never used, and a key with that date set has not been used since then, but may have " <>
                    "been before. The key secret itself is never returned. Members see only their own personal " <>
                    "keys; admins also see the company's keys."

      select [
        :id,
        :name,
        :expires_at,
        :last_used_at,
        :usage_recorded_since,
        :user_id,
        :service_account_id,
        :inserted_at,
        :updated_at
      ]

      load [:valid, service_account: [:role]]
      load_strict? true
    end

    tool :list_oauth_consents, OauthConsent, :list do
      annotations title: "List connected AI apps",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the signed-in person's connected AI and OAuth apps, with the scopes they granted and when. " <>
                    "Each row is one consent of this person to one client (client_id) and holds only while the " <>
                    "connection is connected: disconnecting the app, leaving the company or changing the password " <>
                    "removes it. Scope only ever widens. organization_id can be nil for consents granted before a " <>
                    "company was chosen on the consent screen, and consents in other companies of the same person " <>
                    "appear here too. Client names cannot be read through this operation."

      select [
        :id,
        :client_id,
        :scope,
        :granted_at,
        :user_id,
        :organization_id,
        :inserted_at,
        :updated_at
      ]
    end

    tool :send_feedback, McpFeedback, :send,
      annotations: [
        title: "Send feedback to Firmowid",
        read_only_hint: false,
        destructive_hint: false,
        open_world_hint: false
      ],
      description:
        "Tell the Firmowid team about a problem with Firmowid's tools so they can fix it: a tool that " <>
          "failed or returned something wrong, unclear or incomplete, a description that misled you, or " <>
          "something the user needed that no tool does. Also use it when the user asks to pass a remark " <>
          "about these tools to Firmowid. In a few sentences, say what you tried and what went wrong; " <>
          "leave out the company's data such as names, tax IDs, amounts, account numbers and invoice " <>
          "contents. Name the tool in tool when the report is about one. Nobody replies."
  end

  resources do
    resource Organization do
      define :get_organization, action: :read, get_by: [:id]
      define :get_current_organization, action: :current
      define :create_organization, action: :create
      define :update_organization, action: :update
      define :complete_organization_onboarding, action: :complete_onboarding
      define :update_basic_info, action: :update_basic_info
      define :update_organization_billing_plan, action: :update_billing_plan
      define :link_organization_stripe_customer, action: :link_stripe_customer

      define :follow_organization_stripe_subscription,
        action: :follow_stripe_subscription,
        args: [:stripe_subscription]

      define :update_organization_plan_limit_decision, action: :update_plan_limit_decision
      define :update_organization_avatar, action: :update_avatar

      define :update_organization_invoice_branding,
        action: :update_invoice_branding,
        args: [:hide_firmowid_branding]

      define :set_organization_payment_reminders,
        action: :set_payment_reminders,
        args: [:payment_reminders_enabled]

      define :set_organization_ksef_invoice_emails,
        action: :set_ksef_invoice_emails,
        args: [:ksef_invoice_emails_enabled]

      define :set_organization_invoice_numbering, action: :set_invoice_numbering

      define :record_organization_nip_check, action: :record_nip_check

      define :remember_cash_accounting,
        action: :remember_cash_accounting,
        args: [:is_cash_account]

      define :list_organizations, action: :list
    end

    resource User do
      define :register_with_password, action: :register_with_password
      define :get_user, action: :read, get_by: [:id]
      define :get_user_by_email, action: :read, get_by: [:email]
      define :list_users, action: :list
      define :list_customer_accounts, action: :list_customer_accounts
      define :get_org_user, action: :get_org_user
      define :change_email, action: :change_email
      define :email_registered?, action: :email_registered?, args: [:email]
      define :list_users_with_email, action: :with_email, args: [:email]
      define :update_current_profile, action: :update_current_profile
      define :get_shared_birthday, action: :get_shared_birthday
      define :leave_organization, action: :leave_organization, args: [:organization_id]
      define :disconnect_provider, action: :disconnect_provider, args: [:provider]
      define :change_password, action: :change_password
      define :set_user_locale, action: :set_locale, args: [:locale]

      define :set_user_guidance_emails,
        action: :set_guidance_emails,
        args: [:guidance_emails_enabled]

      define :set_user_news_emails, action: :set_news_emails, args: [:news_emails_enabled]

      define :record_user_sign_in, action: :record_sign_in
    end

    resource Member do
      define :update_member_role, action: :update_role
      define :update_member_profile, action: :update_profile
      define :update_member_tax_profile, action: :update_tax_profile
      define :update_member_avatar, action: :update_avatar
      define :archive_member, action: :archive
      define :unarchive_member, action: :unarchive
      define :get_member, action: :read, get_by: [:id]
      define :list_management_members, action: :list_management

      define :list_active_members_in_organizations,
        action: :active_in_organizations,
        args: [:organization_ids]

      define :list_members_of_accounts, action: :of_accounts, args: [:user_ids]
    end

    resource Firmowid.Core.Token

    resource Firmowid.Core.UserIdentity do
      define :read_user_identity_for_strategy,
        action: :read_for_user_and_strategy,
        args: [:user_id, :strategy]
    end

    resource OrganizationInvite do
      define :list_invites, action: :read
      define :create_invite, action: :create
      define :get_invite, action: :read, get_by: [:id]
      define :read_invite_by_code, action: :read_by_code
      define :consume_invite, action: :consume
      define :destroy_invite, action: :destroy
    end

    resource ApiKey do
      define :list_api_keys, action: :list
      define :create_api_key, action: :create
      define :create_company_api_key, action: :create_for_company
      define :record_api_key_use, action: :record_use
      define :revoke_api_key, action: :destroy
      define :sign_in_with_api_key, action: :sign_in, args: [:api_key], not_found_error?: false
    end

    resource Firmowid.Core.ServiceAccount do
      define :get_service_account, action: :read, get_by: [:id]
      define :destroy_service_account, action: :destroy
    end

    resource OauthClient

    resource OauthAuthorizationCode do
      define :get_oauth_authorization_code, action: :read, get_by: [:id]
    end

    resource OauthRefreshToken do
      define :get_oauth_refresh_token_by_hash, action: :read, get_by: [:token_hash]
    end

    resource OauthConsent

    resource SupportRequest do
      define :send_support_request, action: :send, args: [:message, :page, :browser, :attachments]
    end

    resource McpFeedback do
      define :send_mcp_feedback, action: :send, args: [:message]
      define :list_mcp_feedback, action: :read
    end

    resource RegisteredCompany do
      define :list_registered_companies, action: :by_nips, args: [:nips]
      define :register_company, action: :register
      define :look_up_company, action: :look_up, args: [:nip]
    end

    resource CompanyBrief do
      define :get_company_brief, action: :get
    end

    resource Firmowid.Core.InboxSnooze do
      define :get_inbox_snooze, action: :read, get_by: [:item_id]
      define :list_inbox_snoozes, action: :list
      define :snooze_inbox_item, action: :snooze, args: [:item_id, :days]
      define :restore_inbox_item, action: :restore
    end

    resource SupportAccess

    resource TermsDecision do
      define :list_terms_decisions, action: :read
      define :decide_terms, action: :decide, args: [:decision, :ip_address, :user_agent]
    end

    resource Firmowid.Core.OnboardingDraft do
      define :start_onboarding_draft, action: :create
      define :get_onboarding_draft, action: :by_token, args: [:token], not_found_error?: false
      define :get_onboarding_draft_by_id, action: :by_id, args: [:id], not_found_error?: false
      define :get_own_onboarding_draft, action: :own, not_found_error?: false
      define :rekey_onboarding_draft, action: :rekey, args: [:token]
      define :claim_onboarding_draft, action: :claim
      define :finalize_onboarding_draft, action: :finalize, args: [:draft_id, :user]
      define :update_onboarding_draft, action: :update
      define :request_onboarding_ksef_document, action: :ksef_request_document, args: [:draft]

      define :connect_onboarding_ksef_with_signed_document,
        action: :ksef_connect_signed_document,
        args: [:signed_auth_token_request]

      define :connect_onboarding_ksef_with_certificate,
        action: :ksef_connect_certificate,
        args: [:certificate, :private_key, {:optional, :private_key_password}]

      define :list_onboarding_banks, action: :bank_institutions, args: [:draft]

      define :start_onboarding_bank,
        action: :bank_start,
        args: [:draft, :institution_id, :max_transaction_days, :return_url]

      define :handle_onboarding_bank_return,
        action: :bank_handle_return,
        args: [:requisition_id, {:optional, :error}, {:optional, :details}]

      define :get_onboarding_draft_for_connection,
        action: :for_connection,
        args: [:id],
        not_found_error?: false

      define :get_connecting_onboarding_draft,
        action: :connecting_for_organization,
        args: [:organization_id],
        not_found_error?: false

      define :get_onboarding_draft_by_bank_requisition,
        action: :by_bank_requisition,
        args: [:requisition_id],
        not_found_error?: false

      define :record_onboarding_draft_ksef_challenge, action: :record_ksef_challenge
      define :record_onboarding_draft_ksef_result, action: :record_ksef_result, args: [:attempt]
      define :skip_onboarding_ksef, action: :skip_ksef
      define :restart_onboarding_ksef, action: :restart_ksef

      define :record_onboarding_draft_bank_start,
        action: :record_bank_start,
        args: [:requisition_id, :institution_id]

      define :record_onboarding_draft_bank_result,
        action: :record_bank_result,
        args: [:requisition_id]

      define :skip_onboarding_bank, action: :skip_bank
      define :restart_onboarding_bank, action: :restart_bank
      define :hand_over_onboarding_draft, action: :hand_over, args: [:organization_id]
      define :destroy_onboarding_draft, action: :destroy
      define :expunge_onboarding_drafts, action: :expunge
      define :read_onboarding_drafts, action: :read
      define :list_expired_onboarding_drafts, action: :expired
    end
  end

  authorization do
    authorize :by_default
  end

  @transaction_resources [
    User,
    Member,
    Organization,
    Session,
    Snapshot,
    KsefInvoiceDigestItem,
    KsefInvoiceDigest,
    UserSalary,
    UserEmploymentContract,
    LeaveRequest,
    SalesInvoiceEmailDelivery,
    SalesInvoiceKsefSubmission,
    Project,
    TagDefinition,
    OauthAuthorizationCode,
    OauthConsent,
    OauthRefreshToken
  ]

  @doc """
  Lists the user's active members, most recently updated first, with their
  organizations.

  Authorizing the read as the user would need the role it loads, so a system actor
  limited to this user's members reads them.
  """
  @spec list_active_members(User.t()) :: [Member.t()]
  def list_active_members(%User{id: id}) do
    actor = %SystemActor{org_id: nil, role: :actor_member_loader, user_id: id}

    Member.list_active!(id,
      actor: actor,
      load: [organization: [:terms_accepted?, :previous_terms_accepted?, :in_welcome_period?]]
    )
  end

  @doc """
  Lists the active members the user can work as: those of organizations with a
  billing plan (see the User `:access_block` calculation), or all for a superuser.
  """
  @spec list_usable_members(User.t()) :: [Member.t()]
  def list_usable_members(%User{} = user) do
    user
    |> list_active_members()
    |> Enum.filter(&usable_organization?(user, &1.organization))
  end

  @doc """
  Whether the user can work in the organization they are an active member of: it
  has a billing plan or the user is a superuser.
  """
  @spec usable_organization?(User.t(), Organization.t()) :: boolean()
  def usable_organization?(%User{} = user, %Organization{} = organization),
    do: user.system_role == :superuser or organization.billing_plan != :no_plan

  @doc """
  Whether the user's work in the organization is suspended until its owner accepts
  the current legal texts (see `Firmowid.Core.Terms.suspended?/1`); never for a
  superuser. The organizations of `list_active_members/1` come ready for it.
  """
  @spec terms_suspended?(User.t(), Organization.t()) :: boolean()
  def terms_suspended?(%User{} = user, %Organization{} = organization),
    do: user.system_role != :superuser and Terms.suspended?(organization)

  @typedoc """
  An AI app connected to the person's account: the consent it was granted, the
  app the consent names, the company chosen then, and the last time the app
  exchanged its refresh token for an access token.
  """
  @type connected_app :: %{
          consent: OauthConsent.t(),
          client: OauthClient.t() | nil,
          organization_name: String.t() | nil,
          last_active_at: DateTime.t() | nil
        }

  @doc """
  Lists the AI apps connected to the person's account in all their companies, one
  entry per consent.

  The consents are the person's own: the read is authorized as them. The app
  metadata and the last token exchange are read with the internal authentication
  context, limited to the clients and companies those consents name; a client
  whose metadata document stopped being used has no row and is reported as
  `nil`.
  """
  @spec list_connected_apps(User.t()) :: [connected_app()]
  def list_connected_apps(%User{} = user) do
    consents = OauthConsent.list!(%{user_id: user.id}, actor: user)
    clients = clients_by_id(consents)

    organization_names =
      Map.new(list_active_members(user), fn member ->
        organization = member.organization
        {member.organization_id, organization.display_name || organization.name}
      end)

    activity = last_activity(user, consents)

    consents
    |> Enum.map(
      &%{
        consent: &1,
        client: Map.get(clients, &1.client_id),
        organization_name: Map.get(organization_names, &1.organization_id),
        last_active_at: Map.get(activity, {&1.client_id, &1.organization_id})
      }
    )
    |> Enum.sort_by(fn app -> app.consent.granted_at end, {:desc, DateTime})
  end

  @doc """
  Disconnects one of the person's connected AI apps: its live grants for that
  company are revoked and the consent is removed, so the app loses access at
  once.

  The action authorizes the consent as the person's own. It sets no tenant: the
  connection may be in a company other than the one the caller has open.
  """
  @spec disconnect_connected_app(User.t(), OauthConsent.t()) :: :ok | {:error, term()}
  def disconnect_connected_app(%User{} = user, %OauthConsent{} = consent) do
    Ash.destroy(consent, action: :disconnect, actor: user)
  end

  @doc """
  Sets whether one of the person's connected AI apps may only read. It holds from the app's
  next call, also for the tokens it already has.

  Like `disconnect_connected_app/2`, it runs as the person and sets no tenant.
  """
  @spec set_connected_app_read_only(User.t(), OauthConsent.t(), boolean()) ::
          {:ok, OauthConsent.t()} | {:error, term()}
  def set_connected_app_read_only(%User{} = user, %OauthConsent{} = consent, read_only?) do
    OauthConsent.set_read_only(consent, %{read_only: read_only?}, actor: user)
  end

  @doc """
  The connection of an access token, by the token's `tenant` and `client_id` claims, when the
  person set it to read only, or `nil` when the app may write.

  A token without a tenant belongs to the consent without a company. It names its app by the
  URL of the client's metadata document or by the client's id, as the app wrote it: the token
  endpoint finds the client by an id in any letter case.
  """
  @spec read_only_connection(User.t(), Ash.UUID.t() | nil, String.t()) :: connected_app() | nil
  def read_only_connection(%User{} = user, organization_id, client_id) do
    client_id =
      case Ash.Type.cast_input(Ash.Type.UUIDv7, client_id) do
        {:ok, id} -> id
        _url -> client_id
      end

    user
    |> list_connected_apps()
    |> Enum.find(fn %{consent: consent, client: client} ->
      consent.read_only and consent.organization_id == organization_id and
        client_id in [consent.client_id, client && client.cimd_url]
    end)
  end

  @doc """
  Subscribes the calling process to the changes of an onboarding draft: it receives
  `{:onboarding_draft_changed, %{id: id, ksef_state: state, ksef_failure: failure, bank_state: state}}`
  whenever a KSeF or bank connection of the draft, or any of its answers, changes.
  """
  @spec subscribe_onboarding_draft(Ash.UUID.t()) :: :ok | {:error, term()}
  defdelegate subscribe_onboarding_draft(draft_id),
    to: Firmowid.Core.OnboardingDraft.Changes.Broadcast,
    as: :subscribe

  @doc """
  Joins the user to the organization with the role, restoring an archived
  membership there, as the system actor limited to that assignment.

  A name given here replaces the membership's stored one; without one the
  restored membership keeps the name it had.
  """
  @spec join_organization(binary(), binary(), atom(), String.t() | nil) ::
          {:ok, Member.t()} | {:error, term()}
  def join_organization(user_id, organization_id, role, name) do
    actor = %SystemActor{
      org_id: organization_id,
      role: :organization_join,
      user_id: user_id
    }

    # Restoring keeps the stored name unless a new one is given.
    upsert_fields =
      if name,
        do: [:role, :name, :archived_at, :suspended_by_plan_at],
        else: [:role, :archived_at, :suspended_by_plan_at]

    Member.join(
      %{user_id: user_id, role: role, name: name},
      actor: actor,
      tenant: organization_id,
      upsert_fields: upsert_fields
    )
  end

  @doc """
  Joins the user to the organization, raising on failure (see
  `join_organization/4`).
  """
  @spec join_organization!(binary(), binary(), atom(), String.t() | nil) :: Member.t()
  def join_organization!(user_id, organization_id, role, name) do
    case join_organization(user_id, organization_id, role, name) do
      {:ok, member} -> member
      {:error, error} -> raise error
    end
  end

  @doc """
  Deletes the tenant organization's unconsumed, unexpired invites.

  Archiving a member calls it: the member could hold any of their codes (one they
  issued, or one they saw in the invite list as an administrator), and redeeming
  one would restore their membership (see `join_organization/4`). An invite
  issued after the archival still restores them.
  """
  @spec revoke_pending_invites(keyword()) :: :ok | {:error, term()}
  def revoke_pending_invites(opts) do
    pending = Ash.Query.filter(OrganizationInvite, is_nil(consumed_at) and expires_at > now())

    # The destroy policy authorizes the deletion; the plan limit, which archives
    # members too, may delete invites without reading their codes.
    bulk_options = [authorize_query?: false, return_errors?: true, strategy: [:atomic]]

    case destroy_invite(pending, Keyword.put(opts, :bulk_options, bulk_options)) do
      %Ash.BulkResult{status: :success} -> :ok
      %Ash.BulkResult{errors: errors} -> {:error, Ash.Error.to_error_class(errors)}
    end
  end

  @doc """
  Marks a user loaded outside a session as one a superuser works as, so that the policies
  reading `impersonator_id/1` also refuse what a background job does in that session. The job
  knows that the session was a superuser's, not whose, so the claim holds `true`.
  """
  @spec mark_impersonated(User.t()) :: User.t()
  def mark_impersonated(%User{} = user),
    do: Ash.Resource.put_metadata(user, :token_claims, %{@impersonator_claim => true})

  @doc """
  Loads the member the user works as, whose organization is the tenant and which
  policies read the actor's role from.

  It is the user's usable member in `organization_id` (the organization selected
  in the session) or, when there is none, the most recently updated usable
  member (see `list_usable_members/1`). A user without one gets `nil`.
  """
  @spec load_member(User.t(), binary() | nil) :: User.t()
  def load_member(%User{} = user, organization_id \\ nil),
    do: select_member(user, list_usable_members(user), organization_id)

  @doc """
  Puts on the user the member from `members` (see `list_usable_members/1`) that
  `load_member/2` would load.
  """
  @spec select_member(User.t(), [Member.t()], binary() | nil) :: User.t()
  def select_member(%User{} = user, members, organization_id) do
    %{
      user
      | member: Enum.find(members, List.first(members), &(&1.organization_id == organization_id))
    }
  end

  @doc """
  Extra session token claims for a superuser signed in as another account.

  The token stores them, so the account loaded from that session carries them in
  its `:token_claims` metadata (see `impersonator_id/1`).
  """
  @spec impersonation_claims(User.t()) :: map()
  def impersonation_claims(%User{system_role: :superuser, id: id}), do: %{@impersonator_claim => id}

  @doc """
  The superuser signed in as the user, read from the claims of their session token
  (see `impersonation_claims/1`); `nil` in the user's own session.
  """
  @spec impersonator_id(User.t() | map()) :: binary() | true | nil
  def impersonator_id(%User{__metadata__: metadata}), do: impersonator_id(Map.get(metadata, :token_claims, %{}))

  def impersonator_id(claims) when is_map(claims), do: Map.get(claims, @impersonator_claim)

  @doc """
  Destroys a user inside a single explicit Ash transaction.

  For each organization the user owns, the data remote cleanup needs is captured
  after authorization and before the local transaction. Organization cleanup and
  the final user destroy share that transaction. Only once it commits does
  best-effort remote cleanup run; local failures roll back, destroy nothing
  remotely and are reported for manual follow-up.

  Only the account's holder deletes the organizations it owns this way. A superuser
  may delete a customer's account that owns none (see the User destroy policy).
  """
  @spec destroy_user(User.t(), Keyword.t()) :: :ok | {:error, term()}
  def destroy_user(%User{} = user, opts \\ []) do
    opts = ensure_actor(opts, user)
    owned = owned_organizations(user, opts)

    with :ok <- authorize_destroy(user, opts),
         :ok <-
           each_ok(owned, fn {organization, owner_opts} ->
             authorize_destroy(organization, owner_opts)
           end) do
      captured =
        Enum.map(owned, fn {organization, _opts} -> capture_remote_cleanup(organization) end)

      result =
        with :ok <- transact(fn -> destroy_user_in_transaction(user, opts) end) do
          Enum.each(captured, &OrganizationExternalCleanup.run/1)
        end

      Enum.each(owned, fn {organization, _opts} ->
        report_local_failure(result, organization, "owner_account_delete")
      end)

      result
    end
  end

  @doc """
  Destroys an organization, then cleans up its remote data on a best-effort basis.

  What the cleanup needs is captured after authorization, before the local
  transaction. Remote failures are reported but never undo the deletion. Local
  failures roll back database changes, destroy nothing remotely and are
  reported for manual follow-up.
  """
  @spec destroy_organization(Organization.t(), Keyword.t()) :: :ok | {:error, term()}
  def destroy_organization(%Organization{} = organization, opts \\ []) do
    with :ok <- authorize_destroy(organization, opts) do
      captured = capture_remote_cleanup(organization)

      result =
        with :ok <- transact(fn -> destroy_organization_in_transaction(organization, opts) end) do
          OrganizationExternalCleanup.run(captured)
        end

      report_local_failure(result, organization, "organization_delete")
      result
    end
  end

  defp report_local_failure({:error, reason}, %Organization{id: id}, step),
    do: OrganizationExternalCleanup.report_local_failure(id, step, reason)

  defp report_local_failure(_result, _organization, _step), do: :ok

  defp transact(fun) do
    # A deletion has no tenant: it locks the companies it deletes for update before
    # anything else, and a hold of their rows taken first would have to be raised to
    # that lock, which deadlocks two such deletions.
    # credo:disable-for-next-line Checks.RequireTransactionTenant
    case Ash.transact(@transaction_resources, fun) do
      {:ok, :ok} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  Runs user-destruction flow inside an existing transaction context.

  This function is public so transaction wrappers and integration tests can
  execute the same deletion logic when they already control transaction scope.
  Prefer `destroy_user/2` in regular application code.
  """
  @spec destroy_user_in_transaction(User.t(), Keyword.t()) :: :ok | {:error, term()}
  def destroy_user_in_transaction(%User{} = user, opts \\ []) do
    opts = ensure_actor(opts, user)

    cleanup_scope = account_cleanup_scope(user)

    # The companies it owns first, by id, then the memberships, the OAuth connections
    # and the account, in the order every path takes them (see the lock order above):
    # the memberships and connections in those companies too, each in one statement.
    # `User.destroy` ends the connections again and finds none.
    with :ok <- authorize_destroy(user, opts),
         {:ok, owned} <- lock_owned_organizations(user, opts),
         :ok <- OrganizationCleanup.lock_account_members(cleanup_scope),
         :ok <-
           Disconnection.lock_account(
             user.id,
             Enum.map(owned, fn {organization, _opts} -> organization.id end)
           ),
         :ok <- Disconnection.disconnect({:person, user.id}),
         :ok <-
           each_ok(owned, fn {organization, owner_opts} ->
             destroy_organization_in_transaction(organization, owner_opts)
           end),
         # The organizations the account owned are gone, so every membership left belongs
         # to an employer that keeps its records; the account leaves it detached.
         :ok <- OrganizationCleanup.detach_account_members(cleanup_scope) do
      User.destroy(user, opts)
    end
  end

  @doc """
  Runs organization-destruction flow inside an existing transaction context.

  It deletes dependent projects and tag definitions, clears organization
  assignment for users, ends the organization's OAuth connections, and then
  destroys the organization.
  Prefer `destroy_organization/2` in regular application code.
  """
  @spec destroy_organization_in_transaction(Organization.t(), Keyword.t()) ::
          :ok | {:error, term()}
  def destroy_organization_in_transaction(%Organization{} = organization, opts \\ []) do
    scope = organization_cleanup_scope(organization)

    with :ok <- authorize_destroy(organization, opts),
         {:ok, _locked} <- lock_organization(organization, opts),
         :ok <- OrganizationCleanup.lock_members(scope),
         :ok <- OrganizationCleanup.remove_dependents(scope),
         :ok <- OrganizationCleanup.detach_users(scope),
         :ok <- Disconnection.disconnect({:organization, organization.id}) do
      # The cascade deletes KSeF cost invoices, which a trigger otherwise protects; SET LOCAL ends with the transaction.
      Firmowid.Repo.query!("SET LOCAL firmowid.organization_purge = 'on'")
      Organization.destroy(organization, opts)
    end
  end

  # The companies the account owns, each with the options its deletion is authorized
  # with, locked by id. One another deletion removed meanwhile is left out.
  defp lock_owned_organizations(user, opts) do
    user
    |> owned_organizations(opts)
    |> Enum.sort_by(fn {organization, _opts} -> organization.id end)
    |> Enum.reduce_while({:ok, []}, fn {organization, owner_opts} = owned, {:ok, locked} ->
      case lock_organization(organization, owner_opts) do
        {:ok, nil} -> {:cont, {:ok, locked}}
        {:ok, _organization} -> {:cont, {:ok, locked ++ [owned]}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  # Every other write in the company holds its row against this lock from the start of
  # its transaction (`Firmowid.Repo.reference_organization/1`), so the deletion either
  # waits for that write or makes it wait before it has locked anything. A company
  # another deletion removed meanwhile leaves nothing to lock (`nil`).
  defp lock_organization(%Organization{id: id}, opts) do
    query = Organization |> Ash.Query.select([:id]) |> Ash.Query.lock(:for_update)

    get_organization(id, Keyword.merge(opts, query: query, not_found_error?: false))
  end

  # The app rows the consents name. A Client ID Metadata Document client whose
  # document stopped being used loses its row after 30 days, so a consent may
  # point at nothing.
  defp clients_by_id([]), do: %{}

  defp clients_by_id(consents) do
    consents
    |> Enum.map(& &1.client_id)
    |> Enum.uniq()
    |> then(&Ash.Query.filter(OauthClient, id in ^&1))
    |> Ash.read!(context: @internal_context)
    |> Map.new(&{&1.id, &1})
  end

  # A refresh-token row is written for the grant and for every rotation, and the
  # expunger removes rotated and revoked rows a day after they stop being usable,
  # so the newest row for an app and company is the last time it was active.
  defp last_activity(%User{}, []), do: %{}

  defp last_activity(%User{id: user_id}, consents) do
    client_ids = Enum.map(consents, & &1.client_id)

    OauthRefreshToken
    |> Ash.Query.filter(user_id == ^user_id and client_id in ^client_ids)
    |> Ash.read!(context: @internal_context)
    |> Enum.reduce(%{}, fn token, latest ->
      Map.update(
        latest,
        {token.client_id, token.organization_id},
        token.inserted_at,
        &later(&1, token.inserted_at)
      )
    end)
  end

  defp later(%DateTime{} = kept, %DateTime{} = candidate),
    do: if(DateTime.after?(candidate, kept), do: candidate, else: kept)

  defp each_ok(items, fun) do
    Enum.reduce_while(items, :ok, fn item, :ok ->
      case fun.(item) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp organization_cleanup_scope(%Organization{id: id}) do
    %Scope{actor: %SystemActor{org_id: id, role: :organization_cleanup}, tenant: id}
  end

  defp account_cleanup_scope(%User{id: id}) do
    %Scope{actor: %SystemActor{org_id: nil, user_id: id, role: :account_cleanup}}
  end

  defp authorize_destroy(record, opts) do
    actor = actor_from_opts(opts)

    case Ash.can({record, :destroy}, actor,
           scope: %Scope{actor: actor, tenant: organization_id_for(record)},
           return_forbidden_error?: true
         ) do
      {:ok, true} -> :ok
      {:ok, false, error} -> {:error, error}
      {:ok, false} -> {:error, :forbidden}
      {:error, error} -> {:error, error}
      _ -> {:error, :forbidden}
    end
  end

  defp organization_id_for(%Organization{id: id}), do: id
  defp organization_id_for(%User{}), do: nil

  @doc """
  Lists the organizations the user owns, which closing the account deletes.
  """
  @spec list_owned_organizations(User.t()) :: [Organization.t()]
  def list_owned_organizations(%User{} = user), do: Enum.map(owned_members(user), & &1.organization)

  # Each organization the user owns, with the options its deletion is authorized
  # with: the user acts as their member there. For another actor there is nothing to
  # delete: the User destroy policy refuses them an owner's account. It is checked again
  # in `User.destroy`, after ending the connections locked the account's row, so a
  # company created meanwhile stops the deletion instead of being deleted with it.
  defp owned_organizations(%User{id: id} = user, opts) do
    case actor_from_opts(opts) do
      %User{id: ^id} = actor ->
        opts = Keyword.delete(opts, :scope)

        for member <- owned_members(user),
            do: {member.organization, Keyword.put(opts, :actor, %{actor | member: member})}

      _other_actor ->
        []
    end
  end

  defp owned_members(%User{id: id} = user) do
    Enum.filter(list_active_members(user), &(&1.organization.owner_id == id))
  end

  defp capture_remote_cleanup(organization),
    do: OrganizationExternalCleanup.capture(organization.id, organization_cleanup_scope(organization))

  defp ensure_actor(opts, actor) do
    if Keyword.has_key?(opts, :scope) or Keyword.has_key?(opts, :actor) do
      opts
    else
      Keyword.put(opts, :actor, actor)
    end
  end

  defp actor_from_opts(opts) do
    case Keyword.get(opts, :scope) do
      %Scope{actor: actor} -> actor
      _ -> Keyword.get(opts, :actor)
    end
  end
end
