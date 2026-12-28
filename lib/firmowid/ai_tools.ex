defmodule Firmowid.AiTools do
  @moduledoc """
  Keeps the MCP server, the in-app assistant and the public API (`/api/v1`) on the same tools:
  all three read their AshAi tools from here, and each difference between them is listed with
  its reason. Ash policies authorize every call, so a policy also hides the tools of features
  the organization's plan does not include, and AshAi hides tools the actor's role can never
  use.
  """

  @shared [
    :list_sessions,
    :get_current_session,
    :stop_current_session,
    :start_session,
    :edit_session,
    :add_sessions,
    :mark_workplace,
    :get_team_presence,
    :list_leave_requests,
    :create_leave_request,
    :update_profile,
    :get_shared_birthday,
    :get_company_brief,
    :list_projects,
    :list_sales_invoices,
    :list_cost_invoices,
    :list_payables,
    :get_sales_invoice,
    :get_cost_invoice,
    :preview_sales_invoice,
    :preview_sales_invoice_correction,
    :get_next_sales_invoice_number,
    :list_pro_formas,
    :get_pro_forma,
    :preview_pro_forma,
    :create_invoice_draft_from_pro_forma,
    :list_expected_invoices,
    :create_sales_invoice_draft,
    :update_sales_invoice_draft,
    :update_sales_invoice_internal_note,
    :update_cost_invoice_internal_note,
    :list_unread_cost_invoice_files,
    :read_cost_invoice_file_again,
    :suggest_sales_invoice_transactions,
    :calculate_late_payment_interest,
    :suggest_cost_invoice_transactions,
    :list_payment_proposals,
    :list_counterparties,
    :link_sales_invoice_counterparty,
    :connect_sales_invoice_transactions,
    :connect_cost_invoice_transactions,
    :disconnect_sales_invoice_transactions,
    :disconnect_cost_invoice_transactions,
    :list_transactions,
    :update_transaction_internal_note,
    :suggest_transaction_invoices,
    :list_missing_invoices,
    :restore_transaction_for_matching,
    :list_expected_transactions,
    :connect_expected_transaction_transactions,
    :disconnect_expected_transaction_transactions,
    :list_monthly_salaries,
    :suggest_transaction_salaries,
    :connect_transaction_salary,
    :disconnect_transaction_salary,
    :get_ksef_connection_status,
    :get_ksef_outage_status,
    :prepare_transfers,
    :list_analysis_entries,
    :list_analysis_tags,
    :set_analysis_entry_category,
    :set_analysis_entry_project_tags,
    :list_tax_years,
    :suggest_tax_settings,
    :forecast_taxes,
    :list_tax_payments
  ]

  # ChatGPT hands over a file shared in a conversation by its address; the assistant's chat keeps an
  # attached file itself (add_cost_invoice_from_attachment), and the API takes no files.
  # An outside AI client reports problems with Firmowid's tools through send_feedback, since the
  # team cannot see its conversation; the assistant's conversations are stored in Firmowid, and an
  # API integration's developer reports problems themselves.
  @mcp_only [:add_cost_invoice_from_file, :send_feedback]

  # What only a person in a conversation asks for, so the API stays without it. The assistant asks on its
  # approval card; an AI client on MCP may be set not to ask, which is acceptable here: nothing leaves the
  # company and nothing is lost.
  # Transfers and invoices that need no match, such as costs paid outside the connected bank accounts, and
  # pairs that do not belong together: only the user knows of them, and each can be undone.
  # Business trips: only a person can tell which trip a transfer pays, and the answers name who travelled.
  # Fresh transfers: a program would ask for them on a schedule and use up the few synchronizations a day
  # the bank allows.
  @assistant_and_mcp [
    :list_inbox_overdue_costs,
    :skip_overdue_costs,
    :restore_skipped_costs,
    :skip_cost_invoice,
    :restore_cost_invoice,
    :skip_sales_invoice,
    :restore_sales_invoice,
    :skip_transaction_for_matching,
    :refuse_payment_match,
    :restore_payment_match,
    :suggest_transaction_delegations,
    :connect_transaction_delegation,
    :disconnect_transaction_delegation,
    # The amounts of taxes and ZUS an accountant sent, told in a conversation for the same reason: the
    # edit moves no money, keeps what Firmowid had calculated and can be undone.
    :update_expected_transaction,
    :restore_expected_transaction,
    :sync_bank_accounts,
    :get_bank_sync_status
  ]

  # The confirmation widget reports the KSeF outcome on MCP; the assistant's invoice card shows it
  # to the user, and the assistant reads it with wait_for_ksef_submissions when asked.
  # wait_for_cost_invoice_files tells the assistant what an attached file became.
  # The assistant shows the rest on its approval card before they run; MCP and the API have no such card,
  # so they stay without these:
  # - what cannot be taken back: deletions, the decision on a leave request, turning off a client link
  #   and a new analysis category;
  # - what reaches people outside the company or decides who has access to it: client links and the
  #   payment reminder, which carries one, e-mails, the invoice of a Stripe payment, invitations, roles
  #   and membership;
  # - what can be changed back, but later invoices, forecasts or the analysis are made from it, so a
  #   person sees it before it is saved: expected transactions and invoices, drafts made from a copy or
  #   a forecast, counterparties, projects, tax settings and categories.
  # The team writes take their ids from list_members and list_organization_invites, script-only too.
  @assistant_only [
    :wait_for_ksef_submissions,
    :wait_for_cost_invoice_files,
    :create_expected_transaction,
    :delete_expected_transaction,
    :create_expected_invoice,
    :update_expected_invoice,
    :skip_expected_invoice,
    :delete_expected_invoice,
    :create_invoice_draft_from_expected_invoice,
    :delete_cost_invoice,
    :add_cost_invoice_from_attachment,
    :delete_sales_invoice_draft,
    :copy_sales_invoice_to_draft,
    :create_sales_invoice_client_link,
    :revoke_sales_invoice_client_link,
    :create_sales_invoice_payment_reminder,
    :send_sales_invoice_email,
    :send_sales_invoice_payment_reminder,
    # Reads the public registers, whose daily limits all organizations share.
    :look_up_company,
    :create_counterparty,
    :edit_counterparty,
    :archive_counterparty,
    :unarchive_counterparty,
    :create_counterparty_third_party,
    :edit_counterparty_third_party,
    :delete_counterparty_third_party,
    :create_organization_invite,
    :delete_organization_invite,
    :change_member_role,
    :archive_member,
    :restore_member,
    # Their ids come from list_team_leave_requests and list_stripe_payments, script-only as well.
    :accept_leave_request,
    :decline_leave_request,
    :request_stripe_invoice,
    :create_project,
    :edit_project,
    :add_project_members,
    :remove_project_members,
    :archive_project,
    :unarchive_project,
    :create_tax_year,
    :update_tax_year,
    :confirm_counterparty_categories,
    :forget_counterparty_categories,
    :create_analysis_tag,
    :rename_analysis_tag,
    :set_analysis_tag_overhead
  ]

  # Only the assistant's scripts read these (`Firmowid.Assistant.Operations`). They describe the
  # whole company to the person asking about it; an outside client and the API get what they need
  # from the shared tools, and adding one here changes neither.
  # Bank and transactions: accounts, consents, full transaction and expectation records.
  @script_only [
    :list_bank_accounts,
    :list_requisitions,
    :list_transaction_records,
    :list_expected_transaction_records,
    # Analysis, files and exchange rates: stored classifier and
    # counterparty categories, uploaded files and cached rates by date.
    # The months give a script the figures and the closed months of the analysis screen, so what the
    # assistant says and draws agrees with it.
    :list_analysis_months,
    :list_counterparty_categories,
    :list_entry_categories,
    :list_entity_tags,
    :list_events,
    :list_files,
    :list_processing_files,
    :list_exchange_rates,
    # Invoices, KSeF, Stripe and counterparties: full invoice records and their parts by invoice id.
    :list_sales_invoice_records,
    :list_sales_invoice_items,
    :list_sales_invoice_third_parties,
    :list_sales_invoice_settlement_entries,
    :list_sales_invoice_email_deliveries,
    :list_sales_invoice_ksef_submissions,
    :list_cost_invoice_records,
    :list_counterparty_records,
    :list_counterparty_third_parties,
    :list_skipped_ksef_sales_invoices,
    :list_ksef_invoice_digests,
    :get_ksef_offline_certificate,
    :get_stripe_connection,
    :list_stripe_payments,
    :list_stripe_refunds,
    # Team, time, payroll, delegations, company settings and billing: who works here with what
    # role and status, team-wide sessions, leave, hours records, workplaces and projects,
    # salaries, contracts, payroll inputs and tax declarations, delegations with expenses,
    # the company's data and switches, API keys, connected AI clients, support accesses and
    # the plan with its frozen monthly usage snapshots.
    :list_members,
    :list_organization_invites,
    :get_organization,
    :list_api_keys,
    :list_oauth_consents,
    :list_team_sessions,
    :list_hours_records,
    :list_team_leave_requests,
    :list_workplaces,
    :list_company_projects,
    :list_salaries,
    :list_employment_contracts,
    :list_payroll_inputs,
    :list_tax_declarations,
    :list_delegations,
    :list_delegation_expenses,
    :list_billing_snapshots,
    :get_plan_usage
  ]

  # The previews open a card in the conversation instead of answering. The rest are superseded in
  # scripts by their richer *_records siblings, which name the fields they return: get_sales_invoice
  # returns every public one, also a private buyer's PESEL. get_cost_invoice and get_pro_forma take an
  # id, and scripts call only lists.
  @not_in_scripts [
    :preview_sales_invoice,
    :preview_sales_invoice_correction,
    :preview_pro_forma,
    :get_sales_invoice,
    :get_cost_invoice,
    :get_pro_forma,
    :list_transactions,
    :list_expected_transactions,
    :list_sales_invoices,
    :list_cost_invoices,
    :list_counterparties
  ]

  # Another system's order is issued over the API without anyone confirming it, so a store can
  # invoice its orders; MCP issues an invoice only after the user confirms it in its widget. The same
  # holds for a pro forma.
  # A store with its own Stripe checkout asks what became of its own payment; the people using MCP
  # or the assistant see their Stripe payments in the app instead.
  @api_only [:issue_sales_invoice_from_api, :issue_pro_forma, :get_stripe_payment]

  # These act on the signed-in person's own time, workplace, leave and profile, or read the team
  # or the inbox of the person's company. A company API key belongs to no person, so it is not
  # given them.
  @personal [
    :list_sessions,
    :get_current_session,
    :stop_current_session,
    :start_session,
    :edit_session,
    :add_sessions,
    :mark_workplace,
    :get_team_presence,
    :list_leave_requests,
    :create_leave_request,
    :update_profile,
    :get_shared_birthday,
    :get_company_brief
  ]

  # They read each person's salary rate, or need it to run. Whether a company key may do that is not
  # decided, so it is refused them, also with the admin role. Paid salaries are still among the
  # transfers its role lets it list.
  @salaries [:list_monthly_salaries, :suggest_transaction_salaries, :connect_transaction_salary]

  @doc "Returns the tools exposed by the MCP server."
  @spec mcp() :: [atom()]
  def mcp, do: @shared ++ @assistant_and_mcp ++ @mcp_only

  @doc "Returns the tools exposed to the in-app assistant."
  @spec assistant() :: [atom()]
  def assistant, do: @shared ++ @assistant_and_mcp ++ @assistant_only

  @doc "Returns the tools the in-app assistant's scripts may call; they run only the read-only ones."
  @spec script() :: [atom()]
  def script, do: (@shared -- @not_in_scripts) ++ @script_only

  @doc "Returns the tools exposed by the public API, one endpoint each."
  @spec api() :: [atom()]
  def api, do: @shared ++ @api_only

  @doc "Returns the public API tools a company key may call: those that neither act as a person nor read salary rates."
  @spec company_api() :: [atom()]
  def company_api, do: (api() -- @personal) -- @salaries
end
