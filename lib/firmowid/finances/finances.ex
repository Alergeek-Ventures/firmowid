defmodule Firmowid.Finances do
  @moduledoc """
  Ash domain for bank accounts and transactions.

  Manages bank account CRUD, transaction synchronization from bank APIs,
  transaction search (ParadeDB), and invoicing-related transaction queries.
  """
  use Ash.Domain, extensions: [AshAi]

  alias Firmowid.Finances.BankAccount
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Requisition
  alias Firmowid.Finances.Transaction
  alias Firmowid.Finances.TransactionProposal
  alias Firmowid.Scope

  require Ash.Query

  tools do
    tool :list_bank_accounts, BankAccount, :read do
      annotations title: "List bank accounts",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the organization's bank accounts with their bank, currency and synchronization state, " <>
                    "including accounts added by hand. An account without latest_successful_sync_at has never synced: " <>
                    "it was added by hand or its first sync has not finished. The bank is asked for new transactions " <>
                    "about every two days, so a transfer made after latest_successful_sync_at is not in Firmowid yet. " <>
                    "sync_stopped? true means the bank's consent expired or was rejected, or the last sync failed for " <>
                    "good, and an administrator has to connect the bank again in the settings. broken? is that last " <>
                    "failure. syncable? is false for manual accounts, while suspended_by_plan_at is set, and when the " <>
                    "requisition consent is not accepted or was deleted remotely. requisition_id joins to " <>
                    "list_requisitions, which says when the consent ends. sync_limited_until in the future means the " <>
                    "bank's daily limit is used up and no synchronization can start before that time."

      select [
        :id,
        :name,
        :iban,
        :currency,
        :institution_id,
        :institution_name,
        :owner_name,
        :is_default,
        :suspended_by_plan_at,
        :sync_limited_until,
        :requisition_id,
        :inserted_at,
        :updated_at
      ]

      load [
        :latest_successful_sync_at,
        :sync_stopped?,
        :syncable?,
        :broken?,
        :has_successful_sync?
      ]
    end

    tool :list_requisitions, Requisition, :list do
      annotations title: "List bank consents",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the organization's GoCardless bank consents (requisitions) to explain why an account " <>
                    "does or does not sync. Status pending means the bank has not authorized the consent yet; " <>
                    "accepted consents create accounts, rejected and expired ones no longer sync. " <>
                    "remote_deleted_at is set when GoCardless deleted a rejected or expired consent remotely. " <>
                    "The accounts this consent created carry its id as requisition_id in list_bank_accounts, " <>
                    "so join on that; a pending consent with no such account created nothing yet. access_expires_at " <>
                    "is when an accepted consent ends and the bank has to be connected again; empty means the bank " <>
                    "did not report it, not that the consent has no end."

      select [:id, :status, :access_expires_at, :remote_deleted_at, :inserted_at, :updated_at]
    end

    tool :sync_bank_accounts, BankAccount, :start_syncs do
      annotations title: "Synchronize bank accounts",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: true

      description "Ask the banks for new booked transfers now, for every connected account, instead of waiting for the " <>
                    "schedule, which runs about every two days. Use it when the user waits for a transfer or " <>
                    "asks for fresh ones. It answers at once with what became of each account and does not wait for " <>
                    "the banks: tell the user what started runs in the background, usually for a minute or two. For " <>
                    "every account that was not started always say when it was last fetched (last_synced_at), which " <>
                    "is what a person waiting for a transfer needs, and why it is left out: fresh, the bank shows " <>
                    "newer transfers later; bank_limit, from what hour it can be asked again (sync_again_after); " <>
                    "disconnected, connect the bank again. Give hours in Polish time and promise no other fetch. Check " <>
                    "with get_bank_sync_status when they ask again, before reading the transfers. Do not call it " <>
                    "again to check. An empty list means no bank is connected. Requires an administrator."
    end

    tool :get_bank_sync_status, BankAccount, :sync_status do
      annotations title: "Check bank synchronization",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Tell of every connected bank account whether it is synchronizing now, when it last did and why it " <>
                    "cannot. Compare last_synced_at with the one sync_bank_accounts answered with. When it changed, the " <>
                    "new transfers are in list_transactions, already matched with invoices where the match is " <>
                    "certain; bank_limit then only means that no further synchronization is possible today. When " <>
                    "it did not change and an account that was started shows bank_limit, the bank refused, and that " <>
                    "synchronization runs by itself after sync_again_after. failed and disconnected fetched nothing. " <>
                    "An empty list means no bank is connected. This tool changes nothing and asks no bank. " <>
                    "Requires an administrator."
    end

    tool :list_transaction_records, Transaction, :list do
      annotations title: "List bank transactions in full",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the organization's synced bank transactions in full, with both parties' " <>
                    "account numbers, both bank dates and every invoice, salary and expected-transaction link. " <>
                    "amount is as imported; " <>
                    "signed_amount follows direction instead: income positive, expenses negative. direction " <>
                    "prefers ownership of the connected bank account over the imported sign, and an unmatched " <>
                    "zero or negative amount is an expense. creditor_name and creditor_account are the receiver, " <>
                    "debtor_name and debtor_account the sender; counterparty_name picks the name by direction. " <>
                    "reconciliation_status matched means linked to a cost or sales invoice, a salary, a business " <>
                    "trip or an expected transaction; pending means unresolved; skipped means skip_invoicing excludes it " <>
                    "from matching. unassigned_amount is what an incoming transfer has left after the sales invoices " <>
                    "it pays and the refunds made from it; overpaid? is true when it pays some and still has money " <>
                    "left, which can pay the client's next invoice or be given back. refunded_transaction_id on an " <>
                    "outgoing transfer names the overpaid one it gives money back from; such a refund is linked " <>
                    "on the page of the outgoing transfer, not here. cost_invoices_join_assoc, sales_invoices_join_assoc and " <>
                    "expected_transactions_join_assoc hold one short join row per link, naming the linked record " <>
                    "in cost_invoice_id, sales_invoice_id and expected_transaction_id respectively, empty when " <>
                    "there is none; amount of an invoice link is the part of the transfer that pays the invoice, " <>
                    "without a minus, empty when the link settles it whole. salary_month is the first day of the salary " <>
                    "month this transfer pays, with has_salary? true when set. delegation_id joins to " <>
                    "list_delegations and delegation_payment says whether the transfer is that trip's advance or " <>
                    "its settlement. bank_account_id is the account " <>
                    "the transfer appeared on and joins to list_bank_accounts. booking_date is the bank booking " <>
                    "date and inserted_at when Firmowid first saw it after a sync."

      select [
        :id,
        :bank_account_id,
        :transaction_id,
        :internal_transaction_id,
        :booking_date,
        :value_date,
        :amount,
        :creditor_name,
        :creditor_account,
        :debtor_name,
        :debtor_account,
        :remittance_information_unstructured,
        :skip_invoicing,
        :internal_note,
        :salary_user_id,
        :salary_member_id,
        :salary_month,
        :delegation_id,
        :delegation_payment,
        :refunded_transaction_id,
        :inserted_at,
        :updated_at
      ]

      load [
        :direction,
        :signed_amount,
        :counterparty_name,
        :counterparty_display_name,
        :reconciliation_status,
        :has_salary?,
        :groupable?,
        :unassigned_amount,
        :overpaid?,
        cost_invoices_join_assoc: [:cost_invoice_id, :amount],
        sales_invoices_join_assoc: [:sales_invoice_id, :amount],
        expected_transactions_join_assoc: [:expected_transaction_id]
      ]

      load_strict? true
    end

    tool :list_transactions, Transaction, :list do
      annotations title: "List bank transactions",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the organization's synced bank transactions to find payments, answer questions and match " <>
                    "them with invoices or salaries. Amounts are signed: income positive, expenses negative; " <>
                    "direction tells which. reconciliation_status pending means unresolved, matched means linked to " <>
                    "an invoice, a salary, a business trip or an expected transaction, skipped means excluded from matching. " <>
                    "Use after/before keyset cursors with the same filters to navigate pages."

      action_parameters [:sort, :limit]

      select [
        :id,
        :booking_date,
        :amount,
        :creditor_name,
        :debtor_name,
        :remittance_information_unstructured,
        :internal_note,
        :salary_user_id,
        :salary_member_id,
        :salary_month
      ]

      load [:direction, :counterparty_display_name, :reconciliation_status]
    end

    tool :update_transaction_internal_note, Transaction, :update_internal_note do
      annotations title: "Update bank transaction internal note",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Replace the bank transaction's internal note only when the user asks. Pass null to clear it. " <>
                    "Maximum 10000 characters. Does not change bank data, the transfer title or invoice/salary matches. " <>
                    "Requires an accountant or administrator."

      select [:id, :internal_note]
    end

    tool :suggest_transaction_invoices, Transaction, :invoice_suggestions do
      annotations title: "Suggest invoices for a transaction",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Rank unresolved invoices that a pending bank transaction may pay, using the same model as " <>
                    "automatic matching: sales invoices for income, cost invoices for expenses, best score first. " <>
                    "Besides invoices near the transaction's date and amount, it returns one the title names, even " <>
                    "when its amount differs or it was due months earlier, one of exactly this amount issued up to 60 " <>
                    "days after the transaction, and, for an expense, a cost invoice of the same party whose amount is " <>
                    "zero. " <>
                    "Income also gets the cost invoices whose refund it may be, some of them paid already. Their " <>
                    "effective_amount is positive: the refund this income was compared with, which is all the seller " <>
                    "still owes back or the amount of one correction out of several. Their number and dates are those " <>
                    "of the correction or of the invoice, whichever the title names. " <>
                    "Returns nothing for a matched or skipped transaction. The score only ranks candidates, so a high one may have another " <>
                    "amount; confirm the counterparty, amount, date and title before proposing a match. A transaction " <>
                    "below outstanding_amount leaves the invoice partly paid, waiting for the rest; one in another " <>
                    "currency marks it paid whole: compare the amounts first, and when they differ, say so and ask " <>
                    "whether to connect it. Changes nothing."
    end

    tool :list_missing_invoices, Transaction, :missing_invoices do
      annotations title: "List missing invoices",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Tell which invoices the company still has to collect: outgoing payments without an invoice, as the " <>
                    "inbox (/skrzynka) finds them, summed up by who was paid, the largest first. Pass month when " <>
                    "the user asks about one. Without it every past month counts, each payment apart, while the inbox " <>
                    "counts all those from before the month being closed as one item. Taxes, payouts to the team, " <>
                    "transfers between own accounts, skipped payments and those put aside in the inbox one by one are " <>
                    "left out, and so are payments of the last week whose invoice should still arrive from KSeF, and " <>
                    "payments that fit a cost invoice or an expected payment, which wait to be confirmed. Payments after covered_until are not counted yet: say so when the month " <>
                    "asked about ends later. Give the sums per currency, then name the payees. Mention without_payee apart: those " <>
                    "payments name no recipient, so tell what their titles say. Do not guess where an invoice can be " <>
                    "found. Changes nothing. Requires an accountant or administrator."
    end

    tool :skip_transaction_for_matching, Transaction, :skip_for_matching do
      annotations title: "Skip transaction",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Skip a pending transaction that needs no invoice, such as a bank fee, so matching leaves it " <>
                    "out. Call once per transaction; several calls in one turn share one approval card. A skipped " <>
                    "transaction stays unchanged; a matched one returns an error naming the conflict. " <>
                    "restore_transaction_for_matching undoes it. Requires an accountant or administrator."

      select [:id, :booking_date, :amount]
      load [:reconciliation_status]
    end

    tool :restore_transaction_for_matching, Transaction, :restore_for_matching do
      annotations title: "Restore skipped transaction",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Return a skipped transaction to pending so it can be connected to an invoice or a salary. " <>
                    "A pending transaction stays unchanged; a matched one returns an error naming the conflict. " <>
                    "Requires an accountant or administrator."

      select [:id, :booking_date, :amount, :salary_user_id, :salary_member_id, :salary_month]
      load [:reconciliation_status]
    end

    tool :list_expected_transaction_records, ExpectedTransaction, :list do
      annotations title: "List expected transactions in full",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List expected money movements in full, with the bank transactions that fulfilled " <>
                    "each one and the sales invoices behind it. Amounts are signed: income positive, expenses " <>
                    "negative. is_fulfilled is true when at least one transaction is linked, and " <>
                    "transactions_join_assoc holds one short join row per linked bank transaction, naming it in " <>
                    "transaction_id; many expected transactions can share one payout and one expectation can " <>
                    "be paid in parts. forecast_key is non-null only for " <>
                    "expectations kept by the tax forecast, such as vat:2026-11 or zus:2026-11:<member id>, " <>
                    "including ZUS and tax forecasts, recalculated until fulfilled or edited by a person (edited_at, " <>
                    "with the forecast's own values in automatic_date and automatic_amount); null means a manual " <>
                    "expectation, the payment of an invoice paid on issue or a transfer pending at the bank. sales_invoices_join_assoc holds " <>
                    "one short join row per sales invoice paid on issue behind this expectation, naming it in " <>
                    "sales_invoice_id. is_pending_at_bank is true for a transfer already ordered or received that the " <>
                    "bank has not booked yet: every bank synchronization replaces these, so none can be changed, " <>
                    "deleted or linked. Pass the fulfilled: false " <>
                    "argument for the ones still waiting for their bank transaction."

      select [
        :id,
        :date,
        :amount,
        :description,
        :counterparty_name,
        :forecast_key,
        :edited_at,
        :automatic_date,
        :automatic_amount,
        :inserted_at,
        :updated_at
      ]

      load [
        :is_fulfilled,
        :is_pending_at_bank,
        transactions_join_assoc: [:transaction_id],
        sales_invoices_join_assoc: [:sales_invoice_id]
      ]

      load_strict? true
    end

    tool :list_expected_transactions, ExpectedTransaction, :list do
      annotations title: "List expected transactions",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List money the organization expects on or from its bank account, such as a forecast payment " <>
                    "or the payment of an invoice paid on issue, which then counts as paid already. Amounts are " <>
                    "signed: income positive, expenses negative. Pass fulfilled: false for the ones still waiting " <>
                    "for their bank transaction, which connect_expected_transaction_transactions links. forecast: true " <>
                    "leaves the taxes and ZUS the tax forecast expects. edited_at tells that a person corrected one " <>
                    "Firmowid keeps itself; automatic_date and automatic_amount are what it had before. " <>
                    "is_pending_at_bank is true for a transfer the bank has not booked yet, such as one ordered today: " <>
                    "it pays no invoice until booked, and cannot be changed, deleted or linked."

      select [
        :id,
        :date,
        :amount,
        :description,
        :counterparty_name,
        :edited_at,
        :automatic_date,
        :automatic_amount
      ]

      load [:is_fulfilled, :is_pending_at_bank]
    end

    tool :create_expected_transaction, ExpectedTransaction, :create_manual do
      annotations title: "Add an expected transaction",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Record money the user expects on or from the bank account when they ask for it. The amount is " <>
                    "signed: income positive, expenses negative. Check list_expected_transactions first, since " <>
                    "repeating the call adds another one. It moves no money and pays no invoice. " <>
                    "Requires an accountant or administrator."

      select [:id, :date, :amount, :description, :counterparty_name]
    end

    tool :update_expected_transaction, ExpectedTransaction, :update_manual do
      annotations title: "Change an expected transaction",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Change an expected transaction when the user asks, for example to save the tax and ZUS amounts " <>
                    "their accountant sent in place of the forecast. Find it with list_expected_transactions (forecast: " <>
                    "true for taxes and ZUS) by the kind and period in its description, and say which one you change. " <>
                    "Amounts are signed: a tax of 812 is -812, and 0 means nothing to pay. Pass only the fields that " <>
                    "change; null leaves a field as it is. Pass an accountant's amount also when it equals the current one, so " <>
                    "the forecast stops changing it. Of one Firmowid keeps itself (a tax forecast, the payment of an " <>
                    "invoice paid on issue) only the date and amount change; Firmowid then no longer recalculates it, " <>
                    "and restore_expected_transaction undoes that. It pays nothing. Requires an accountant or administrator."

      select [
        :id,
        :date,
        :amount,
        :description,
        :counterparty_name,
        :edited_at,
        :automatic_date,
        :automatic_amount
      ]
    end

    tool :restore_expected_transaction, ExpectedTransaction, :restore_automatic do
      annotations title: "Undo the edit of an expected transaction",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Undo a person's edit of an expected transaction Firmowid keeps itself (one with edited_at in " <>
                    "list_expected_transactions) when the user asks: automatic_date and automatic_amount return, and a " <>
                    "tax or ZUS payment is recalculated again. Requires an accountant or administrator."

      select [:id, :date, :amount, :description, :counterparty_name]
    end

    tool :delete_expected_transaction, ExpectedTransaction, :destroy_manual do
      annotations title: "Delete an expected transaction",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Delete for good an expected transaction the user recorded. One linked to a bank transaction " <>
                    "has to be unlinked first. Those kept by the tax forecast and the payments of invoices paid " <>
                    "on issue return an error. Requires an accountant or administrator."

      select [:id, :date, :amount, :description, :counterparty_name]
    end

    tool :connect_expected_transaction_transactions, ExpectedTransaction, :connect_transactions do
      annotations title: "Fulfil an expected transaction",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Link the bank transactions that brought an expected payment, only after the user approves the " <>
                    "specific match. A payment gateway pays many orders in one payout, minus its fee: connect that " <>
                    "payout to each expected transaction it covers (call once per expected transaction), so the " <>
                    "amounts need not be equal. A transaction already paying an invoice or a salary cannot be linked. " <>
                    "Existing links are kept. Requires an accountant or administrator."

      select [:id, :date, :amount, :description]
      load [:transactions]
    end

    tool :disconnect_expected_transaction_transactions,
         ExpectedTransaction,
         :disconnect_transactions do
      annotations title: "Unlink an expected transaction",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Remove a wrong link between an expected transaction and bank transactions when the user asks. " <>
                    "Only the link is removed; the bank transactions become pending again. " <>
                    "Requires an accountant or administrator."

      select [:id, :date, :amount, :description]
      load [:transactions]
    end

    tool :list_monthly_salaries, Transaction, :monthly_salaries do
      annotations title: "List salaries of a month",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List every employee salary of one month, including already paid ones and months without " <>
                    "submitted hours, with no amount or date window. expected_amount is the hourly rate multiplied " <>
                    "by the logged hours rounded up, not a recorded payout. payout_estimates contains hypothetical " <>
                    "net payout alternatives. connected_transaction_id is the transfer " <>
                    "assigned to that salary. Use it to find the right salary when suggestions miss it. Requires an " <>
                    "administrator. Changes nothing."
    end

    tool :suggest_transaction_salaries, Transaction, :salary_suggestions do
      annotations title: "Suggest salaries for a transfer",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Suggest which employee's monthly salary a pending or skipped outgoing PLN transfer pays. " <>
                    "Considers months with logged time up to six months back whose salary is not yet assigned and " <>
                    "whose closest estimated payout is within 20% (at least 1000 PLN) of the transfer. When the employee's " <>
                    "stored bank account is known, it decides instead: a transfer to that account is suggested " <>
                    "whatever the amount and ranked first, a transfer to another account is not. Uses gross pay " <>
                    "only if the contract type is unknown. A full recipient name strictly outranks a partial name, " <>
                    "the expected month and the amount difference. A payout variant is a hypothesis, not confirmed " <>
                    "insurance or tax status. By default only salaries with a submitted hours " <>
                    "record count. An empty result has a reason. Requires an administrator. Changes nothing."
    end

    tool :connect_transaction_salary, Transaction, :connect_salary do
      annotations title: "Assign transfer to salary",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Settle one employee's monthly salary with a pending outgoing transfer, only after the user " <>
                    "approves the specific match. Pass the transaction id, salary_member_id (the employee membership) and salary_month (first " <>
                    "day of the month). Repeating an existing assignment succeeds without changes. Restore a skipped " <>
                    "transfer first. A salary month can be paid by one transfer only; conflicts with another " <>
                    "transfer, salary or invoice return an error naming them and change nothing. Requires an " <>
                    "administrator."

      select [:id, :booking_date, :amount, :salary_user_id, :salary_member_id, :salary_month]
      load [:reconciliation_status]
    end

    tool :disconnect_transaction_salary, Transaction, :disconnect_salary do
      annotations title: "Unassign transfer from salary",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Remove a wrong salary assignment from a transfer when the user asks. The bank transaction stays " <>
                    "and becomes pending again. Requires an administrator."

      select [:id, :booking_date, :amount, :salary_user_id, :salary_member_id, :salary_month]
      load [:reconciliation_status]
    end

    tool :suggest_transaction_delegations, Transaction, :delegation_suggestions do
      annotations title: "Suggest business trips for a transfer",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Suggest which business trip's advance or settlement a pending or skipped PLN transfer pays, best " <>
                    "match first. The advance is paid before the trip; the settlement evens out its costs " <>
                    "afterwards, and is an incoming transfer when the employee returns the rest of the advance. A " <>
                    "part of a trip is suggested when its amount equals the transfer, or when the other side of the " <>
                    "transfer is the travelling employee, by account or by any two shared parts of the name. That " <>
                    "match alone proves nothing: the amount may then be anything up to 20% above the part's amount " <>
                    "or the trip's whole cost, whichever is higher, and the transfer may be booked from a month " <>
                    "before the trip was ordered or began, whichever is earlier, to six months after its end. So say " <>
                    "by how much the amount differs. Only approved trips count. already_paid lists the parts that fit " <>
                    "as well but another transfer pays, so they cannot take this one: when the user means such a " <>
                    "trip, say that it is already paid, not that it was not found. Both lists are empty for a matched " <>
                    "transfer or one in another currency. Requires an administrator. Changes nothing."
    end

    tool :connect_transaction_delegation, Transaction, :connect_delegation do
      annotations title: "Assign transfer to business trip",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Assign a pending PLN transfer to the advance or the settlement of one business trip, only after " <>
                    "the user approves the specific trip. Pass the transaction id, delegation_id and " <>
                    "delegation_payment, advance or settlement: the payment of the suggestion. Repeating an " <>
                    "existing assignment succeeds without changes. Restore a skipped transfer first. One transfer " <>
                    "pays one part of a trip, and a part is paid by one transfer only; a conflict returns an error " <>
                    "with its reason and changes nothing. Requires an administrator."

      select [:id, :booking_date, :amount, :delegation_id, :delegation_payment]
      load [:reconciliation_status]
    end

    tool :disconnect_transaction_delegation, Transaction, :disconnect_delegation do
      annotations title: "Unassign transfer from business trip",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Remove a wrong business trip assignment from a transfer when the user asks. The bank transaction " <>
                    "stays and becomes pending again. Requires an administrator."

      select [:id, :booking_date, :amount, :delegation_id, :delegation_payment]
      load [:reconciliation_status]
    end
  end

  resources do
    resource ExpectedTransaction do
      define :get_expected_transaction, action: :read, get_by: [:id]
      define :list_expected_transactions, action: :list
      define :create_expected_transaction, action: :create
      define :create_manual_expected_transaction, action: :create_manual
      define :create_pending_expected_transaction, action: :create_pending_at_bank
      define :update_manual_expected_transaction, action: :update_manual
      define :restore_automatic_expected_transaction, action: :restore_automatic
      define :destroy_manual_expected_transaction, action: :destroy_manual
      define :update_expected_transaction_forecast, action: :update_forecast
      define :destroy_expected_transaction, action: :destroy

      define :connect_expected_transaction_transactions,
        action: :connect_transactions,
        args: [:transaction_ids]

      define :disconnect_expected_transaction_transactions,
        action: :disconnect_transactions,
        args: [:transaction_ids]
    end

    resource ExpectedTransaction.Fulfilment

    resource BankAccount do
      define :get_bank_account, action: :read, get_by: [:id]
      define :list_bank_accounts, action: :read
      define :sync_bank_account, action: :sync_from_bank
      define :create_manual_bank_account, action: :create_manual
      define :update_bank_account, action: :update
      define :clear_bank_account_default, action: :clear_default
      define :destroy_bank_account, action: :destroy
      define :suspend_bank_account_by_plan, action: :suspend_by_plan
      define :restore_bank_account_from_plan, action: :restore_from_plan
      define :list_bank_accounts_for_sync, action: :read_global_for_sync
      define :sync_bank_account_now, action: :sync_now, get_by: [:id]
      define :start_bank_account_syncs, action: :start_syncs
      define :get_bank_sync_status, action: :sync_status

      define :record_bank_account_sync_limit,
        action: :record_sync_limit,
        args: [:sync_limited_until]
    end

    resource Firmowid.Finances.Institution do
      define :list_institutions, action: :for_country, args: [:country]
    end

    resource Requisition do
      define :create_requisition,
        action: :create_requisition,
        args: [:institution_id, :max_transaction_days, :redirect_url]

      define :get_requisition, action: :read, get_by: [:id]
      define :list_requisitions, action: :list
      define :check_requisition_now, action: :check_now, get_by: [:id]
      define :cancel_requisition, action: :cancel, get_by: [:id]
    end

    resource Transaction do
      define :get_transaction, action: :read, get_by: [:id]
      define :list_transactions, action: :list
      define :upsert_transaction_from_sync, action: :upsert_from_sync
      define :set_transaction_skip_invoicing, action: :set_skip_invoicing

      define :update_transaction_internal_note,
        action: :update_internal_note,
        args: [:internal_note]

      define :skip_transaction_for_matching, action: :skip_for_matching
      define :restore_transaction_for_matching, action: :restore_for_matching
      define :list_monthly_salaries, action: :monthly_salaries, args: [:month]
      define :connect_transaction_salary, action: :connect_salary
      define :disconnect_transaction_salary, action: :disconnect_salary
      define :suggest_transaction_salaries, action: :salary_suggestions, args: [:transaction_id]
      define :connect_transaction_delegation, action: :connect_delegation
      define :disconnect_transaction_delegation, action: :disconnect_delegation

      define :suggest_transaction_delegations,
        action: :delegation_suggestions,
        args: [:transaction_id]

      define :connect_transaction_refund,
        action: :connect_refund,
        args: [:refunded_transaction_id]

      define :disconnect_transaction_refund, action: :disconnect_refund
      define :suggest_transaction_refunds, action: :refund_suggestions, args: [:transaction_id]
      define :suggest_transaction_invoices, action: :invoice_suggestions, args: [:transaction_id]
      define :list_missing_invoices, action: :missing_invoices
    end

    resource TransactionProposal do
      define :list_transaction_proposals, action: :list
      define :read_transaction_proposals, action: :read
      define :get_transaction_proposal, action: :read, get_by: [:id], not_found_error?: false
      define :propose_transaction_answer, action: :propose, args: [:transaction]
      define :withdraw_transaction_proposal, action: :withdraw
      define :apply_transaction_proposal, action: :apply, args: [:batch_id]
      define :undo_transaction_proposal, action: :undo
      define :reject_transaction_proposal, action: :reject
      define :apply_transaction_proposals, action: :apply_many, args: [:ids]
      define :undo_transaction_proposal_batch, action: :undo_batch, args: [:batch_id]
    end
  end

  authorization do
    authorize :by_default
    require_actor? true
  end

  @doc """
  Returns the default bank account for the given currency within the current scope.
  """
  @spec get_default_bank_account_for_currency(String.t(), Scope.t()) ::
          {:ok, BankAccount.t() | nil} | {:error, term()}
  def get_default_bank_account_for_currency(currency, %Scope{} = scope) do
    %{}
    |> query_to_list_bank_accounts(scope: scope)
    |> Ash.Query.filter(is_default == true and currency == ^currency)
    |> Ash.Query.select([:id, :iban, :currency, :is_default])
    |> Ash.read_one(scope: scope)
  end
end
