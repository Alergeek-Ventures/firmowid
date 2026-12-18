defmodule Firmowid.Invoicing do
  @moduledoc """
  Ash domain for invoicing — counterparties, sales invoices, cost invoices,
  and supporting resources.
  """
  use Ash.Domain, extensions: [AshAi]

  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Blobs
  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.FailureReporter
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.Numbering
  alias Firmowid.Invoicing.SkippedKsefSalesInvoice
  alias Firmowid.Invoicing.StripePayment
  alias Firmowid.Ksef
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  tools do
    tool :list_sales_invoices, SalesInvoice, :list do
      annotations title: "List sales invoices",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List sales invoices as data for questions, summaries, analysis and tables in the conversation." <>
                    " First check get_ksef_connection_status and propose connection if needed; stored invoices remain readable without it and may be out of date. Results belong to the authenticated organization. An absent invoice_number identifies a draft. Each invoice is listed once, with its corrections folded in: sum effective_amount, the gross total after corrections, while amount is the total stated on the invoice itself; effective_due_date is the due date and effective_counterparty_id the buyer's counterparty after corrections. Ask for kind kor to list corrections as documents of their own, also to find a correction by its number. effective_amount_due is what the buyer pays after corrections: the gross total plus the invoice's charges and minus its deductions (FA(3) Rozliczenie). Use after/before keyset cursors with the same filters to navigate pages."

      action_parameters [:limit]

      select [
        :id,
        :invoice_number,
        :issue_date,
        :due_date,
        :counterparty_id,
        # MCP privacy redacts an individual's buyer_id, which it recognizes by buyer_type
        :buyer_type,
        :buyer_id,
        :buyer_full_name,
        :buyer_given_name,
        :buyer_surname,
        :buyer_display_name,
        :currency,
        :internal_note,
        :ksef_number,
        :ksef_invoice_kind,
        :corrected_invoice_id
      ]

      load [
        :amount,
        :effective_amount,
        :effective_amount_due,
        :effective_due_date,
        :effective_counterparty_id,
        :ksef_submission_status
      ]
    end

    tool :list_cost_invoices, CostInvoice, :list do
      annotations title: "List cost invoices",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List cost invoices as data for questions, summaries, analysis and tables in the conversation." <>
                    " First check get_ksef_connection_status and propose connection if needed; stored invoices remain readable without it and may be out of date. Results belong to the authenticated organization and retain signed Money amounts. effective_amount includes correction deltas; with merge_corrections sum it instead of amount. Use after/before keyset cursors with the same filters to navigate pages."

      action_parameters [:limit]

      select [
        :id,
        :invoice_identifier,
        :issue_date,
        :due_date,
        :seller,
        :seller_display_name,
        :amount,
        :internal_note,
        :ksef_number,
        :invoice_type
      ]

      load [:effective_amount]
    end

    tool :get_sales_invoice, SalesInvoice, :read do
      annotations title: "Get sales invoice",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Read a single authorized sales invoice, its items, third parties, effective correction snapshot and KSeF status. " <>
                    "Use this before preparing a correction or resuming a saved draft. This tool never changes the invoice."

      get_by [:id]
      action_parameters []

      load [
        :internal_note,
        :amount,
        :net_value,
        :vat_value,
        :gross_value,
        :ksef_submission_status,
        :effective_snapshot,
        :third_parties,
        sales_invoice_items: [:net_value, :vat_value, :gross_value],
        latest_correction: [:amount, sales_invoice_items: [:net_value, :vat_value, :gross_value]],
        corrections: [:amount, sales_invoice_items: [:net_value, :vat_value, :gross_value]]
      ]
    end

    tool :preview_sales_invoice, SalesInvoice, :preview_invoice do
      annotations title: "Preview sales invoice",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Validate invoice data and open the mandatory user confirmation widget. " <>
                    "Creates nothing. The user selects a number and confirms issuance inside the widget; " <>
                    "an active KSeF connection is required to issue. Pass invoice_id to resume a saved draft, retaining its ID. " <>
                    "Put the invoice fields in invoice. Required: buyer_type, buyer_full_name (or given name and surname), " <>
                    "buyer_id (tax ID) for companies, buyer_address, sale_date, due_date and sales_invoice_items with name, " <>
                    "quantity, unit, net unit_price and vat_rate such as \"23\". Seller details, issue date, PLN, " <>
                    "Poland and payment by transfer to the organization's default account for the currency are filled in when omitted."

      load [
        :amount,
        :net_value,
        :vat_value,
        :gross_value,
        sales_invoice_items: [:net_value, :vat_value, :gross_value]
      ]
    end

    tool :preview_sales_invoice_correction, SalesInvoice, :preview_correction do
      annotations title: "Preview invoice correction",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Preview a correction to an issued invoice and open the mandatory confirmation widget. " <>
                    "First read the source with get_sales_invoice. Supply original_invoice_id and put the full corrected " <>
                    "invoice fields and items in invoice. " <>
                    "Preserves buyer tax identity and the effective correction chain. Creates nothing until the user confirms in the widget."

      load [
        :amount,
        :net_value,
        :vat_value,
        :gross_value,
        sales_invoice_items: [:net_value, :vat_value, :gross_value],
        reference_invoice: [sales_invoice_items: [:net_value, :vat_value, :gross_value]]
      ]
    end

    tool :get_next_sales_invoice_number, SalesInvoice, :get_next_number do
      annotations title: "Get next invoice number",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Return the next free sales invoice number for an issue date. format is monthly (NN/MM/YYYY) or " <>
                    "yearly (N/YYYY); series is an optional suffix or prefix such as A. Match the format and series " <>
                    "of the organization's most recent invoices. Saves nothing."
    end

    tool :wait_for_ksef_submissions, SalesInvoice, :wait_for_ksef_submissions do
      annotations title: "Wait for KSeF submissions",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Wait up to three minutes until KSeF accepts or rejects the given issued invoices, then return " <>
                    "each one's status: submitted with ksef_number, failed with error (the invoice went back to " <>
                    "an unnumbered draft) or still submitting when the wait ran out. Call it once for all invoices " <>
                    "issued in the conversation, after the last one, not between invoices. This tool never changes an invoice."
    end

    # Only the public API exposes it (`Firmowid.AiTools.api/0`): another system's order is
    # issued without anyone confirming it, unlike the confirmed issuance over MCP.
    tool :issue_sales_invoice_from_api, SalesInvoice, :issue_from_api do
      annotations title: "Issue sales invoice for an order",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: true

      load [
        :amount,
        :ksef_submission_status,
        sales_invoice_items: [:net_value, :vat_value, :gross_value]
      ]
    end

    # Only the public API exposes it (`Firmowid.AiTools.api/0`): a store with its own Stripe
    # checkout asks what became of its payment.
    tool :get_stripe_payment, StripePayment, :read do
      annotations title: "Get Stripe payment",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Look up what Firmowid did with a payment of the organization's connected Stripe account, " <>
                    "by its payment intent id (pi_...). status is pending while the invoice is being issued, " <>
                    "invoiced once it is issued, skipped when the payment's firmowid_invoice metadata is skip " <>
                    "(without it, its products' metadata decides) or, without either, for a buyer without a tax ID " <>
                    "when the company does not invoice private persons, untaxed when Stripe charged no tax on a line of a VAT payer's " <>
                    "payment, or failed with the reason in error. " <>
                    "The company can still have a skipped or failed payment invoiced, which makes it pending again. " <>
                    "sales_invoice is the payment's invoice with its id, number, KSeF number and KSeF submission " <>
                    "status. An invoiced payment whose invoice has no number and the KSeF status failed was " <>
                    "rejected by KSeF and waits for the company to correct it. Fields without a value are left out. " <>
                    "A payment Firmowid has not recorded yet is not found. Requires the admin role: a key with any " <>
                    "other role finds no payment. This tool never changes anything."

      get_by [:payment_intent_id]
      action_parameters []
      select [:payment_intent_id, :paid_at, :amount, :currency, :status, :error]
      load sales_invoice: [:id, :invoice_number, :ksef_number, :ksef_submission_status]
      load_strict? true
    end

    tool :create_sales_invoice_draft, SalesInvoice, :draft do
      annotations title: "Save invoice draft",
                  read_only_hint: false,
                  destructive_hint: false,
                  open_world_hint: false

      description "Save a complete but unnumbered invoice only when the user explicitly asks to issue it later. " <>
                    "A draft requires the same data as issuance except the number, as listed for preview_sales_invoice; " <>
                    "keep partial data in the chat instead. " <>
                    "Prefer calling preview_sales_invoice directly. Saving is available without KSeF and neither issues nor submits."

      load [:amount, sales_invoice_items: [:net_value, :vat_value, :gross_value]]
    end

    tool :update_sales_invoice_draft, SalesInvoice, :revise do
      annotations title: "Update invoice draft",
                  read_only_hint: false,
                  destructive_hint: true,
                  open_world_hint: false

      description "Revise a saved unnumbered invoice draft when the user asks to change it before issuing later. " <>
                    "To issue a draft, call preview_sales_invoice with its invoice_id instead."

      load [:amount, sales_invoice_items: [:net_value, :vat_value, :gross_value]]
    end

    tool :update_sales_invoice_internal_note, SalesInvoice, :update_internal_note do
      annotations title: "Update sales invoice internal note",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Replace the sales invoice's internal note only when the user asks. Pass null to clear it. " <>
                    "Maximum 10000 characters. Available for drafts and KSeF-submitted invoices; does not change " <>
                    "the issued document or send the note to KSeF or the buyer. Requires an accountant, an administrator or a member who issues invoices."

      select [:id, :internal_note]
    end

    tool :update_cost_invoice_internal_note, CostInvoice, :update_internal_note do
      annotations title: "Update cost invoice internal note",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Replace the cost invoice's internal note only when the user asks. Pass null to clear it. " <>
                    "Maximum 10000 characters. Does not change the source document. Requires an accountant or administrator."

      select [:id, :internal_note]
    end

    tool :list_counterparties, Counterparty, :list do
      annotations title: "List counterparties",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Search the organization's counterparties (clients) by name, display name, tax ID, PESEL or e-mail. " <>
                    "Use it to find the counterparty a sales invoice belongs to before link_sales_invoice_counterparty; " <>
                    "a counterparty may be known under a brand different from the buyer name on the invoice. Changes nothing."

      # Without a top-level limit the tool returns at most 25 counterparties; narrow them with search.
      action_parameters [:sort, :filter]

      select [
        :id,
        :type,
        :display_name,
        :full_name,
        :given_name,
        :surname,
        :tax_id,
        :country,
        :address,
        :email
      ]

      load [:display_label]
    end

    tool :link_sales_invoice_counterparty, SalesInvoice, :link_counterparty do
      annotations title: "Link a sales invoice to a counterparty",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Attach an issued sales invoice that has no counterparty yet to an existing counterparty, only after " <>
                    "the user approves the specific pair. Use it when the buyer on the invoice is the same company or " <>
                    "person as the counterparty but the tax ID or name differ (a brand, a typo, a renamed company). " <>
                    "The buyer data printed on the invoice stays unchanged. An invoice that already has a counterparty " <>
                    "is not changed. Requires an accountant, an administrator or a member who issues invoices."

      select [:id, :invoice_number, :counterparty_id]
    end

    tool :suggest_sales_invoice_transactions, SalesInvoice, :transaction_suggestions do
      annotations title: "Suggest sales invoice payments",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Rank bank transactions that may pay a sales invoice, using the same model as automatic matching. " <>
                    "Returns every transaction already connected (connected: true, unscored when outside the matching " <>
                    "window) and pending transactions near the invoice's dates and amount, best score first. The score only ranks candidates; confirm the payer, amount " <>
                    "and title before proposing a match. Pass an original invoice ID, not a correction. Changes nothing."
    end

    # ChatGPT hands a file shared in the conversation to the file argument. AshAi takes
    # `_meta` only as an option, so the whole tool is written with options.
    tool :add_cost_invoice_from_file, CostInvoice, :add_from_file,
      _meta: %{"openai/fileParams" => ["file"]},
      annotations: [
        title: "Add cost invoice from a file",
        read_only_hint: false,
        destructive_hint: false,
        open_world_hint: true
      ],
      description:
        "Add a cost invoice (an invoice, receipt or bill the company paid or must pay) from a PDF or a photo " <>
          "the user shares in the conversation, only when the user asks to add it to Firmowid. Invoices " <>
          "from KSeF arrive on their own, so this is for documents from outside KSeF. Firmowid reads the " <>
          "file in the background, usually within a minute, then lists it in list_cost_invoices. When the " <>
          "user names the transfer that paid it, pass transaction_id: the invoice is linked to that " <>
          "transaction when they match closely, otherwise check suggest_cost_invoice_transactions once " <>
          "it is read. Uploading the same file again does not add it twice. Reading files counts toward " <>
          "the plan's monthly document limit. Requires an accountant or administrator."

    tool :suggest_cost_invoice_transactions, CostInvoice, :transaction_suggestions do
      annotations title: "Suggest cost invoice payments",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Rank bank transactions that may pay a cost invoice, using the same model as automatic matching. " <>
                    "Returns every transaction already connected (connected: true, unscored when outside the matching " <>
                    "window) and pending transactions near the invoice's dates and amount, best score first. The score only ranks candidates; confirm the payee, amount " <>
                    "and title before proposing a match. Pass an original invoice ID, not a correction. Changes nothing."
    end

    tool :connect_sales_invoice_transactions, SalesInvoice, :connect_transactions do
      annotations title: "Connect sales invoice payments",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Mark a sales invoice as paid by connecting bank transactions to it, only after the user approves " <>
                    "the specific match. Any combination is allowed: several transactions may pay one invoice " <>
                    "(installments) and one transaction may pay several invoices (call once per invoice). " <>
                    "A transaction assigned to a salary cannot be connected. Existing connections are kept. " <>
                    "Requires an accountant or administrator."

      select [:id, :invoice_number]
      load [:transactions]
    end

    tool :connect_cost_invoice_transactions, CostInvoice, :connect_transactions do
      annotations title: "Connect cost invoice payments",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Mark a cost invoice as paid by connecting bank transactions to it, only after the user approves " <>
                    "the specific match. Any combination is allowed: several transactions may pay one invoice " <>
                    "(installments) and one transaction may pay several invoices (call once per invoice). " <>
                    "A transaction assigned to a salary cannot be connected. Existing connections are kept. " <>
                    "Requires an accountant or administrator."

      select [:id, :invoice_identifier]
      load [:transactions]
    end

    tool :disconnect_sales_invoice_transactions, SalesInvoice, :disconnect_transactions do
      annotations title: "Disconnect sales invoice payments",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Remove a wrong payment match from a sales invoice when the user asks. Only the connection is " <>
                    "removed; the invoice and the bank transactions stay. Connected transactions appear in " <>
                    "suggest_sales_invoice_transactions with connected: true. Requires an accountant or administrator."

      select [:id, :invoice_number]
      load [:transactions]
    end

    tool :disconnect_cost_invoice_transactions, CostInvoice, :disconnect_transactions do
      annotations title: "Disconnect cost invoice payments",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Remove a wrong payment match from a cost invoice when the user asks. Only the connection is " <>
                    "removed; the invoice and the bank transactions stay. Connected transactions appear in " <>
                    "suggest_cost_invoice_transactions with connected: true. Requires an accountant or administrator."

      select [:id, :invoice_identifier]
      load [:transactions]
    end
  end

  resources do
    resource Firmowid.Invoicing.ItemSuggestions do
      define :get_item_suggestions, action: :current, not_found_error?: false
      define :generate_item_suggestions, action: :generate
      define :list_item_suggestions, action: :for_counterparty, args: [:counterparty_id]
    end

    resource Firmowid.Invoicing.CounterpartyProposal do
      define :list_counterparty_proposals, action: :by_group_keys, args: [:group_keys]
      define :record_counterparty_proposal, action: :record
    end

    resource Firmowid.Invoicing.StripeConnection do
      define :get_stripe_connection, action: :current, not_found_error?: false
      define :connect_stripe, action: :connect, args: [:api_key]
      define :connect_stripe_app, action: :connect_app, args: [:code]
      define :refresh_stripe_access, action: :refresh_access

      define :set_stripe_invoice_consumers,
        action: :set_invoice_consumers,
        args: [:invoice_consumers]

      define :set_stripe_invoice_kind,
        action: :set_invoice_kind,
        args: [:invoice_kind]

      define :disconnect_stripe, action: :disconnect
      define :remove_uninstalled_stripe, action: :remove_uninstalled

      define :list_stripe_connections_of_account,
        action: :of_stripe_account,
        args: [:stripe_account_id]
    end

    resource StripePayment do
      define :record_stripe_payment, action: :record
      define :list_stripe_payments, action: :list
      define :get_stripe_payment, action: :read, get_by: [:id]
      define :request_stripe_invoice, action: :request_invoice
    end

    resource Firmowid.Invoicing.StripeRefund do
      define :record_stripe_refund, action: :record
      define :list_stripe_refunds, action: :list
      define :reopen_stripe_refunds, action: :reopen
    end

    resource Firmowid.Invoicing.SkippedCounterpartySuggestion do
      define :list_skipped_counterparty_suggestions, action: :read
      define :skip_counterparty_suggestion, action: :skip, args: [:group_key]
      define :unskip_counterparty_suggestion, action: :unskip
    end

    resource Counterparty do
      define :list_counterparties, action: :list
      define :get_counterparty, action: :by_id, args: [:id]
      define :create_counterparty, action: :create
      define :update_counterparty, action: :update
      define :record_counterparty_vat_id_check, action: :record_vat_id_check
      define :record_counterparty_website, action: :record_website
      define :archive_counterparty, action: :archive
      define :unarchive_counterparty, action: :unarchive
    end

    resource CostInvoice do
      define :list_cost_invoices, action: :list
      define :get_cost_invoice, action: :by_id, args: [:id]
      define :get_cost_invoice_by_blob_id, action: :read, get_by: [:blob_id]
      define :add_cost_invoice_from_file, action: :add_from_file, args: [:file]
      define :toggle_cost_invoice_skip, action: :toggle_skip
      define :settle_cost_invoice_history, action: :settle_history, args: [:skip]
      define :destroy_cost_invoice, action: :destroy

      define :link_cost_invoice_counterparty,
        action: :link_counterparty,
        args: [:counterparty_id]

      define :connect_cost_invoice_transactions,
        action: :connect_transactions,
        args: [:transaction_ids]

      define :disconnect_cost_invoice_transactions,
        action: :disconnect_transactions,
        args: [:transaction_ids]

      define :disconnect_all_cost_invoice_transactions,
        action: :disconnect_all_transactions

      define :suggest_cost_invoice_transactions,
        action: :transaction_suggestions,
        args: [:invoice_id]

      define :get_cost_invoice_by_ksef_number,
        action: :read,
        get_by: [:ksef_number],
        not_found_error?: false
    end

    resource Firmowid.Invoicing.KsefInvoiceDigest
    resource Firmowid.Invoicing.KsefInvoiceDigestItem

    resource SalesInvoice do
      define :list_sales_invoices, action: :list
      define :get_sales_invoice, action: :by_id, args: [:id]
      define :get_sales_invoice_by_external_id, action: :by_external_id, args: [:external_id]
      define :draft_sales_invoice, action: :draft
      define :issue_sales_invoice, action: :issue
      define :issue_sales_invoice_from_api, action: :issue_from_api
      define :correct_sales_invoice, action: :correct
      define :import_sales_invoice_from_ksef, action: :import_from_ksef
      define :revise_sales_invoice_draft, action: :revise
      define :finalize_sales_invoice_draft, action: :finalize
      define :preview_sales_invoice, action: :preview_invoice
      define :preview_sales_invoice_correction, action: :preview_correction

      define :link_sales_invoice_counterparty,
        action: :link_counterparty,
        args: [:counterparty_id]

      define :destroy_sales_invoice, action: :destroy
      define :toggle_sales_invoice_skip, action: :toggle_skip
      define :settle_sales_invoice_history, action: :settle_history, args: [:skip]

      define :start_sales_invoice_ksef_submission, action: :start_ksef_submission
      define :record_sales_invoice_ksef_submission, action: :record_ksef_submission
      define :confirm_sales_invoice_in_ksef, action: :confirm_in_ksef

      define :connect_sales_invoice_transactions,
        action: :connect_transactions,
        args: [:transaction_ids]

      define :disconnect_sales_invoice_transactions,
        action: :disconnect_transactions,
        args: [:transaction_ids]

      define :disconnect_all_sales_invoice_transactions,
        action: :disconnect_all_transactions

      define :suggest_sales_invoice_transactions,
        action: :transaction_suggestions,
        args: [:invoice_id]
    end

    resource Firmowid.Invoicing.SalesInvoiceTransaction
    resource Firmowid.Invoicing.SalesInvoiceExpectedTransaction
    resource Firmowid.Invoicing.CostInvoiceTransaction
    resource Firmowid.Invoicing.SalesInvoiceItem
    resource Firmowid.Invoicing.SalesInvoiceSettlementEntry
    resource Firmowid.Invoicing.SalesInvoiceThirdParty

    resource Firmowid.Invoicing.SalesInvoiceCorrectionShare

    resource Firmowid.Invoicing.CounterpartyThirdParty do
      define :list_counterparty_third_parties, action: :list
      define :create_counterparty_third_party, action: :create
      define :update_counterparty_third_party, action: :update
      define :destroy_counterparty_third_party, action: :destroy
    end

    resource Firmowid.Invoicing.WizardState.Item

    resource Firmowid.Invoicing.WizardState do
      define :list_wizard_states, action: :read
      define :get_wizard_state, action: :read, get_by: [:id]
      define :reset_wizard_state_bank_account, action: :reset_bank_account
      define :list_abandoned_wizard_states, action: :abandoned
      define :expunge_wizard_states, action: :expunge
    end

    resource SkippedKsefSalesInvoice do
      define :list_skipped_ksef_sales_invoices, action: :list
      define :record_skipped_ksef_sales_invoice, action: :record
    end

    resource Firmowid.Invoicing.SalesInvoiceEmailDelivery do
      define :enqueue_sales_invoice_email,
        action: :enqueue_for_sales_invoice,
        args: [:sales_invoice_id, :delivery_type]
    end
  end

  authorization do
    authorize :by_default
    require_actor? true
  end

  @doc """
  Disconnects a transaction from every linked sales and cost invoice atomically.
  """
  @spec disconnect_transaction_from_all_invoices(Transaction.t(), Scope.t()) ::
          {:ok, Transaction.t()} | {:error, term()}
  def disconnect_transaction_from_all_invoices(%Transaction{id: transaction_id} = transaction, scope) do
    Ash.transact(
      [Transaction, CostInvoice, SalesInvoice],
      fn ->
        with {:ok, loaded_transaction} <-
               load_transaction_with_linked_invoices(transaction_id, scope),
             {:ok, _results} <-
               disconnect_transaction_from_sales_invoices(loaded_transaction, scope),
             {:ok, _results} <-
               disconnect_transaction_from_cost_invoices(loaded_transaction, scope) do
          transaction
        end
      end,
      tenant: scope.tenant
    )
  end

  @doc """
  Connects the transaction to the given invoices, `{:cost | :sales, id}` each, all or none: when one of
  them cannot be connected (the transaction was matched to something else meanwhile, or the actor
  may not), none stays connected.
  """
  @spec connect_transaction_to_invoices(Ash.UUID.t(), [{:cost | :sales, Ash.UUID.t()}], Scope.t()) ::
          {:ok, [struct()]} | {:error, term()}
  def connect_transaction_to_invoices(transaction_id, invoice_refs, scope) do
    Ash.transact(
      [Transaction, CostInvoice, SalesInvoice],
      fn -> reduce_invoices(invoice_refs, &connect_invoice(&1, transaction_id, scope)) end,
      tenant: scope.tenant
    )
  end

  defp connect_invoice({:cost, id}, transaction_id, scope) do
    with {:ok, invoice} <- get_cost_invoice(id, scope: scope) do
      connect_cost_invoice_transactions(invoice, [transaction_id], scope: scope)
    end
  end

  defp connect_invoice({:sales, id}, transaction_id, scope) do
    with {:ok, invoice} <- get_sales_invoice(id, scope: scope) do
      connect_sales_invoice_transactions(invoice, [transaction_id], scope: scope)
    end
  end

  @doc """
  Auto-connects transactions to a cost invoice and records auto-match metadata.
  """
  @spec connect_cost_invoice_transactions_auto_match!(
          struct(),
          [Ash.UUID.t()],
          float(),
          Scope.t()
        ) ::
          struct()
  def connect_cost_invoice_transactions_auto_match!(cost_invoice, transaction_ids, confidence_score, scope) do
    connect_cost_invoice_transactions!(cost_invoice, transaction_ids,
      scope: scope,
      context: auto_match_context(confidence_score)
    )
  end

  @doc """
  Auto-connects transactions to a sales invoice and records auto-match metadata.
  """
  @spec connect_sales_invoice_transactions_auto_match!(
          struct(),
          [Ash.UUID.t()],
          float(),
          Scope.t()
        ) ::
          struct()
  def connect_sales_invoice_transactions_auto_match!(sales_invoice, transaction_ids, confidence_score, scope) do
    connect_sales_invoice_transactions!(sales_invoice, transaction_ids,
      scope: scope,
      context: auto_match_context(confidence_score)
    )
  end

  defp auto_match_context(confidence_score) do
    %{ash_events_metadata: %{confidence_score: confidence_score, source: :auto_match}}
  end

  defp load_transaction_with_linked_invoices(transaction_id, scope) do
    Finances.get_transaction(transaction_id,
      load: [:sales_invoices, :cost_invoices],
      scope: scope
    )
  end

  defp disconnect_transaction_from_sales_invoices(transaction, scope) do
    reduce_invoices(transaction.sales_invoices, fn invoice ->
      disconnect_sales_invoice_transactions(invoice, [transaction.id], scope: scope)
    end)
  end

  defp disconnect_transaction_from_cost_invoices(transaction, scope) do
    reduce_invoices(transaction.cost_invoices, fn invoice ->
      disconnect_cost_invoice_transactions(invoice, [transaction.id], scope: scope)
    end)
  end

  defp reduce_invoices(invoices, callback) do
    Enum.reduce_while(invoices, {:ok, []}, fn invoice, {:ok, results} ->
      case callback.(invoice) do
        {:ok, result} -> {:cont, {:ok, [result | results]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  @doc """
  Returns the most recent KSeF permanent storage date across the organization's cost
  or sales invoices, or `nil` if none exist.
  """
  @spec last_ksef_permanent_storage_date(CostInvoice | SalesInvoice, Ash.UUID.t()) ::
          NaiveDateTime.t() | nil
  def last_ksef_permanent_storage_date(resource, org_id) do
    actor = %SystemActor{org_id: org_id, role: ksef_import_role(resource)}
    scope = %Scope{actor: actor, tenant: org_id}

    %{last_date: date} =
      Ash.aggregate!(
        resource,
        {:last_date, :max, field: :ksef_permanent_storage_date},
        scope: scope
      )

    date
  end

  # ── Orchestration functions ──────────────────────────────────────────
  @doc """
  Returns the KSeF permanent storage date of the organization's oldest sales invoice an
  import skipped and no later import recorded, or `nil` if there is none.
  """
  @spec oldest_skipped_ksef_sales_invoice_date(Ash.UUID.t()) :: NaiveDateTime.t() | nil
  def oldest_skipped_ksef_sales_invoice_date(org_id) do
    actor = %SystemActor{org_id: org_id, role: :sales_invoice_processor}

    %{first_date: date} =
      Ash.aggregate!(
        SkippedKsefSalesInvoice,
        {:first_date, :min, field: :ksef_permanent_storage_date},
        scope: %Scope{actor: actor, tenant: org_id}
      )

    date
  end

  defp ksef_import_role(CostInvoice), do: :ksef_session
  defp ksef_import_role(SalesInvoice), do: :sales_invoice_processor

  @doc """
  Creates a cost invoice from metadata extracted from an uploaded document.

  A KSeF number read from the document is not trusted as the invoice's identity; it
  only detects an invoice already imported from KSeF. That document is then skipped
  with `{:error, {:duplicate_ksef_invoice, id}}` instead of duplicating the KSeF record.

  The `:create` action emits `cost_invoice_created`, which matches the invoice
  to bank transactions in a job committed together with the invoice.
  """
  @spec create_cost_invoice_from_document(map()) ::
          {:ok, CostInvoice.t()}
          | {:error, {:duplicate_ksef_invoice, Ash.UUID.t()}}
          | {:error, term()}
  def create_cost_invoice_from_document(extracted_metadata) do
    {ksef_number, metadata} = Map.pop(extracted_metadata, "ksef_number")
    {organization_id, metadata} = Map.pop!(metadata, "organization_id")
    scope = cost_invoice_processor_scope(organization_id)

    case ksef_number && get_cost_invoice_by_ksef_number(ksef_number, scope: scope) do
      {:ok, %CostInvoice{id: existing_id}} -> {:error, {:duplicate_ksef_invoice, existing_id}}
      {:error, error} -> {:error, error}
      _no_ksef_invoice -> CostInvoice.create(metadata, scope: scope)
    end
  end

  @doc """
  Creates a cost invoice from a KSeF import, leaving the seller display name and
  description to background jobs.
  """
  @spec create_cost_invoice_from_ksef(map()) :: {:ok, CostInvoice.t()} | {:error, term()}
  def create_cost_invoice_from_ksef(extracted_metadata) do
    {organization_id, metadata} = Map.pop!(extracted_metadata, :organization_id)
    CostInvoice.create_from_ksef(metadata, scope: cost_invoice_processor_scope(organization_id))
  end

  defp cost_invoice_processor_scope(organization_id) do
    %Scope{
      actor: %SystemActor{org_id: organization_id, role: :cost_invoice_processor},
      tenant: organization_id
    }
  end

  @doc """
  Fetches the KSeF FA(3) XML for a cost invoice missing a blob, creates a blob
  from it, and attaches it to the invoice.
  """
  # sobelow_skip ["Traversal.FileModule"]
  # Path comes from Briefly.create/1 (OS-managed temp directory), not user input.
  @spec hydrate_invoice_with_fa3_blob(struct()) :: struct()
  def hydrate_invoice_with_fa3_blob(%{ksef_number: ksef_number, blob_id: blob_id} = invoice)
      when not is_nil(ksef_number) and is_nil(blob_id) do
    org_id = invoice.organization_id
    actor = %SystemActor{org_id: org_id, role: :cost_invoice_processor}
    scope = %Scope{actor: actor, tenant: org_id}
    opts = [scope: scope]

    with {:ok, xml} <- Ksef.get_invoice_xml_by_ksef_number(ksef_number, org_id),
         {:ok, path} <- Briefly.create(extname: ".xml"),
         :ok <- File.write(path, xml),
         {:ok, blob} <-
           Blobs.create_blob(path, "application/xml", "#{ksef_number}.xml", opts) do
      try do
        invoice
        |> Ash.Changeset.for_update(:update_blob_id, %{blob_id: blob.id}, opts)
        |> Ash.update!()

        # Return with blob loaded
        Ash.load!(invoice, [blob: [:url]], opts)
      rescue
        error ->
          Blobs.destroy_blob!(blob, opts)
          reraise error, __STACKTRACE__
      end
    else
      {:error, reason} ->
        FailureReporter.report(reason, :ksef_document, org_id, invoice.id)
        invoice
    end
  end

  # ── Cost invoice orchestration ──────────────────────────────────────

  def hydrate_invoice_with_fa3_blob(invoice), do: invoice

  @doc """
  Returns the organization's logo URL for the given organization ID.
  """
  @spec get_logo_url(Ash.UUID.t(), keyword()) :: String.t() | nil
  def get_logo_url(organization_id, opts \\ [])

  def get_logo_url(organization_id, opts) when is_binary(organization_id) do
    ash_opts = Keyword.take(opts, [:scope])

    organization =
      organization_id
      |> Core.get_organization!(ash_opts)
      |> Ash.load!([avatar_blob: [:url]], Keyword.put(ash_opts, :tenant, organization_id))

    case organization.avatar_blob do
      %{url: url} -> url
      _ -> nil
    end
  end

  def get_logo_url(_organization_id, _opts), do: nil

  @doc """
  Whether the organization's invoices carry Firmowid's logo and link. A company may
  leave them off only while its plan includes `:unbranded_invoices`; after a move to
  a lower plan they come back, and the choice applies again after a move up.
  """
  @spec firmowid_branding?(%{
          required(:billing_plan) => PlanCatalog.plan(),
          required(:hide_firmowid_branding) => boolean(),
          optional(atom()) => term()
        }) :: boolean()
  def firmowid_branding?(%{billing_plan: plan, hide_firmowid_branding: hide?}) do
    not (hide? and PlanCatalog.includes?(plan, :unbranded_invoices))
  end

  @doc """
  Whether clients get reminders about the organization's overdue invoices: only while its
  plan includes `:payment_reminders` and the company has not turned them off. The choice
  is kept on a lower plan and applies again after a move up.
  """
  @spec payment_reminders?(%{
          required(:billing_plan) => PlanCatalog.plan(),
          required(:payment_reminders_enabled) => boolean(),
          optional(atom()) => term()
        }) :: boolean()
  def payment_reminders?(%{billing_plan: plan, payment_reminders_enabled: enabled?}) do
    enabled? and PlanCatalog.includes?(plan, :payment_reminders)
  end

  @doc """
  Returns a map of `{format, series}` => next invoice number for every
  numbering sequence worth suggesting on `date`.

  Always includes the monthly `NN/MM/YYYY` and `NN/MM/YYYY/A`, the yearly
  `N/YYYY` and, when the organization name yields initials, the yearly
  `INITIALS/N/YYYY` (see `Numbering.organization_initials/1`), plus every
  monthly series already used by the organization's invoices (such as `FK`).
  Yearly prefixes other than the current initials are not suggested, because a
  number like `ABC/10/2026` may equally be a monthly one. Computes suggestions
  from scoped invoice numbers without per-series database reads.
  """
  @spec get_next_numbers_for_series(Date.t(), keyword(), keyword()) :: %{
          {:monthly | :yearly, String.t() | nil} => String.t()
        }
  def get_next_numbers_for_series(date, opts, extra_opts \\ []) do
    all_numbers = Numbering.read_all_invoice_numbers(opts)

    available_numbers =
      case extra_opts[:omit_invoice_id] do
        nil -> all_numbers
        id -> Numbering.read_all_invoice_numbers(opts, id)
      end

    existing_monthly_sequences =
      all_numbers
      |> Enum.map(&Numbering.parse_invoice_number/1)
      |> Enum.flat_map(fn
        {:ok, %{format: :monthly, series: series}} -> [{:monthly, series}]
        _yearly_or_unparsed -> []
      end)

    initials_sequences =
      case opts |> organization_name() |> Numbering.organization_initials() do
        nil -> []
        initials -> [{:yearly, initials}]
      end

    sequences =
      Enum.uniq(
        [{:monthly, nil}, {:monthly, "A"}, {:yearly, nil}] ++
          initials_sequences ++ existing_monthly_sequences
      )

    # ── Logo, currency and numbering ────────────────────────────────────

    Numbering.next_numbers(available_numbers, date, sequences)
  end

  # Callers pass either `scope:` or the `actor:`/`tenant:` options of an action context.
  defp organization_name(opts) do
    tenant =
      case Keyword.fetch(opts, :scope) do
        {:ok, scope} -> Ash.Scope.to_opts(scope)[:tenant]
        :error -> Keyword.fetch!(opts, :tenant)
      end

    Core.get_organization!(tenant, opts).name
  end
end
