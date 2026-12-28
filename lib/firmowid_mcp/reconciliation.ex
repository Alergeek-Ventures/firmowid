defmodule FirmowidMcp.Reconciliation do
  @moduledoc "Model guidance for matching bank transactions with invoices, salaries and business trips."

  alias FirmowidWeb.Settings.Utilities.Navigation, as: SettingsNavigation

  @doc "Returns the payment matching instructions advertised by the MCP server."
  @spec instructions() :: String.t()
  def instructions do
    """
    Bank transactions settle invoices, monthly salaries and business trips. Use list_transactions to find them, for
    example pending ones with an amount range or a counterparty in query. Firmowid already connects confident matches
    automatically after each bank synchronization, so pending items are the ones that still need a decision.
    When the user waits for a transfer that is not here yet, an administrator can start sync_bank_accounts and
    later check get_bank_sync_status. Banks are connected again only in the Firmowid web app, at
    #{FirmowidMcp.endpoint().url() <> SettingsNavigation.canonical_path(:bank_accounts)}.
    When an accountant or administrator wants to go through the payments, start with list_payment_proposals: it returns
    at once all the pairs of an invoice and a transfer the inbox asks to confirm, with what agrees. Show them, then wait:
    connect only the pairs the user names or confirms after seeing them, even when told before to connect everything that
    fits without asking. Say which pairs lack the invoice number in the title, and ask separately about one whose title
    points to something else, such as a salary, a tax or another invoice. When the user says that a transfer does not
    pay the invoice, remember it with refuse_payment_match, but not when they only put the decision off;
    restore_payment_match undoes it.
    To find a payment for one invoice, call suggest_sales_invoice_transactions or suggest_cost_invoice_transactions;
    to find what a transaction pays, call suggest_transaction_invoices, or suggest_transaction_salaries for an
    outgoing transfer to an employee, or suggest_transaction_delegations for the advance or settlement of a business
    trip. Suggestions are ranked candidates, not decisions: compare the counterparty, amount, dates and transfer
    title, and also consider transactions or invoices the suggestions do not list.
    list_monthly_salaries shows every salary of a month, paid or not, when the right one is missing from suggestions.
    When a result ends with a sentence about missing bank data, pass it on in the user's language with its link
    before saying that something it covers is unpaid or did not arrive. When it names currencies only, leave it out
    of answers about other currencies.
    When an accountant or administrator asks which invoices are missing, call list_missing_invoices instead of listing
    pending expenses: it leaves out taxes, payouts and other payments that never have an invoice.
    Skip a transfer that needs no invoice, such as a bank fee, with skip_transaction_for_matching only when the user
    names or confirms it. restore_transaction_for_matching undoes it, and a skipped transaction must be returned to
    pending with it before connecting it.
    Present the proposed matches and connect only the ones the user approves, with connect_sales_invoice_transactions,
    connect_cost_invoice_transactions, connect_transaction_salary or connect_transaction_delegation. Several
    transactions may pay one invoice and one transaction may pay several invoices. Expected transactions stand in for
    money the company expects, as listed by list_expected_transactions with fulfilled: false; when the money arrives,
    often in a payment gateway's payout for many orders minus its fee, connect that transaction to each expected
    transaction it covers with connect_expected_transaction_transactions instead of skipping it. When the user gives the amount or date their
    accountant sent for a tax or ZUS, save it with update_expected_transaction; the forecast then leaves it alone, and
    restore_expected_transaction undoes the edit. Disconnect tools remove only a wrong connection,
    never the documents or transactions. Connecting, skipping and refusing require an accountant or administrator;
    suggestions and assignments of salaries and business trips require an administrator.
    A cost paid in cash, by card or from an account not connected to Firmowid never gets a transfer and stays overdue.
    When the user says that costs were paid this way, find them with list_inbox_overdue_costs, name each one's seller,
    number and amount and their total, and once the user agrees, skip them with skip_overdue_costs. A cost missing
    from that list may have a bank transfer that fits it, so check it with suggest_cost_invoice_transactions and
    propose connecting that transfer instead; when there is none, for example for a cost not due yet, use
    skip_cost_invoice. Skip only what the user says is paid: a skipped cost leaves the inbox, so a debt skipped by
    mistake is easy to miss. Say that skipping can be undone, with restore_skipped_costs or restore_cost_invoice.
    A sales invoice the user says was paid this way is skipped with skip_sales_invoice and restored with
    restore_sales_invoice.
    """
  end
end
