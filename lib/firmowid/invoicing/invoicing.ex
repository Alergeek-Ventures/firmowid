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
  alias Firmowid.Invoicing.Changes.ReleaseOverpaidAmount
  alias Firmowid.Invoicing.Changes.ValidateTransactionAvailability
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.CounterpartyThirdParty
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.FailureReporter
  alias Firmowid.Invoicing.KsefInvoiceDigest
  alias Firmowid.Invoicing.PaymentProposals
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.Numbering
  alias Firmowid.Invoicing.SkippedKsefCostInvoice
  alias Firmowid.Invoicing.SkippedKsefSalesInvoice
  alias Firmowid.Invoicing.StripeConnection
  alias Firmowid.Invoicing.StripePayment
  alias Firmowid.Invoicing.StripeRefund
  alias Firmowid.Invoicing.TransferCheck
  alias Firmowid.Ksef
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @ksef_submission_fields [
    :id,
    :invoice_number,
    :session_reference,
    :submitted_at,
    :finished_at,
    :outcome,
    :will_retry,
    :error_code,
    :error_description,
    :error_details,
    :duplicate_of_ksef_number
  ]

  # Said by every pro forma tool, so a model that reads one of them alone does not take it for an invoice.
  @not_an_invoice "A pro forma is not an invoice: it never goes to KSeF and counts towards neither sales nor taxes. "

  # Said by the expected invoice tools for the same reason.
  @only_expected "An expected invoice is a forecast, not an invoice: it has no number, is not in KSeF and must never " <>
                   "be added to sales, revenue or taxes. "

  tools do
    tool :list_sales_invoices, SalesInvoice, :list do
      annotations title: "List sales invoices",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List sales invoices as data for questions, summaries, analysis and tables in the conversation." <>
                    " First check get_ksef_connection_status and propose connection if needed; stored invoices remain readable without it and may be out of date. Results belong to the authenticated organization. An absent invoice_number identifies a draft. Each invoice is listed once, with its corrections folded in: sum effective_amount, the gross total after corrections, while amount is the total stated on the invoice itself; effective_due_date is the due date and effective_counterparty_id the buyer's counterparty after corrections. Ask for kind kor to list corrections as documents of their own, also to find a correction by its number. effective_amount_due is what the buyer pays after corrections: the gross total plus the invoice's charges and minus its deductions (FA(3) Rozliczenie). outstanding_amount is what is left of it after the linked transfers: zero once paid, less than effective_amount_due when paid in part, so sum it for what clients still owe. It ignores skipping and is absent for a member who only issues invoices. Use after/before keyset cursors with the same filters to navigate pages."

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
        :margin_scheme,
        :corrected_invoice_id
      ]

      load [
        :amount,
        :effective_amount,
        :effective_amount_due,
        :outstanding_amount,
        :effective_due_date,
        :effective_counterparty_id,
        :ksef_submission_status
      ]
    end

    tool :list_pro_formas, ProFormaInvoice, :list do
      annotations title: "List pro formas",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the pro formas the company issued, the newest first. " <>
                    @not_an_invoice <>
                    "Never add its amount to sales or revenue. amount is what the buyer is asked to pay. " <>
                    "sales_invoice_id is the VAT invoice made from the pro forma, left out while there is none. " <>
                    "Whether a pro forma was paid is not stored. Use limit and offset to navigate pages."

      action_parameters [:limit, :offset]

      select [
        :id,
        :number,
        :issue_date,
        :due_date,
        :amount,
        :currency,
        :counterparty_id,
        # MCP privacy redacts an individual's buyer_id, which it recognizes by buyer_type
        :buyer_type,
        :buyer_id,
        :buyer_full_name,
        :buyer_given_name,
        :buyer_surname,
        :buyer_display_name,
        :sales_invoice_id
      ]
    end

    tool :get_pro_forma, ProFormaInvoice, :read do
      annotations title: "Get pro forma",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Read one issued pro forma with its lines, buyer, payment details and totals. " <>
                    @not_an_invoice <>
                    "An issued pro forma never changes. sales_invoice_id is the VAT invoice made from it, left " <>
                    "out while there is none. This tool changes nothing."

      get_by [:id]
      action_parameters []

      select [
        :id,
        :number,
        :invoice_type,
        :issue_date,
        :due_date,
        :payment_method,
        :currency,
        :amount,
        :is_reverse_charge,
        :is_cash_account,
        :vat_exemption_type,
        :vat_exemption_basis,
        :invoice_note,
        :seller_display_name,
        :seller_nip,
        :seller_account_number,
        :counterparty_id,
        :buyer_type,
        :buyer_id,
        :buyer_full_name,
        :buyer_given_name,
        :buyer_surname,
        :buyer_display_name,
        :buyer_address,
        :buyer_country,
        :buyer_email,
        :items,
        :settlement_entries,
        :third_parties,
        :sales_invoice_id
      ]

      load [:totals, :internal_note]
    end

    tool :preview_pro_forma, ProFormaInvoice, :preview do
      annotations title: "Preview pro forma",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Validate a pro forma's data and open the mandatory user confirmation widget. " <>
                    @not_an_invoice <>
                    "It asks the buyer to pay, and needs no KSeF connection. Creates nothing: the user selects a " <>
                    "number and confirms issuance inside the widget. Put the fields in pro_forma. Required: " <>
                    "buyer_type, buyer_full_name (or given name and surname), buyer_id (tax ID) for companies, " <>
                    "buyer_address, due_date and sales_invoice_items with name, quantity, unit, net unit_price and " <>
                    "vat_rate such as \"23\". It has no sale date. Seller details, today's issue date, PLN, Poland and " <>
                    "payment by transfer to the organization's default account for the currency are filled in when omitted."

      load [
        :amount,
        :net_value,
        :vat_value,
        :gross_value,
        sales_invoice_items: [:net_value, :vat_value, :gross_value]
      ]
    end

    # Only the public API exposes it (`Firmowid.AiTools.api/0`), without anyone confirming it.
    tool :issue_pro_forma, ProFormaInvoice, :issue_from_input do
      annotations title: "Issue pro forma",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Issue a pro forma at once, with the data preview_pro_forma describes. " <>
                    @not_an_invoice <>
                    "Without number it gets the next free one in the pro formas' own sequence. A number already in " <>
                    "use is refused, so give your own to make a repeated request safe. An issued pro forma never " <>
                    "changes. It is not e-mailed to the buyer."
    end

    tool :create_invoice_draft_from_pro_forma, ProFormaInvoice, :create_invoice_draft do
      annotations title: "Save invoice draft from a pro forma",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Save a VAT invoice draft with the buyer, lines and payment details of a pro forma, only when the " <>
                    "user asks for it, usually once the buyer has paid. " <>
                    @not_an_invoice <>
                    "The draft is an unnumbered invoice and is not issued: to issue it, call preview_sales_invoice " <>
                    "with its id as invoice_id. One pro forma gets one invoice, so a pro forma with a " <>
                    "sales_invoice_id is refused; deleting the draft makes another possible. Ask the user for sale_date. " <>
                    "A pro forma has no GTU codes or annex 15 marks: when the invoice needs them, or is an advance " <>
                    "invoice for a payment received in full before the sale, change the draft with " <>
                    "update_sales_invoice_draft."

      load [:amount, sales_invoice_items: [:net_value, :vat_value, :gross_value]]
    end

    tool :list_expected_invoices, ExpectedInvoice, :list do
      annotations title: "List expected invoices",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the sales invoices the company expects to issue later, the earliest planned day first. " <>
                    @only_expected <>
                    "amount is what the buyer will be asked to pay. Pass open: true for those still to be issued. " <>
                    "sales_invoice_id is the invoice made from it, left out while there is none, and skipped_at " <>
                    "tells that a person decided not to issue it. Use limit and offset to navigate pages."

      action_parameters [:limit, :offset]
      # An aggregate, such as the lowest buyer_id, would carry a person's ID past MCP privacy.
      filterable_fields []
      sortable_fields []
      aggregatable_fields []

      select [
        :id,
        :issue_date,
        :payment_days,
        :amount,
        :currency,
        :counterparty_id,
        # MCP privacy redacts an individual's buyer_id, which it recognizes by buyer_type
        :buyer_type,
        :buyer_id,
        :buyer_full_name,
        :buyer_given_name,
        :buyer_surname,
        :buyer_display_name,
        :items,
        :skipped_at,
        :sales_invoice_id,
        :recurring_invoice_id,
        :edited_at
      ]
    end

    tool :create_expected_invoice, ExpectedInvoice, :create do
      annotations title: "Add expected invoice",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Save one sales invoice the company will issue on a later day, such as one stage of a contract. " <>
                    @only_expected <>
                    "It shows in the invoice list as a forecast in the month of issue_date. Each call saves one, so " <>
                    "for a contract with six invoices make six calls in the same plan, each with its own issue_date, " <>
                    "item names and prices. Put the fields in expected_invoice. Required: issue_date, payment_days, " <>
                    "buyer_type, buyer_full_name (or given name and surname), buyer_id (tax ID) for companies, " <>
                    "buyer_address and sales_invoice_items with name, quantity, unit, net unit_price and vat_rate " <>
                    "such as \"23\". PLN, Poland and payment by transfer are filled in when omitted."

      select [:id, :issue_date, :payment_days, :amount]
    end

    tool :update_expected_invoice, ExpectedInvoice, :update do
      annotations title: "Change expected invoice",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Change one expected invoice that is still to be issued; the others stay as they are. " <>
                    "Leave a field null to keep it. sales_invoice_items replace all the saved lines, so pass every line. " <>
                    "For another buyer pass all their details, as nothing of the previous one is kept."

      select [:id, :issue_date, :payment_days, :amount]
    end

    tool :skip_expected_invoice, ExpectedInvoice, :skip do
      annotations title: "Skip expected invoice",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Mark that an expected invoice will not be issued, when the user says so. It leaves the invoice " <>
                    "list but stays saved. Use delete_expected_invoice only for one added by mistake."

      select [:id, :skipped_at]
    end

    tool :delete_expected_invoice, ExpectedInvoice, :destroy do
      annotations title: "Delete expected invoice",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Delete an expected invoice added by mistake. An invoice already made from it stays."
    end

    tool :create_invoice_draft_from_expected_invoice, ExpectedInvoice, :create_invoice_draft do
      annotations title: "Save invoice draft from an expected invoice",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Save a VAT invoice draft with the buyer, lines and payment details of an expected invoice, only " <>
                    "when the user asks to issue it. The draft has no number and is not issued: to issue it, call " <>
                    "preview_sales_invoice with its id as invoice_id. The sale date is the planned day, or today when " <>
                    "that day is still ahead, and the payment term counts from today. One expected invoice gets one " <>
                    "invoice; deleting the draft makes another possible."

      load [:amount, sales_invoice_items: [:net_value, :vat_value, :gross_value]]
    end

    tool :list_cost_invoices, CostInvoice, :list do
      annotations title: "List cost invoices",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List cost invoices as data for questions, summaries, analysis and tables in the conversation." <>
                    " First check get_ksef_connection_status and propose connection if needed; stored invoices remain readable without it and may be out of date. Results belong to the authenticated organization and retain signed Money amounts. effective_amount includes correction deltas; with merge_corrections sum it instead of amount. outstanding_amount is what is left to pay, without a minus: zero once paid, less than the invoice's amount when paid in part, and it ignores skipping. A positive amount is a refund the seller owes; on a vat, upr or zal invoice it does not say what the purchase cost, so in a sum of costs count only effective_amount minus amount (its corrections) and mention it. description says in a few words what was bought; for the lines, VAT and payment details of one invoice pass its id to get_cost_invoice. Use after/before keyset cursors with the same filters to navigate pages."

      action_parameters [:limit]

      select [
        :id,
        :invoice_identifier,
        :issue_date,
        :due_date,
        :seller,
        :seller_display_name,
        :amount,
        :description,
        :internal_note,
        :ksef_number,
        :invoice_type
      ]

      load [:effective_amount, :outstanding_amount]
    end

    tool :list_payables, CostInvoice, :list_payables do
      annotations title: "List what to pay",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Answer what the company has to pay to its suppliers now or in the coming days (7 by default): " <>
                    "each open cost invoice with the seller, account, amount left to pay (write it without a minus), " <>
                    "transfer title (ready to copy, no prepare_transfers needed) and due date, and totals per " <>
                    "currency. Say every warning except compare_with_document before the invoices, in a sentence of " <>
                    "its own, as a table row may cut it off: account_changed (the seller's earlier invoice, or this " <>
                    "one before a correction, gave previous_account; confirm the new one with the seller by phone " <>
                    "before paying), other_copy_paid (the same invoice is in Firmowid twice and the other copy is " <>
                    "already paid: do not pay it again, and it is not in totals), factor_account (the account is of " <>
                    "a factoring company, so the transfer goes to it and not to the seller), partly_paid (a part was " <>
                    "paid already, and amount is the rest: pay all of it), added_twice " <>
                    "(the same invoice is in Firmowid twice: pay it once), split_payment (pay with the split payment " <>
                    "mechanism), and any other one (something is wrong with the account, the seller or the amount: " <>
                    "check it on the invoice before paying). Say compare_with_document once for all (read from a " <>
                    "file, or it is not known whether it needs split payment). When the user asks for transfer " <>
                    "details, write for each invoice its account, title and account_swift exactly, each on its own " <>
                    "line and not in a table; leave account_swift out when null. unconfirmed means that the due date " <>
                    "has passed and Firmowid sees no transfer: say that the payment is not confirmed, never that the " <>
                    "company is in arrears, and name bank_fetched_on, as a later transfer is not visible. When " <>
                    "bank_connected is false or bank_fetched_on is null say plainly that Firmowid cannot know what " <>
                    "is already paid. ksef_fetched_on tells how recent the invoices are. Give " <>
                    "older_unconfirmed_count as one number, without a list. transfers_url is the page that makes one " <>
                    "file of domestic PLN transfers for the bank. Taxes, ZUS, salaries and invoices paid by card or " <>
                    "in cash, or paid before they were issued, are not here. Pays nothing and changes nothing."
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

    tool :get_cost_invoice, CostInvoice, :read do
      annotations title: "Get cost invoice",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Read one cost invoice: what was bought, its lines, VAT, the seller, how and to which account it is " <>
                    "paid, and its corrections. Take the id from list_cost_invoices. internal_note, when set, is " <>
                    "the user's own text about it and goes before description. " <>
                    "amount is what the document leaves to pay: negative for a cost, positive on a correction that " <>
                    "lowers it and on an invoice whose advances or earlier overpayment exceed it, which the seller " <>
                    "refunds. vat_amount is in PLN, positive on an invoice and negative on a correction that lowers it. " <>
                    "The effective_ fields count in the linked corrections, for the amount " <>
                    "only those in the same currency; amount, vat_amount, description and items_list are the " <>
                    "document's own. When original_invoice is present, this is a linked correction: read the state " <>
                    "after it, also of the payment, from that invoice. " <>
                    "items_list is empty when the lines were not recorded; then answer from description and say so. " <>
                    "price is a unit price, net from KSeF, net or gross from a file, and may be missing, so never add " <>
                    "the lines up. A correction's lines may give the same item before and after the change. " <>
                    "outstanding_amount is what is left to pay, without a minus, after what the document says was paid " <>
                    "before the issue and the linked bank transactions; it ignores skipping. " <>
                    "reconciliation_status is matched when the linked transactions pay the invoice whole, skipped when " <>
                    "excluded from matching, else pending, also when it is paid in part. Pending does not mean unpaid: " <>
                    "a payment in cash or from an account not connected to Firmowid is not known. When invoice_source is document, the data was read from a " <>
                    "file automatically: tell the user to check the account number on the document before paying. " <>
                    "This tool changes nothing."

      get_by [:id]
      action_parameters []

      select [
        :id,
        :invoice_identifier,
        :invoice_type,
        :ksef_number,
        :issue_date,
        :amount,
        :vat_amount,
        :description,
        :items_list,
        :internal_note
      ]

      load [
        :effective_amount,
        :effective_sale_date,
        :effective_due_date,
        :effective_seller,
        :effective_seller_display_name,
        :effective_seller_nip,
        :effective_seller_address,
        :effective_payment_method,
        :effective_account_number,
        :effective_account_swift,
        :outstanding_amount,
        :reconciliation_status,
        :invoice_source,
        original_invoice: [:id, :invoice_identifier],
        correction_invoices: [
          :id,
          :invoice_identifier,
          :issue_date,
          :amount,
          :vat_amount,
          :description,
          :items_list
        ]
      ]

      load_strict? true
    end

    tool :preview_sales_invoice, SalesInvoice, :preview_invoice do
      annotations title: "Preview sales invoice",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Validate invoice data and open the mandatory user confirmation widget. " <>
                    "Creates nothing. The user selects a number and confirms issuance inside the widget; " <>
                    "an active KSeF connection is required to issue, except outside KSeF to a private person. Pass invoice_id to resume a saved draft, retaining its ID. " <>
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

      description "Return the next free sales invoice number for an issue date. Leave format and series out to continue " <>
                    "the organization's own numbering: the format chosen in its settings or that of its latest invoice. " <>
                    "buyer_type matters then, as private persons may have a numbering of their own. " <>
                    "format asks for monthly (NN/MM/YYYY) or yearly (N/YYYY) instead, with series as an optional " <>
                    "suffix or prefix such as A. Saves nothing."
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

    tool :copy_sales_invoice_to_draft, SalesInvoice, :copy_to_draft do
      annotations title: "Copy invoice to a draft",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Save a new draft like an existing sales invoice when the user asks for a similar one to issue later. " <>
                    "It copies the buyer, items, currency, payment method, notes and third parties as they are after the " <>
                    "invoice's corrections; a cancelled invoice as it was before the cancellation. A correction carries " <>
                    "no charges, deductions or advance kind, so the draft of a corrected invoice is a VAT invoice " <>
                    "without them; otherwise an advance invoice stays an advance. A collective correction is not " <>
                    "taken into account. The number and the payment are not copied. When the " <>
                    "counterparty's address has changed since, the draft takes the current one. Ask the user for " <>
                    "sale_date and due_date. To change anything else, use update_sales_invoice_draft once the draft is saved."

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

    tool :skip_cost_invoice, CostInvoice, :skip_for_matching do
      annotations title: "Skip cost invoice in matching",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Skip a cost invoice the user says was paid outside the connected bank accounts: in cash, by card or " <>
                    "from another account. Matching no longer looks for its payment and it leaves the inbox. Take the id from " <>
                    "list_cost_invoices; for several overdue costs in the inbox use skip_overdue_costs. Call it once per " <>
                    "invoice, all the calls together. An invoice matched with a payment must be unlinked first: never " <>
                    "propose both at once, and skip it only after the unlinking is done. One paid in part is skipped as it " <>
                    "is, when the rest was paid elsewhere. A correction is settled with the " <>
                    "invoice it corrects. Undo with restore_cost_invoice. Requires an accountant or administrator."

      select [:id, :invoice_identifier, :skip_invoicing]
    end

    tool :restore_cost_invoice, CostInvoice, :restore_for_matching do
      annotations title: "Restore skipped cost invoice",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Return a skipped cost invoice to payment matching when the user asks. Call it once per invoice. " <>
                    "Requires an accountant or administrator."

      select [:id, :invoice_identifier, :skip_invoicing]
    end

    tool :list_inbox_overdue_costs, CostInvoice, :list_in_inbox do
      annotations title: "List overdue costs in the inbox",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the overdue cost invoices that wait in the company's inbox (/skrzynka) to be paid, or, with " <>
                    "state skipped, those already skipped. Use it when the user says that costs were paid in cash, by " <>
                    "card or from an account Firmowid does not see. arrived_overdue marks the ones that reached Firmowid " <>
                    "long overdue, mostly with a KSeF import. A cost with a bank transfer that fits it is not " <>
                    "listed: suggest_cost_invoice_transactions shows that transfer. Requires an accountant or administrator."
    end

    tool :skip_overdue_costs, CostInvoice, :skip_in_inbox do
      annotations title: "Skip overdue costs",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Skip overdue costs paid outside the connected bank accounts, as skip_cost_invoice does for one " <>
                    "invoice: one, all of one seller or many, with the refs from list_inbox_overdue_costs, all in one " <>
                    "call. They count as settled outside Firmowid: they leave the inbox and matching no longer looks " <>
                    "for their transfers. A cost still to be paid must not be among them. Undo with " <>
                    "restore_skipped_costs. Requires an accountant or administrator."
    end

    tool :restore_skipped_costs, CostInvoice, :restore_skipped do
      annotations title: "Restore skipped costs",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Restore costs skipped with skip_overdue_costs when the user asks, with the same refs or those " <>
                    "from list_inbox_overdue_costs with state skipped, all in one call. That list also holds costs " <>
                    "skipped by hand or by Firmowid itself: restore only the ones the user means. The unpaid ones come back to " <>
                    "the inbox. Requires an accountant or administrator."
    end

    tool :skip_sales_invoice, SalesInvoice, :skip_for_matching do
      annotations title: "Skip sales invoice",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Skip an issued sales invoice settled outside the connected bank accounts, only when the user asks, " <>
                    "so that matching no longer looks for its payment and no reminder is sent. Call it once per " <>
                    "invoice; several calls share one approval. An invoice matched with a payment must be unlinked " <>
                    "first, in an approval of its own, and a correction is settled with the invoice it corrects. " <>
                    "Undo with restore_sales_invoice. Requires an accountant or administrator."

      select [:id, :invoice_number, :skip_invoicing]
    end

    tool :restore_sales_invoice, SalesInvoice, :restore_for_matching do
      annotations title: "Restore skipped sales invoice",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Return a skipped sales invoice to payment matching when the user asks. Call it once per invoice. " <>
                    "Requires an accountant or administrator."

      select [:id, :invoice_number, :skip_invoicing]
    end

    tool :delete_sales_invoice_draft, SalesInvoice, :discard_draft do
      annotations title: "Delete sales invoice draft",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Delete a saved sales invoice draft, one without invoice_number, only when the user asks. It cannot " <>
                    "be undone. An issued invoice is not deleted with this tool: it is changed or cancelled with a " <>
                    "correction. Call it once per draft."

      select [:id]
    end

    tool :create_sales_invoice_client_link, SalesInvoice, :create_client_link do
      annotations title: "Create client link",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Return the public link where the client opens an issued sales invoice without signing in, only when " <>
                    "the user asks for it. It creates the link when there is none and otherwise returns the same one. " <>
                    "An invoice and its corrections share one link. Give the user the url from the result; the tools " <>
                    "that read invoices do not return it."
    end

    tool :revoke_sales_invoice_client_link, SalesInvoice, :revoke_client_link do
      annotations title: "Turn off client link",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Turn off the public link of a sales invoice and its corrections, only when the user asks. It stops " <>
                    "working for everyone who has it, also in e-mails already sent; a link created later has another " <>
                    "address."
    end

    tool :create_sales_invoice_payment_reminder, SalesInvoice, :create_payment_reminder do
      annotations title: "Write payment reminder",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Write the message that asks the client to pay an overdue sales invoice, when the user wants to " <>
                    "remind the client. It is the text the inbox (/skrzynka) copies: the invoice, the amount, the " <>
                    "account, the transfer title and the public link, which it creates when there is none. Nothing " <>
                    "is sent: give the user the text from the result word for word to send on their own, as a Markdown " <>
                    "quote with a hard line break after every line. Requires an accountant or administrator."
    end

    tool :send_sales_invoice_email, SalesInvoice, :send_email do
      annotations title: "E-mail sales invoice",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: false,
                  open_world_hint: true

      description "E-mail an issued sales invoice to its buyer, with the PDF and the client link, only when the user " <>
                    "asks to send it. A collective correction goes without the link. Works for an invoice accepted by KSeF, issued offline or issued outside KSeF, " <>
                    "also when it was sent before; list_sales_invoice_email_deliveries tells whether it was. It " <>
                    "sends no reminder and no own text. The result means the e-mail is queued: whether it was " <>
                    "delivered to the mail provider is on the invoice page. Call it once per invoice. Limits keep " <>
                    "it from being used for spam; the refusal says which one applies, why, and when the invoice " <>
                    "can be sent again if it can, so tell the user that and offer the PDF or the client link instead."
    end

    tool :send_sales_invoice_payment_reminder, SalesInvoice, :send_payment_reminder do
      annotations title: "E-mail payment reminder",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: false,
                  open_world_hint: true

      description "E-mail a payment reminder for an overdue sales invoice to its buyer, for the amount left to " <>
                    "pay, when the user asks to remind the client or to send a reminder. For the text alone use " <>
                    "create_sales_invoice_payment_reminder. It refuses an invoice that is not waiting for an " <>
                    "overdue payment, another address than the buyer's, and a second reminder to the same " <>
                    "address on the same day. The result means the e-mail is queued: whether it was delivered " <>
                    "to the mail provider is on the invoice page. Call it once per invoice. Limits keep it " <>
                    "from being used for spam; the refusal says which one applies, why, and when the invoice " <>
                    "can be sent again if it can, so tell the user that and offer the PDF or the client link instead."
    end

    tool :delete_cost_invoice, CostInvoice, :destroy do
      annotations title: "Delete cost invoice",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Delete a cost invoice read from an uploaded file, together with that file, only when the user asks. " <>
                    "It cannot be undone and unlinks the invoice's payments. An invoice from KSeF cannot be deleted; " <>
                    "offer skip_cost_invoice instead. Call it once per invoice. Requires an administrator."

      select [:id, :invoice_identifier]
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

    tool :prepare_transfers, TransferCheck, :prepare do
      annotations title: "Prepare transfer titles",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: true

      description "Prepare the titles of bank transfers that pay invoices from Polish sellers, and check the KSeF number and the seller's VAT status. " <>
                    "Use it when the user wants to pay an invoice or asks what to write as the transfer title. " <>
                    "Read the details from the photo, the PDF or the user's words exactly; never make up or complete a number. " <>
                    "Give transfer_title for each invoice ready to copy, then only what notes and payer_note say, in one sentence each. " <>
                    "It does not check the bank account: say so when the user asks about it, and never say that the transfer is safe. " <>
                    "It pays nothing and saves nothing."
    end

    tool :look_up_company, Counterparty, :look_up_company do
      annotations title: "Look up a company in the registers",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: true

      description "Read a Polish business's name, address, KRS and REGON numbers from KRS, CEIDG and GUS by NIP, before " <>
                    "adding it as a counterparty or to check a saved one. entries holds what each register states itself: " <>
                    "tell the user when they differ from each other, from the user's words or from the saved counterparty. " <>
                    "registers says found, absent or unavailable for each; unavailable means that register was not checked. " <>
                    "It takes up to half a minute. Changes nothing."
    end

    tool :create_counterparty, Counterparty, :create do
      annotations title: "Add a counterparty",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Add a client or seller to the organization's counterparties when the user asks for it. First search the " <>
                    "existing ones, archived too, by tax ID and by name, and tell the user about a possible duplicate; for a " <>
                    "Polish company take its details from look_up_company. country is a two-letter code. A Polish company needs " <>
                    "its NIP in tax_id, an internal_id or unit_of_id; an EU VAT number goes without its country prefix. A " <>
                    "private individual needs type individual, given_name and surname. A correspondence address is saved only with is_different_mail_address true. Invoices that " <>
                    "carry its number are linked to it automatically. Never guess details: leave out what is not known."

      select [:id, :type, :display_name, :full_name, :given_name, :surname, :tax_id, :country]
    end

    tool :edit_counterparty, Counterparty, :edit do
      annotations title: "Change a counterparty",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Change a saved counterparty's details when the user asks for it. List only the fields that change; a null " <>
                    "value clears its field. A correspondence address is saved only with is_different_mail_address \"true\". The " <>
                    "tax ID and country of a counterparty with invoices cannot change: it is archived and a new one added. " <>
                    "Issued invoices keep the details they were issued with."

      select [:id, :type, :display_name, :full_name, :given_name, :surname, :tax_id, :country]
    end

    tool :archive_counterparty, Counterparty, :archive do
      annotations title: "Archive a counterparty",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Move a counterparty to the archive when the user asks for it; unarchive_counterparty brings it back. Its " <>
                    "invoices stay linked. Deleting one or merging duplicates is done on its page in Firmowid. Requires an accountant or administrator."

      select [:id, :display_name, :full_name, :archived_at]
    end

    tool :unarchive_counterparty, Counterparty, :unarchive do
      annotations title: "Restore a counterparty",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Bring a counterparty back from the archive when the user asks for it. " <>
                    "Requires an accountant or administrator."

      select [:id, :display_name, :full_name, :archived_at]
    end

    tool :create_counterparty_third_party, CounterpartyThirdParty, :create do
      annotations title: "Add a third party to a buyer",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Make a saved counterparty (party_id) a third party of a buyer's (buyer_id) invoices in a role, when the " <>
                    "user asks for it. The invoice creator then suggests it for that buyer, with is_default true right under " <>
                    "the buyer; no invoice gets it on its own. Role recipient is only a branch or unit of the buyer; another " <>
                    "company that receives the goods or services is role other with role_description Odbiorca. Role other " <>
                    "needs role_description, and share in percent is only for co_buyer. Check " <>
                    "list_counterparty_third_parties first."

      select [:id, :buyer_id, :party_id, :role, :role_description, :share, :is_default]
    end

    tool :edit_counterparty_third_party, CounterpartyThirdParty, :edit do
      annotations title: "Change a buyer's third party",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Change the role, its description, the share or is_default of a buyer's third party when the user asks for " <>
                    "it; the roles mean what they do in create_counterparty_third_party. id is the relation's id from " <>
                    "list_counterparty_third_parties. List only the fields that change; a null value clears its field."

      select [:id, :buyer_id, :party_id, :role, :role_description, :share, :is_default]
    end

    tool :delete_counterparty_third_party, CounterpartyThirdParty, :destroy do
      annotations title: "Remove a buyer's third party",
                  read_only_hint: false,
                  destructive_hint: true,
                  idempotent_hint: false,
                  open_world_hint: false

      description "Stop suggesting a counterparty as a third party of a buyer's invoices, when the user asks for it. id is " <>
                    "the relation's id from list_counterparty_third_parties. Both counterparties and the invoices already " <>
                    "issued stay as they are."

      select [:id, :buyer_id, :party_id, :role]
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
                    "window) and pending transactions, best score first: those near the invoice's dates and amount, " <>
                    "those whose title names the invoice, even of another amount or booked months later, and those of " <>
                    "its exact amount booked up to 60 days before the issue date. The score only ranks candidates, so " <>
                    "a high one may have another amount; confirm the payer, amount, date and title before proposing a " <>
                    "match, and say when the amount differs. Pass an original invoice ID, not a correction. Changes nothing."
    end

    tool :calculate_late_payment_interest, SalesInvoice, :calculate_late_payment_interest do
      annotations title: "Calculate interest for late payment",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Work out, as of today, the statutory interest and compensation the company may claim for overdue " <>
                    "sales invoices to businesses that are unpaid or paid only in part. Call it before you write any demand for payment (wezwanie do " <>
                    "zapłaty) and whenever interest for late payment comes up, and give its amounts with the invoice's; " <>
                    "never use rates of your own. Get the invoices from list_sales_invoices with overdue_on today and pick the client's by the buyer's " <>
                    "name: query does not find an inflected Polish name. " <>
                    "Tell the user that by law they may demand it, in Polish in these words: zgodnie z prawem możesz " <>
                    "zażądać odsetek; never that they must or that the client owes it for certain. Legal basis: art. 7 or, for " <>
                    "a public body, art. 8 (interest) and art. 10 (compensation) of the act of 8 March 2013 on " <>
                    "counteracting excessive delays in commercial transactions (ustawa z 8 marca 2013 r. " <>
                    "o przeciwdziałaniu nadmiernym opóźnieniom w transakcjach handlowych, Dz.U. 2023 poz. 1790). It holds when " <>
                    "the goods or services were delivered, the buyer acts as a business or a public body, and the date on the " <>
                    "invoice is the agreed one; compensation belongs to a commercial transaction (art. 10 ust. 3), so when several invoices come from one " <>
                    "contract say that the user should check whether it is due for each. " <>
                    "Of an invoice paid in part, amount_due is what is still left, and late_payments lists the parts that came " <>
                    "late with the interest until the day each was booked; interest is all of it. Payments count toward the " <>
                    "invoice, not the interest first, which art. 451 § 1 of the Civil Code also lets the creditor choose. " <>
                    "What is paid means the transfers linked in Firmowid: before writing a demand for payment check " <>
                    "suggest_sales_invoice_transactions for each invoice and say how fresh the bank data in " <>
                    "bank_accounts is. When the user wants the letter, write it in the conversation to copy, addressed to " <>
                    "the client and without your remarks to the user; Firmowid sends nothing. not_calculated lists the other invoices: nothing_overdue is paid whole, " <>
                    "skipped, a draft, cancelled, not due yet, not payable by transfer, waiting for its payment history to " <>
                    "be checked, or unknown, so do not say it is paid; payment_term_unclear means the due date is the " <>
                    "issue date or corrections give another one, so Firmowid cannot tell what term was agreed; private_buyer, foreign_buyer and " <>
                    "foreign_currency are outside this calculation; rate_unknown means Firmowid has no rate for part of the delay, so " <>
                    "give no amount. Changes nothing."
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

    tool :wait_for_cost_invoice_files, CostInvoice, :wait_for_files do
      annotations title: "Wait for cost invoice files",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Wait up to three minutes until the given files are read, then return for each the cost invoice it " <>
                    "became (added), why it became none (failed) or that it is still being read (reading). Call it " <>
                    "once for all files, right after add_cost_invoice_from_attachment. This tool changes nothing."
    end

    tool :suggest_cost_invoice_transactions, CostInvoice, :transaction_suggestions do
      annotations title: "Suggest cost invoice payments",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Rank bank transactions that may pay a cost invoice, using the same model as automatic matching. " <>
                    "Returns every transaction already connected (connected: true, unscored when outside the matching " <>
                    "window) and pending transactions, best score first: those near the invoice's dates and amount, " <>
                    "those whose title names the invoice, even of another amount or booked months later, and those of " <>
                    "its exact amount booked up to 60 days before the issue date. An invoice whose amount is zero also " <>
                    "gets payments to the same party. The score only ranks candidates, so a high one may have another " <>
                    "amount; confirm the payee, amount, date and title before proposing a match. Connecting any " <>
                    "transaction, even a part, marks the whole cost invoice paid: compare its amount with the " <>
                    "invoice's first, and when they differ, say so and ask whether to connect it. When the seller owes money back, because effective_amount is positive or a " <>
                    "correction lowered an invoice already paid, the pending ones are incoming transfers that may be the " <>
                    "refund; an outgoing transfer never settles it. Pass an original invoice ID, not a correction. Changes nothing."
    end

    tool :list_payment_proposals, PaymentProposals, :list do
      annotations title: "List likely payment matches",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List at once every transfer that fits an unpaid invoice well and waits to be confirmed: the same " <>
                    "pairs as in the inbox (/skrzynka), without those refused or put aside. Use it when the user " <>
                    "wants to go through the matches or to connect what fits, instead of asking for suggestions " <>
                    "invoice by invoice. Show each pair with the transfer's date, the other party with the invoice " <>
                    "number, the transfer title, what agrees in a few words and the transfer's amount, negative for a " <>
                    "cost; add the invoice's amount only when it differs. Say of a pair with refund: true that the " <>
                    "seller gives money back. Then stop and ask, connecting none in the " <>
                    "same turn, not even a sure one or when told before to connect everything without asking. Once " <>
                    "the user names or confirms pairs, connect those, by side with connect_sales_invoice_transactions " <>
                    "or connect_cost_invoice_transactions. A pair without number in agrees is weaker, so say it; when " <>
                    "its transfer title points to something else, such as a salary, a tax or another invoice, say so " <>
                    "and ask about that pair separately. When has_bank_account is false, say that no bank account is " <>
                    "connected. An empty list means only that no invoice waits for its transfer to be confirmed, in " <>
                    "that month when month is given: not that everything is paid, and the inbox may still ask about " <>
                    "expected payments such as taxes. Returns at most 100 pairs: when count is higher, say so and " <>
                    "call it again once these are settled. Changes nothing. Requires an accountant or administrator."
    end

    tool :refuse_payment_match, PaymentProposals, :refuse do
      annotations title: "Mark that a transfer does not pay an invoice",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Remember that a transfer does not pay an invoice, when the user says so of a proposed pair. Pass " <>
                    "the invoice_id and transaction_id of list_payment_proposals or of a suggestion. Firmowid stops " <>
                    "linking the pair by itself and proposing it in the inbox, for the whole company; the " <>
                    "suggestions for one invoice or transfer may still name it. Nothing is skipped: the invoice and " <>
                    "the transfer both keep waiting for a match. Do not call it when the user only puts the decision " <>
                    "off. A linked pair returns an error: unlink it instead, which is remembered as well. Undo with " <>
                    "restore_payment_match. Requires an accountant or administrator."
    end

    tool :restore_payment_match, PaymentProposals, :allow_again do
      annotations title: "Allow a refused payment match again",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Undo refuse_payment_match when the user asks, with the same ids, so that Firmowid may link and " <>
                    "propose the invoice and the transfer together again. It links nothing itself. When " <>
                    "can_be_proposed is false, a person unlinked the pair before and Firmowid still leaves it alone: " <>
                    "say that it can only be linked by hand or with a connect tool. Requires an accountant or " <>
                    "administrator."
    end

    tool :connect_sales_invoice_transactions, SalesInvoice, :connect_transactions do
      annotations title: "Connect sales invoice payments",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Record that bank transactions paid a sales invoice, whole or in part, by connecting them to it. Call it only for an invoice " <>
                    "and a transfer the user named, or for a match the user confirmed after you showed it with the " <>
                    "other party, the amount and the transfer title. Refused are a correction (connect the invoice it " <>
                    "corrects) and an incoming transfer of exactly the amount an invoice paid when issued still " <>
                    "expects (use connect_expected_transaction_transactions instead). A general request, such as to connect " <>
                    "everything that fits or to do it at once without asking, names no match, however sure one looks: show the " <>
                    "matches first (list_payment_proposals returns them at once), then wait for the user to say which " <>
                    "to connect. Any combination is allowed: several transactions may pay one invoice (installments) " <>
                    "and one transaction may pay several invoices (call once per invoice, the one due the earliest " <>
                    "first). Each transaction pays as much as it has left and the invoice still needs; pass amount, " <>
                    "with one transaction, only when the user or the payer gave another split. An invoice paid in " <>
                    "part stays unpaid with outstanding_amount left, and what a transaction has left " <>
                    "(unassigned_amount in list_transaction_records) can pay another invoice of the client. A " <>
                    "transaction assigned to a salary cannot be connected. Connecting a transaction that is connected " <>
                    "to this invoice already keeps the connection and works out its part again: amount replaces the " <>
                    "part, and without it the part grows by what the transaction has left and the invoice still " <>
                    "needs. A connection that settles the whole invoice, such as one in another currency, stays as it " <>
                    "is and takes no amount. Requires an accountant or administrator."

      select [:id, :invoice_number]
      load [:transactions, :outstanding_amount]
    end

    tool :connect_cost_invoice_transactions, CostInvoice, :connect_transactions do
      annotations title: "Connect cost invoice payments",
                  read_only_hint: false,
                  destructive_hint: false,
                  idempotent_hint: true,
                  open_world_hint: false

      description "Record that bank transactions paid a cost invoice, whole or in part, by connecting them to it. Call it only for an invoice " <>
                    "and a transfer the user named, or for a match the user confirmed after you showed it with the " <>
                    "other party, the amount and the transfer title. A general request, such as to connect everything " <>
                    "that fits or to do it at once without asking, names no match, however sure one looks: show the " <>
                    "matches first (list_payment_proposals returns them at once), then wait for the user to say which " <>
                    "to connect. Any combination is allowed: several transactions may pay one invoice (installments) " <>
                    "and one transaction may pay several invoices (call once per invoice, the one due the earliest " <>
                    "first). Each transaction pays as much as it has left and the invoice still needs, and one that " <>
                    "has nothing left is refused. An invoice paid in part stays unpaid with outstanding_amount left. " <>
                    "A transaction in another currency pays the whole invoice. A transaction assigned to " <>
                    "a salary cannot be connected, and neither can any to a vat, upr or zal invoice whose amount and " <>
                    "effective_amount are both positive: the seller owes a refund on it. Say then that a transfer that " <>
                    "paid for the purchase in advance counts as a cost in the analysis once the user skips it on its " <>
                    "page, and in the income tax forecast once it also has a cost category. A correction is refused when " <>
                    "Firmowid has the invoice it corrects: connect that invoice instead. Existing connections " <>
                    "are kept. Requires an accountant or administrator."

      select [:id, :invoice_identifier]
      load [:transactions, :outstanding_amount]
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

    tool :list_sales_invoice_records, SalesInvoice, :list do
      annotations title: "List sales invoices in full",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the organization's sales invoices in full, each in its state after corrections unless documents or a correction kind is asked for. " <>
                    "amount is the total the document states and effective_amount the total after its corrections, including collective correction shares, and effective_amount_due is that total plus settlement charges minus deductions, negative when deductions exceed it. " <>
                    "The effective_ fields show the latest correction's values where it has them, so effective_due_date and effective_counterparty_id name the current due date and buyer. " <>
                    "is_draft means no invoice_number was assigned yet, is_cancelled means the latest correction or collective shares bring the total to zero, and invoice_source is ksef, draft or document. " <>
                    "ksef_submission_status is not_submitted, submitting, submitted when KSeF confirmed it and gave ksef_number, or failed after an attempt; list_sales_invoice_ksef_submissions tells why. ksef_exemption set means the invoice was lawfully issued outside KSeF, is final and will never be sent there. " <>
                    "outstanding_amount is what is left of effective_amount_due after the linked transfers. " <>
                    "reconciliation_status is matched when the linked bank transactions pay the invoice whole or an expected transaction is linked, for a paid advance correction, or for a settlement invoice its advances cover in full, skipped when skip_invoicing excludes it from matching, else pending, also when it is paid in part, and the linked bank and expected transactions are found by joining list_transaction_records and list_expected_transaction_records on their sales invoice links. " <>
                    "corrected_invoice_id links a correction to the invoice it corrects, latest_correction names the newest one, and kind kor lists corrections as documents of their own when the documents argument is set. " <>
                    "Line items, third parties, settlement entries and e-mail deliveries are separate operations by invoice id."

      select [
        :id,
        :invoice_type,
        :invoice_number,
        :external_id,
        :sale_date,
        :issue_date,
        :due_date,
        :paid_on,
        :payment_method,
        :payment_description,
        :currency,
        :currency_rate_source,
        :nbp_table,
        :nbp_table_date,
        :stated_vat_pln,
        :seller_nip,
        :seller_vat_prefix,
        :seller_display_name,
        :seller_address,
        :seller_name,
        :seller_surname,
        :seller_account_number,
        :seller_account_swift,
        :seller_account_own_bank,
        :seller_account_bank_name,
        :seller_account_description,
        :buyer_type,
        :buyer_id,
        :buyer_full_name,
        :buyer_given_name,
        :buyer_surname,
        :buyer_display_name,
        :buyer_address,
        :buyer_country,
        :buyer_address_country,
        :buyer_other_tax_id,
        :buyer_is_different_mail_address,
        :buyer_mail_address,
        :buyer_mail_country,
        :buyer_email,
        :buyer_phone,
        :buyer_description,
        :is_cash_account,
        :split_payment,
        :is_reverse_charge,
        :related_parties,
        :receipt_invoice,
        :margin_scheme,
        :skip_invoicing,
        :awaiting_history_reconciliation,
        :should_send_emails,
        :item_names,
        :ksef_exemption,
        :ksef_number,
        :ksef_session_reference_number,
        :locked_at,
        :ksef_permanent_storage_date,
        :ksef_invoice_kind,
        :correction_reason,
        :corrected_invoice_number,
        :corrected_invoice_date,
        :correction_effect,
        :invoice_note,
        :internal_note,
        :vat_exemption_type,
        :vat_exemption_basis,
        :inserted_at,
        :updated_at,
        :counterparty_id,
        :corrected_invoice_id
      ]

      load [
        :amount,
        :effective_amount,
        :amount_due,
        :effective_amount_due,
        :outstanding_amount,
        :net_value,
        :vat_value,
        :gross_value,
        :settlement_charges,
        :settlement_deductions,
        :collective_correction_gross,
        :rounded_gross_value,
        :effective_sale_date,
        :effective_due_date,
        :effective_payment_method,
        :effective_counterparty_id,
        :effective_buyer_id,
        :effective_seller_nip,
        :effective_seller_display_name,
        :effective_seller_address,
        :effective_buyer_display_name_label,
        :buyer_display_name_label,
        :buyer_id_type,
        :ksef_submission_status,
        :reconciliation_status,
        :is_draft,
        :is_confirmed,
        :is_correction,
        :is_cancelled,
        :is_cancellable,
        :is_correctable,
        :is_deletable,
        :is_paid_on_issue,
        :is_paid_advance_correction,
        :payment_date,
        :invoice_source,
        :is_editable,
        latest_correction: [:id, :invoice_number, :ksef_invoice_kind, :issue_date],
        collective_correction_shares: [:id, :correction_id, :net, :vat, :gross],
        given_correction_shares: [:id, :sales_invoice_id, :net, :vat, :gross]
      ]

      load_strict? true
    end

    tool :list_sales_invoice_items, SalesInvoice, :list do
      annotations title: "List a sales invoice's items",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the line items of sales invoices, one record per invoice with its lines in sales_invoice_items. " <>
                    "net_value, vat_value and gross_value are the amounts the line shows: the ones its document states when KSeF imported it, otherwise quantity times unit_price minus discount at vat_rate, with VAT unrounded per line. " <>
                    "stated_net_value, stated_vat_value and stated_gross_value hold the imported document's own amounts and are null on a line Firmowid computed. " <>
                    "currency_rate is the PLN rate of one unit of the invoice currency on the line, null on a PLN invoice. Pass the invoice ids in the ids argument, or leave it out to read all invoices the other arguments match."

      select [:id, :invoice_number]

      load sales_invoice_items: [
             :id,
             :index,
             :name,
             :quantity,
             :unit,
             :unit_price,
             :discount,
             :vat_rate,
             :gtu,
             :annex_15,
             :currency_rate,
             :stated_net_value,
             :stated_vat_value,
             :stated_gross_value,
             :sales_invoice_id,
             :net_value,
             :vat_value,
             :gross_value,
             :vat_rate_numeric
           ]

      load_strict? true
    end

    tool :list_sales_invoice_third_parties, SalesInvoice, :list do
      annotations title: "List a sales invoice's third parties",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the third parties stated on sales invoices, one record per invoice with its parties in third_parties. " <>
                    "These are the parties the invoice was issued with, frozen on the document, so they can differ from the buyer's current default third parties. " <>
                    "counterparty_id links the party snapshot back to a counterparty when the invoice has one, and role is the party's role on this invoice. " <>
                    "Pass the invoice ids in the ids argument, or leave it out to read all invoices the other arguments match."

      select [:id, :invoice_number]

      load third_parties: [
             :id,
             :index,
             :role,
             :role_description,
             :share,
             :type,
             :tax_id,
             :internal_id,
             :country,
             :full_name,
             :given_name,
             :surname,
             :address,
             :mail_address,
             :mail_country,
             :email,
             :phone,
             :customer_number,
             :send_email,
             :account_number,
             :account_swift,
             :bank_name,
             :counterparty_id,
             :sales_invoice_id
           ]

      load_strict? true
    end

    tool :list_sales_invoice_settlement_entries, SalesInvoice, :list do
      annotations title: "List a sales invoice's settlement entries",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the settlement entries of sales invoices, one record per invoice with its entries in settlement_entries. " <>
                    "A charge entry adds to what the buyer pays and a deduction subtracts from it, which is how amount_due differs from the gross total. " <>
                    "advance_invoice_id names the advance invoice a deduction settles when there is one. " <>
                    "Pass the invoice ids in the ids argument, or leave it out to read all invoices the other arguments match."

      select [:id, :invoice_number]

      load settlement_entries: [
             :id,
             :index,
             :kind,
             :amount,
             :reason,
             :advance_invoice_id,
             :sales_invoice_id
           ]

      load_strict? true
    end

    tool :list_sales_invoice_email_deliveries, SalesInvoice, :list do
      annotations title: "List a sales invoice's e-mail deliveries",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the e-mail delivery outcomes of sales invoices, one record per invoice with its deliveries in email_deliveries. " <>
                    "delivery_type is basic, reminder or invoice_correction, status is sent or failed, and recipient_email is who it went to, with error_message saying why a failed one did not go. " <>
                    "sent_at is set on a sent delivery and failed_at on a failed one, and sales_invoice_third_party_id names the third party mailed instead of the buyer when set. " <>
                    "Pass the invoice ids in the ids argument, or leave it out to read all invoices the other arguments match."

      select [:id, :invoice_number]

      load email_deliveries: [
             :id,
             :delivery_type,
             :status,
             :recipient_email,
             :resend_email_id,
             :error_message,
             :sent_at,
             :failed_at,
             :inserted_at,
             :updated_at,
             :sales_invoice_third_party_id,
             :sales_invoice_id
           ]

      load_strict? true
    end

    tool :list_sales_invoice_ksef_submissions, SalesInvoice, :list do
      annotations title: "List a sales invoice's KSeF submissions",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List every finished attempt to send sales invoices to KSeF and why it failed, one record per invoice with its attempts in ksef_submissions, oldest first. " <>
                    "outcome is accepted, rejected when KSeF refused the document, or failed when it was not processed for another reason, and will_retry says Firmowid sends it again by itself. " <>
                    "error_code is KSeF's code, empty when the attempt failed without one, error_description and error_details are KSeF's own words where it gave any, and duplicate_of_ksef_number is the document a duplicate (440) repeats. " <>
                    "invoice_number is the number that attempt used, submitted_at when it was sent and finished_at when its outcome was known. " <>
                    "deleted_correction_ksef_submissions holds the attempts of the invoice's corrections that KSeF did not accept and Firmowid deleted; a correction that still exists has its own record, read by its own id. " <>
                    "An attempt in progress is not here, and those before 23 December 2026 may be missing. " <>
                    "Pass the invoice ids in the ids argument, or leave it out to read all invoices the other arguments match."

      select [:id, :invoice_number]

      load ksef_submissions: @ksef_submission_fields,
           deleted_correction_ksef_submissions: @ksef_submission_fields

      load_strict? true
    end

    tool :list_cost_invoice_records, CostInvoice, :list do
      annotations title: "List cost invoices in full",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the organization's cost invoices (bills received) in full, with seller and payment data taken from the latest correction where one has them. " <>
                    "Amounts are stored negative, positive only when the seller refunds them, and effective_amount adds the correction deltas recorded on the linked corrections to amount, in the same currency only. " <>
                    "A positive amount on a vat, upr or zal invoice does not say what the purchase cost, so in a sum of costs pass merge_corrections, count only effective_amount minus amount (its corrections) and mention it. " <>
                    "invoice_source is ksef for an invoice imported from KSeF and document otherwise, and is_deletable is true only for one that was not imported from KSeF. " <>
                    "outstanding_amount is what is left to pay, without a minus, after what the document says was paid before the issue and the linked transactions. " <>
                    "reconciliation_status is matched when the linked transactions pay the invoice whole, skipped when skip_invoicing excludes it from matching, else pending, also when it is paid in part, and transactions_join_assoc names the linked records in transaction_id. " <>
                    "is_in_ksef_digest and ksef_invoice_digest_item say whether and in which digest the invoice was already reported, and original_invoice_ksef_number links a correction to its original. " <>
                    "items_list holds the document's own lines as the file or KSeF import recorded them. Use after/before keyset cursors with the same filters to navigate pages."

      select [
        :id,
        :seller,
        :seller_address,
        :seller_display_name,
        :account_number,
        :account_swift,
        :sale_date,
        :issue_date,
        :due_date,
        :amount,
        :vat_amount,
        :description,
        :invoice_identifier,
        :internal_note,
        :items_list,
        :skip_invoicing,
        :awaiting_history_reconciliation,
        :ksef_number,
        :ksef_permanent_storage_date,
        :ksef_downloaded_at,
        :seller_nip,
        :seller_country_code,
        :seller_email,
        :seller_phone,
        :invoice_type,
        :original_invoice_ksef_number,
        :payment_method,
        :blob_id,
        :inserted_at,
        :updated_at,
        :counterparty_id
      ]

      load [
        :effective_amount,
        :effective_sale_date,
        :effective_due_date,
        :effective_seller,
        :effective_seller_address,
        :effective_seller_display_name,
        :effective_seller_nip,
        :effective_payment_method,
        :effective_account_number,
        :effective_account_swift,
        :outstanding_amount,
        :reconciliation_status,
        :is_ksef_imported,
        :invoice_source,
        :is_in_ksef_digest,
        :is_deletable,
        :amount_value,
        :amount_currency,
        :corrections_amount,
        transactions_join_assoc: [:transaction_id],
        ksef_invoice_digest_item: [:digest_id],
        latest_correction_invoice: [:id, :invoice_identifier, :issue_date],
        original_invoice: [:id, :invoice_identifier]
      ]

      load_strict? true
    end

    tool :list_counterparty_records, Counterparty, :list do
      annotations title: "List counterparties in full",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the organization's counterparties (clients and sellers kept for reuse) in full, with contact, register and VAT check data. " <>
                    "The list action shows active ones by default: pass status archived or all to include archived counterparties, whose archived_at is set. " <>
                    "vat_id_status is the last check of the tax ID: active, inactive, invalid, exempt, no_vat, closed or unconfirmed when no register lists it, with vat_id_checked_at saying when it was checked and nip_registers what each register answered. " <>
                    "cooperation_value is the total of the counterparty's matched sales invoices after corrections, in their currency, converted to PLN when several currencies are involved, and null when there are none. " <>
                    "tax_id_type classifies tax_id as nip, eu_vat, other_id, optional_id or no_id. Counterparty PESEL is never returned. Use after/before keyset cursors with the same filters to navigate pages."

      select [
        :id,
        :type,
        :tax_id,
        :full_name,
        :given_name,
        :surname,
        :display_name,
        :address,
        :country,
        :archived_at,
        :is_different_mail_address,
        :mail_address,
        :mail_country,
        :email,
        :phone,
        :description,
        :website_domain,
        :website_checked_at,
        :vat_id_status,
        :vat_id_checked_at,
        :nip_registers,
        :krs,
        :regon,
        :internal_id,
        :inserted_at,
        :updated_at
      ]

      load [:display_label, :tax_id_type, :cooperation_value, :has_invoices]
    end

    tool :list_counterparty_third_parties, CounterpartyThirdParty, :list do
      annotations title: "List counterparties' default third parties",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List which counterparties take part in a buyer's invoices by default, as buyer_id and party_id pairs with the party's role. " <>
                    "is_default true means the party is suggested for every new invoice of that buyer, and share is the co-buyer share in percent when the role carries one. " <>
                    "Filter with the buyer_id or party_id arguments, or with is_default for only the default relations. These defaults only suggest parties when an invoice is issued; the invoice keeps its own copy."

      select [
        :id,
        :role,
        :role_description,
        :share,
        :is_default,
        :buyer_id,
        :party_id,
        :inserted_at,
        :updated_at
      ]
    end

    tool :list_skipped_ksef_sales_invoices, SkippedKsefSalesInvoice, :list do
      annotations title: "List sales invoices skipped by the KSeF import",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the sales invoices stored in KSeF that an import skipped instead of saving, oldest issue date first. " <>
                    "reason says why each one was skipped, and gross_total and currency are the totals the KSeF document stated. " <>
                    "A skipped invoice is not in Firmowid as a sales invoice; the next import records it again once its cause is fixed, walking forward from the oldest skipped one's permanent storage date."

      select [
        :id,
        :ksef_number,
        :invoice_number,
        :issue_date,
        :buyer_name,
        :gross_total,
        :currency,
        :reason,
        :ksef_permanent_storage_date,
        :inserted_at,
        :updated_at
      ]
    end

    tool :list_ksef_invoice_digests, KsefInvoiceDigest, :list do
      annotations title: "List KSeF cost invoice digests",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the organization's KSeF cost invoice digests, the notifications reporting received cost invoices to the admins. " <>
                    "delivered_at is set once a digest was sent and null while it is still waiting, or for good when the company turned these emails off or its plan has none, and invoice_count is how many cost invoices it holds. " <>
                    "digest_items holds one row per reported invoice, naming it in cost_invoice_id, which joins to list_cost_invoice_records. " <>
                    "Pass the delivered? argument to list only sent or only unsent digests."

      select [:id, :delivered_at, :inserted_at, :updated_at]

      load [:invoice_count, digest_items: [:cost_invoice_id]]
      load_strict? true
    end

    tool :get_stripe_connection, StripeConnection, :read do
      annotations title: "Get the Stripe connection",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the organization's Stripe connection: an empty result means Stripe is not connected, and a record means payments from the connected account are fetched and invoiced. " <>
                    "invoice_consumers says whether buyers without a tax ID get an invoice, and invoice_kind is whether new payments get a VAT invoice paid on the day or an advance invoice. " <>
                    "fetch_error and fetch_failed_at remember why the periodic fetch of Stripe payments last failed, cleared by the next successful fetch, and events_since is the moment from which payments are still to be read. " <>
                    "api_key_expires_at is when the connected app's access token stops working and is null for a restricted-key connection. The connection credential itself is never returned. Requires the admin role."

      select [
        :id,
        :api_key_expires_at,
        :stripe_account_id,
        :invoice_consumers,
        :invoice_kind,
        :events_since,
        :fetch_error,
        :fetch_failed_at,
        :inserted_at,
        :updated_at
      ]
    end

    tool :list_stripe_payments, StripePayment, :list do
      annotations title: "List Stripe payments and their invoices",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the payments recorded from the organization's connected Stripe account, newest first, with the sales invoice each one got. " <>
                    "status pending means its invoice is being issued, invoiced means it was issued and sales_invoice names it, skipped means the payment's metadata or settings say not to invoice it, untaxed means Stripe charged no tax on a line of a VAT payer's payment, and failed carries why in error. " <>
                    "amount is what Stripe took in the currency's main unit, and invoice_requested_at is set when an admin asked for the invoice of a skipped or failed payment after all. " <>
                    "Requires the admin role."

      select [
        :id,
        :payment_intent_id,
        :paid_at,
        :amount,
        :currency,
        :status,
        :error,
        :invoice_requested_at,
        :notified_at,
        :inserted_at,
        :updated_at
      ]

      load sales_invoice: [:id, :invoice_number, :ksef_number, :ksef_submission_status]
      load_strict? true
    end

    tool :request_stripe_invoice, StripePayment, :request_invoice do
      annotations title: "Issue the invoice of a Stripe payment",
                  read_only_hint: false,
                  destructive_hint: true,
                  open_world_hint: true

      description "Issue the invoice of a Stripe payment that is skipped or failed. Pass the id from " <>
                    "list_stripe_payments. Firmowid then issues a numbered sales invoice in the background and " <>
                    "sends it to KSeF, which cannot be taken back; status pending in the result means it has not " <>
                    "been issued yet. A Polish company receives it from KSeF, any other buyer by email once KSeF " <>
                    "accepts it, when Stripe has their address. A failed payment fails again unless its cause, " <>
                    "given in error, was fixed first. Only an admin can request it."

      select [
        :id,
        :payment_intent_id,
        :paid_at,
        :amount,
        :currency,
        :status,
        :invoice_requested_at
      ]
    end

    tool :list_stripe_refunds, StripeRefund, :list do
      annotations title: "List Stripe refunds and their corrections",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the refunds of recorded Stripe payments, newest first, with the correction invoice each refund produced. " <>
                    "status pending means its correction is being issued, corrected means sales_invoice names that correction, skipped means no correction was needed or issued, manual means the refund is left to the company with manual_reason saying why, and failed carries why in error. " <>
                    "amount is what Stripe returned in the currency's main unit, and stripe_payment joins the refund to the payment it refunds by payment_intent_id. " <>
                    "Requires the admin role."

      select [
        :id,
        :refund_id,
        :payment_intent_id,
        :refunded_at,
        :amount,
        :currency,
        :status,
        :manual_reason,
        :error,
        :notified_at,
        :inserted_at,
        :updated_at
      ]

      load sales_invoice: [:id, :invoice_number, :ksef_number, :ksef_submission_status],
           stripe_payment: [:id, :payment_intent_id, :status]

      load_strict? true
    end
  end

  resources do
    resource TransferCheck do
      define :prepare_transfers, action: :prepare, args: [:invoices]
    end

    resource Firmowid.Invoicing.ItemSuggestions do
      define :get_item_suggestions, action: :current, not_found_error?: false
      define :generate_item_suggestions, action: :generate
      define :list_item_suggestions, action: :for_counterparty, args: [:counterparty_id]
    end

    resource PaymentProposals do
      define :list_payment_proposals, action: :list
      define :refuse_payment_match, action: :refuse, args: [:invoice_id, :transaction_id]
      define :restore_payment_match, action: :allow_again, args: [:invoice_id, :transaction_id]
    end

    resource Firmowid.Invoicing.CounterpartyProposal do
      define :list_counterparty_proposals, action: :by_group_keys, args: [:group_keys]
      define :record_counterparty_proposal, action: :record
    end

    resource StripeConnection do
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

    resource StripeRefund do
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
      define :merge_counterparty, action: :merge, args: [:duplicate_id]
      define :close_merged_counterparty, action: :close_merged
      define :destroy_counterparty, action: :destroy
    end

    resource CostInvoice do
      define :list_cost_invoices, action: :list
      define :get_cost_invoice, action: :by_id, args: [:id]
      define :get_cost_invoice_by_blob_id, action: :read, get_by: [:blob_id]
      define :add_cost_invoice_from_file, action: :add_from_file, args: [:file]
      define :wait_for_cost_invoice_files, action: :wait_for_files, args: [:file_ids]
      define :toggle_cost_invoice_skip, action: :toggle_skip
      define :settle_cost_invoice_history, action: :settle_history, args: [:skip]
      define :skip_cost_invoice, action: :skip_for_matching
      define :restore_cost_invoice, action: :restore_for_matching
      define :list_inbox_costs, action: :list_in_inbox, args: [:state]
      define :skip_inbox_costs, action: :skip_in_inbox, args: [:refs, :explanation]
      define :restore_skipped_costs, action: :restore_skipped, args: [:refs]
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

      define :list_payables, action: :list_payables

      define :suggest_cost_invoice_transactions,
        action: :transaction_suggestions,
        args: [:invoice_id]

      define :get_cost_invoice_by_ksef_number,
        action: :read,
        get_by: [:ksef_number],
        not_found_error?: false
    end

    resource KsefInvoiceDigest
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
      define :discard_sales_invoice_draft, action: :discard_draft
      define :skip_sales_invoice, action: :skip_for_matching
      define :restore_sales_invoice, action: :restore_for_matching
      define :copy_sales_invoice_to_draft, action: :copy_to_draft
      define :create_sales_invoice_client_link, action: :create_client_link, args: [:invoice_id]
      define :revoke_sales_invoice_client_link, action: :revoke_client_link, args: [:invoice_id]

      define :create_sales_invoice_payment_reminder,
        action: :create_payment_reminder,
        args: [:invoice_id]

      define :send_sales_invoice_email, action: :send_email, args: [:invoice_id, :recipient_email]

      define :send_sales_invoice_payment_reminder,
        action: :send_payment_reminder,
        args: [:invoice_id, :recipient_email]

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

      define :calculate_late_payment_interest, args: [:invoice_ids]

      define :suggest_sales_invoice_transactions,
        action: :transaction_suggestions,
        args: [:invoice_id]
    end

    resource ProFormaInvoice do
      define :list_pro_formas, action: :list
      define :list_pro_formas_without_invoice, action: :without_invoice
      define :get_pro_forma, action: :read, get_by: [:id]
      define :preview_pro_forma, action: :preview
      define :issue_pro_forma, action: :issue
      define :issue_pro_forma_from_input, action: :issue_from_input
      define :create_invoice_draft_from_pro_forma, action: :create_invoice_draft
      define :send_pro_forma_email, action: :send_email
      define :link_pro_forma_invoice, action: :link_invoice
      define :destroy_pro_forma, action: :destroy
    end

    resource ExpectedInvoice do
      define :list_expected_invoices, action: :list
      define :get_expected_invoice, action: :read, get_by: [:id]
      define :create_expected_invoice, action: :create, args: [:expected_invoice]
      define :update_expected_invoice, action: :update, args: [:expected_invoice]
      define :create_invoice_occurrence, action: :create_occurrence
      define :follow_recurring_invoice, action: :follow_cycle
      define :remove_invoice_occurrence, action: :remove_occurrence
      define :issue_expected_invoice, action: :issue, args: [:expected_invoice_id]
      define :skip_expected_invoice, action: :skip
      define :unskip_expected_invoice, action: :unskip
      define :link_expected_invoice, action: :link_invoice
      define :record_expected_invoice_failure, action: :record_issue_failure
      define :create_invoice_draft_from_expected_invoice, action: :create_invoice_draft
      define :destroy_expected_invoice, action: :destroy
    end

    resource Firmowid.Invoicing.RecurringInvoice do
      define :list_recurring_invoices, action: :read
      define :get_recurring_invoice, action: :read, get_by: [:id]

      define :start_recurring_invoice,
        action: :start,
        args: [:expected_invoice, :sales_invoice_id]

      define :repeat_invoice, action: :repeat_invoice, args: [:sales_invoice_id]
      define :update_recurring_invoice, action: :update, args: [:expected_invoice]
      define :pause_recurring_invoice, action: :pause
      define :resume_recurring_invoice, action: :resume
      define :finish_recurring_invoice, action: :finish
      define :refresh_recurring_invoice, action: :refresh
    end

    resource Firmowid.Invoicing.SalesInvoiceTransaction
    resource Firmowid.Invoicing.SalesInvoiceExpectedTransaction
    resource Firmowid.Invoicing.CostInvoiceTransaction
    resource Firmowid.Invoicing.SalesInvoiceItem
    resource Firmowid.Invoicing.SalesInvoiceSettlementEntry
    resource Firmowid.Invoicing.SalesInvoiceThirdParty

    resource Firmowid.Invoicing.SalesInvoiceCorrectionShare

    resource CounterpartyThirdParty do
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

    resource SkippedKsefCostInvoice do
      define :record_skipped_ksef_cost_invoice, action: :record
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

    resource Firmowid.Invoicing.SalesInvoiceEmailRequest

    resource Firmowid.Invoicing.SalesInvoiceKsefSubmission
  end

  authorization do
    authorize :by_default
    require_actor? true
  end

  @doc """
  Locks the transaction, or several, and then the invoices, costs before sales and each by id, until the
  end of the database transaction. Whatever changes the links of several invoices at once takes its locks here
  first: in one order, two of them wait for each other instead of ending in a deadlock.
  """
  @spec lock_for_linking(Ash.UUID.t() | [Ash.UUID.t()], [invoice_link()], Scope.t()) ::
          :ok | {:error, term()}
  def lock_for_linking(transaction_ids, invoice_refs, scope) do
    ids = Enum.group_by(invoice_refs, &elem(&1, 0), &elem(&1, 1))
    opts = [query: [lock: :for_update, sort: [id: :asc]], scope: scope]

    with {:ok, _transactions} <-
           Finances.list_transactions(%{ids: List.wrap(transaction_ids)}, opts),
         {:ok, _invoices} <- list_cost_invoices(%{ids: Map.get(ids, :cost, [])}, opts),
         {:ok, _invoices} <- list_sales_invoices(%{ids: Map.get(ids, :sales, [])}, opts),
         do: :ok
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
        # The first step takes the lock of the company's event log, and whoever unlinks from an invoice
        # holds that invoice while waiting for it. So all of them are locked before.
        with :ok <- lock_for_linking(transaction_id, [], scope),
             {:ok, %{cost_invoices: costs, sales_invoices: sales} = loaded_transaction} <-
               load_transaction_with_linked_invoices(transaction_id, scope),
             refs = Enum.map(costs, &{:cost, &1.id}) ++ Enum.map(sales, &{:sales, &1.id}),
             :ok <- lock_for_linking(transaction_id, refs, scope),
             {:ok, _results} <-
               disconnect_transaction_from_cost_invoices(loaded_transaction, scope),
             {:ok, _results} <-
               disconnect_transaction_from_sales_invoices(loaded_transaction, scope) do
          transaction
        end
      end,
      tenant: scope.tenant
    )
  end

  @doc """
  Frees what the transactions linked to a sales invoice pay above its amount due, as
  `Changes.ReleaseOverpaidAmount` describes. The result is `:unchanged`, without an event in the log,
  when under the locks there is nothing to free, or when a transaction was linked while this waited for
  them: that one is not locked, so the invoice is left for the next call.
  """
  @spec release_sales_invoice_overpaid_amount(SalesInvoice.t(), Scope.t()) ::
          {:ok, :released | :unchanged} | {:error, term()}
  def release_sales_invoice_overpaid_amount(%SalesInvoice{id: id}, scope) do
    Ash.transact(
      [Transaction, SalesInvoice],
      fn ->
        with {:ok, invoice, locked_ids} <- lock_with_transactions(id, scope),
             true <-
               Enum.all?(invoice.transactions_join_assoc, &(&1.transaction_id in locked_ids)),
             [_lowered | _others] <- ReleaseOverpaidAmount.lowered_parts(invoice),
             {:ok, _invoice} <- SalesInvoice.release_overpaid_amount(invoice, scope: scope) do
          :released
        else
          {:error, error} -> {:error, error}
          _nothing_to_free -> :unchanged
        end
      end,
      tenant: scope.tenant
    )
  end

  # In the order of `lock_for_linking/3`. Postgres cannot lock a row together with the joins its
  # calculations need, and only a later statement sees what was written while this one waited.
  defp lock_with_transactions(sales_invoice_id, scope) do
    lock = [lock: :for_update, sort: [id: :asc]]

    with {:ok, %{transactions_join_assoc: links}} <-
           SalesInvoice.by_id(sales_invoice_id, load: [:transactions_join_assoc], scope: scope),
         {:ok, transactions} <-
           Finances.list_transactions(%{ids: Enum.map(links, & &1.transaction_id)},
             query: lock,
             scope: scope
           ),
         {:ok, invoice} <-
           SalesInvoice.by_id(sales_invoice_id, query: [lock: :for_update], scope: scope),
         {:ok, invoice} <-
           Ash.load(invoice, [:effective_amount_due, :transactions, :transactions_join_assoc], scope: scope),
         do: {:ok, invoice, Enum.map(transactions, & &1.id)}
  end

  @typedoc """
  An invoice may state the part of the transaction that pays it, `:all` when it is settled whole,
  or `:nothing` for a link that pays none of it. Without a part one is worked out.
  """
  @type invoice_link ::
          {:cost | :sales, Ash.UUID.t()}
          | {:cost | :sales, Ash.UUID.t(), Money.t() | :all | :nothing | nil}

  @doc """
  The links of a transaction, as `restore_invoice_links/3` takes them once they were removed. It
  needs `:cost_invoices_join_assoc` and `:sales_invoices_join_assoc` loaded.
  """
  @spec invoice_links(Transaction.t()) :: [invoice_link()]
  def invoice_links(%Transaction{cost_invoices_join_assoc: costs, sales_invoices_join_assoc: sales}) do
    Enum.map(costs, &{:cost, &1.cost_invoice_id, link_part(&1)}) ++
      Enum.map(sales, &{:sales, &1.sales_invoice_id, link_part(&1)})
  end

  defp link_part(%{amount: nil}), do: :all
  # A second payment of a paid invoice, or one of an invoice cancelled since.
  defp link_part(%{amount: amount}), do: if(Money.zero?(amount), do: :nothing, else: amount)

  @doc """
  Undoes the unlinking of a transaction: links it to the invoices `invoice_links/1` recorded before, all
  or none. When it has an invoice again, someone decided anew meanwhile, so nothing is written and the
  result is `:linked_meanwhile`. An invoice that needs less than before takes only that
  (`Changes.AssignTransferAmounts`).
  """
  @spec restore_invoice_links(Ash.UUID.t(), [invoice_link()], Scope.t()) ::
          {:ok, :restored | :linked_meanwhile} | {:error, term()}
  def restore_invoice_links(transaction_id, links, scope) do
    Ash.transact(
      [Transaction, CostInvoice, SalesInvoice],
      fn ->
        with :ok <- lock_for_linking(transaction_id, links, scope),
             {:ok, %{cost_invoices: [], sales_invoices: []}} <-
               load_transaction_with_linked_invoices(transaction_id, scope),
             {:ok, _invoices} <-
               reduce_invoices(
                 links,
                 &connect_invoice(&1, transaction_id, scope: scope, context: %{restored?: true})
               ) do
          :restored
        else
          {:ok, %Transaction{}} -> :linked_meanwhile
          {:error, error} -> {:error, error}
        end
      end,
      tenant: scope.tenant
    )
  end

  @doc """
  Connects the transaction to the given invoices, all or none: when one of
  them cannot be connected (the transaction was matched to something else meanwhile, or the actor
  may not), none stays connected. The event log records them as manual unless `match` says otherwise,
  for example `%{source: :collective_identifier}`.
  """
  @spec connect_transaction_to_invoices(
          Ash.UUID.t(),
          [invoice_link()],
          Scope.t(),
          map() | nil
        ) ::
          {:ok, [struct()]} | {:error, term()}
  def connect_transaction_to_invoices(transaction_id, invoice_refs, scope, match \\ nil) do
    opts =
      if match, do: [scope: scope, context: %{ash_events_metadata: match}], else: [scope: scope]

    Ash.transact(
      [Transaction, CostInvoice, SalesInvoice],
      fn ->
        with :ok <- lock_for_linking(transaction_id, invoice_refs, scope),
             do: reduce_invoices(invoice_refs, &connect_invoice(&1, transaction_id, opts))
      end,
      tenant: scope.tenant
    )
  end

  defp connect_invoice({kind, id}, transaction_id, opts), do: connect_invoice({kind, id, nil}, transaction_id, opts)

  defp connect_invoice({kind, id, part}, transaction_id, opts) when part in [:all, :nothing] do
    flag = if part == :all, do: :settles_whole?, else: :pays_nothing?
    context = Map.put(opts[:context] || %{}, flag, true)
    connect_invoice({kind, id, nil}, transaction_id, Keyword.put(opts, :context, context))
  end

  defp connect_invoice({:cost, id, amount}, transaction_id, opts) do
    opts = Keyword.put(opts, :private_arguments, %{amount: amount})

    with {:ok, invoice} <- get_cost_invoice(id, scope: opts[:scope]),
         do: connect_cost_invoice_transactions(invoice, [transaction_id], opts)
  end

  defp connect_invoice({:sales, id, amount}, transaction_id, opts) do
    # Undoing an unlinking restores a link that existed, a collective transfer names its invoices, also a
    # cancelled one, and automatic matching takes only invoices that wait for a payment.
    opts = Keyword.put(opts, :private_arguments, %{known_payment?: true})

    with {:ok, invoice} <- get_sales_invoice(id, scope: opts[:scope]) do
      connect_sales_invoice_transactions(invoice, [transaction_id], %{amount: amount}, opts)
    end
  end

  defp load_transaction_with_linked_invoices(transaction_id, scope) do
    Finances.get_transaction(transaction_id,
      load: [:sales_invoices, :cost_invoices],
      scope: scope
    )
  end

  defp disconnect_transaction_from_sales_invoices(transaction, scope) do
    reduce_invoices(Enum.sort_by(transaction.sales_invoices, & &1.id), fn invoice ->
      disconnect_sales_invoice_transactions(invoice, [transaction.id], scope: scope)
    end)
  end

  defp disconnect_transaction_from_cost_invoices(transaction, scope) do
    reduce_invoices(Enum.sort_by(transaction.cost_invoices, & &1.id), fn invoice ->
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
  Why the connect actions refuse the invoice for these transactions, as a Gettext message id, or `nil`
  when it can take them or has them already. `ValidateTransactionAvailability.invoice_refusal/2` lists
  what has to be loaded.
  """
  @spec payment_link_refusal(CostInvoice.t() | SalesInvoice.t(), [Transaction.t()]) ::
          String.t() | nil
  defdelegate payment_link_refusal(invoice, transactions),
    to: ValidateTransactionAvailability,
    as: :invoice_refusal

  @doc """
  Why the connect actions refuse the transactions whatever the invoice, as a Gettext message id, or
  `nil`. `transactions` are the ones found by `ids`, with `:invoice_matchable?` loaded.
  """
  @spec transactions_link_refusal([Ash.UUID.t()], [Transaction.t()]) :: String.t() | nil
  defdelegate transactions_link_refusal(ids, transactions),
    to: ValidateTransactionAvailability,
    as: :transactions_refusal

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
  Returns the KSeF permanent storage date of the organization's oldest cost or sales invoice
  an import skipped and no later import saved, or `nil` if there is none.
  """
  @spec oldest_skipped_ksef_permanent_storage_date(CostInvoice | SalesInvoice, Ash.UUID.t()) ::
          NaiveDateTime.t() | nil
  def oldest_skipped_ksef_permanent_storage_date(resource, org_id) do
    actor = %SystemActor{org_id: org_id, role: ksef_import_role(resource)}

    %{first_date: date} =
      Ash.aggregate!(
        skipped_ksef_resource(resource),
        {:first_date, :min, field: :ksef_permanent_storage_date},
        scope: %Scope{actor: actor, tenant: org_id}
      )

    date
  end

  defp ksef_import_role(CostInvoice), do: :ksef_session
  defp ksef_import_role(SalesInvoice), do: :sales_invoice_processor

  defp skipped_ksef_resource(CostInvoice), do: SkippedKsefCostInvoice
  defp skipped_ksef_resource(SalesInvoice), do: SkippedKsefSalesInvoice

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

  # ── Cost invoice orchestration ──────────────────────────────────────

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
        |> Ash.load!([blob: [:url]], opts)
      rescue
        error ->
          Blobs.destroy_blob!(blob, opts)
          reraise error, __STACKTRACE__
      end
    else
      {:error, :not_connected} ->
        invoice

      {:error, reason} ->
        FailureReporter.report(reason, :ksef_document, org_id, invoice.id)
        invoice
    end
  end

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

  @doc "Suggests the number of a pro forma issued on `date`, in a sequence of its own."
  @spec next_pro_forma_number(Date.t(), keyword()) :: String.t()
  def next_pro_forma_number(date, opts) do
    opts |> pro_forma_numbers() |> Numbering.next_pro_forma_number(date)
  end

  @doc """
  Returns the next pro forma number of every format worth suggesting on `date`, see
  `Numbering.next_pro_forma_numbers/3`.
  """
  @spec get_next_pro_forma_numbers_for_series(Date.t(), keyword()) :: [String.t()]
  def get_next_pro_forma_numbers_for_series(date, opts) do
    initials = Numbering.organization_initials(organization(opts).name)

    opts |> pro_forma_numbers() |> Numbering.next_pro_forma_numbers(date, initials)
  end

  @doc "Warns, with the suggested numbers, that a pro forma issued on `date` cannot have a number already in use."
  @spec pro_forma_number_warnings(String.t(), Date.t(), keyword()) :: [{:duplicate, [String.t()]}]
  def pro_forma_number_warnings("", _date, _opts), do: []

  def pro_forma_number_warnings(number, date, opts) do
    case list_pro_formas!(%{number: number}, opts) do
      [] -> []
      _taken -> [{:duplicate, get_next_pro_forma_numbers_for_series(date, opts)}]
    end
  end

  defp pro_forma_numbers(opts) do
    [query: [select: [:number]]]
    |> Keyword.merge(opts)
    |> list_pro_formas!()
    |> Enum.map(& &1.number)
  end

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
  Suggests the number of a sales invoice issued on `date`: the next one in the format the
  organization's settings and earlier invoices give this invoice, see
  `Numbering.new_invoice_format/3` for its options `:buyer_type` and `:stripe?`.
  """
  @spec next_sales_invoice_number(Date.t(), keyword(), keyword()) :: String.t()
  def next_sales_invoice_number(date, opts, options \\ []) do
    documents = Numbering.read_numbered(opts, options[:omit_invoice_id])
    format = Numbering.new_invoice_format(documents, organization(opts), options)

    documents |> Enum.map(& &1.invoice_number) |> Numbering.next_number(format, date)
  end

  @doc """
  Simulates the numbers of the sales invoices from `date` on, by month, see
  `Numbering.upcoming_numbers/3`. Takes the options of `next_sales_invoice_number/3`, and
  `settings` instead of the organization's saved choices, to show what a change would give.
  """
  @spec upcoming_sales_invoice_numbers(Date.t(), Numbering.settings(), keyword(), keyword()) :: [
          {Date.t(), [String.t()]}
        ]
  def upcoming_sales_invoice_numbers(date, settings, opts, options \\ []) do
    documents = Numbering.read_numbered(opts)
    format = Numbering.new_invoice_format(documents, settings, options)

    documents |> Enum.map(& &1.invoice_number) |> Numbering.upcoming_numbers(format, date)
  end

  @doc """
  Returns the next invoice number of every format worth suggesting on `date`, the one
  `next_sales_invoice_number/3` gives first, see `Numbering.suggestions/5`. Takes the same options.
  """
  @spec get_next_numbers_for_series(Date.t(), keyword(), keyword()) :: [String.t()]
  def get_next_numbers_for_series(date, opts, options \\ []) do
    documents = Numbering.read_numbered(opts, options[:omit_invoice_id])
    organization = organization(opts)

    Numbering.suggestions(
      documents,
      date,
      organization,
      Numbering.organization_initials(organization.name),
      options
    )
  end

  # Callers pass either `scope:` or the `actor:`/`tenant:` options of an action context.
  defp organization(opts) do
    tenant =
      case Keyword.fetch(opts, :scope) do
        {:ok, scope} -> Ash.Scope.to_opts(scope)[:tenant]
        :error -> Keyword.fetch!(opts, :tenant)
      end

    Core.get_organization!(tenant, opts)
  end
end
