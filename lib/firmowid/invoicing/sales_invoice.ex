# credo:disable-for-this-file ExDNA.Credo
# credo:disable-for-this-file AshCredo.Check.Refactor.LargeResource
# This resource centralizes invoice lifecycle, numbering, and KSeF behaviors; reducing
# duplication requires extracting multiple actions/helpers into shared modules across boundaries.
defmodule Firmowid.Invoicing.SalesInvoice do
  @moduledoc """
  Ash resource for sales invoices.

  ## Read Actions

    * `:read` — basic primary read for framework and relationship reads
    * `:list` — application listing with optional filters: `date_from`, `date_to`,
      `date_field` (`:issue_date` | `:sale_date` | `:due_date` | `:any`),
      `kind` (`:vat` | `:kor` | `:advance` | `:settlement` | `:kor_advance` | `:kor_settlement`),
      `reconciliation` (`:pending` | `:matched` | `:skipped`),
      `submission` (`:draft` | `:confirmed`), `ids`, `amount_from`/`amount_to` (absolute value,
      inclusive), `documents` (every document on its own, see below), `inserted_from` (inclusive),
      `inserted_to` (exclusive). It lists each invoice once, with its dates and amount compared
      after its corrections, unless the caller asks for documents: with `documents`, a `kind`
      or `ids`
    * `:by_id` — single record by ID, preloads items, transactions, corrections, corrected_invoice
    * `:by_share_token` — public invoice projection by share token (cross-tenant)

  ## Write Actions

  Creates name where an invoice comes from, updates name a move between its states.

    * `:draft` — save a complete, unnumbered VAT or advance invoice
    * `:issue` — issue a new VAT or advance invoice today and queue its KSeF submission atomically
    * `:correct` — issue a correction invoice (KOR), in offline24 mode when the organization works in it, and queue its KSeF submission
    * `:import_from_ksef` — record an invoice issued outside Firmowid that KSeF already stores
    * `:revise` — revise a saved draft
    * `:finalize` — number a draft, issued today, and queue its KSeF submission atomically
    * `:return_to_draft` — withdraw an invoice KSeF did not accept back to a draft
    * `:destroy` — delete invoice (only if not KSeF-submitted)
    * `:discard_draft` — delete a draft
    * `:skip_for_matching` / `:restore_for_matching` — set or clear skip_invoicing
    * `:release_overpaid_amount` — free what the linked transfers pay above the amount due
    * `:generate_share_token` — generate or return existing share token
    * `:revoke_share_token` — remove the share token, so its public link stops working
    * `:start_ksef_submission` — lock an issued invoice while it is sent to KSeF
    * `:record_ksef_submission` — record the KSeF session, invoice reference, checksum and storage date
    * `:confirm_in_ksef` — record the KSeF number of an accepted invoice
    * `:withdraw_ksef_submission` — unlock an invoice KSeF did not accept
    * `:lock_outside_ksef` — record why an invoice was issued outside KSeF and lock it
    * `:freeze_offline_xml` — keep the FA(3) document of an invoice issued in offline24 mode
    * `:record_offline_rejection` — remember the offline24 document KSeF rejected
    * `:resend_to_ksef` — send an offline24 invoice KSeF did not accept again

  `:issue`, `:finalize` and `:correct` take `outside_ksef`, which issues the document outside KSeF
  when the law allows it (see `Firmowid.Ksef.Obligation`): it is locked at once and never sent.

  ## Generic Actions

    * `:preview_invoice` / `:preview_correction` — read-only validated document previews
    * `:cancel` — cancel an issued invoice via zero-quantity correction
    * `:copy_to_draft` — save a copy of an invoice as a new draft
    * `:create_client_link` / `:revoke_client_link` — the public link of an invoice and its corrections
    * `:create_payment_reminder` — the text asking the client to pay an overdue invoice, for the user to send
    * `:send_email` — e-mail an issued invoice to its buyer on request
    * `:send_payment_reminder` — e-mail a payment reminder for an overdue invoice to its buyer on request
    * `:wait_for_ksef_submissions` — wait for KSeF to accept or reject issued invoices
    * `:get_next_number` — get next available invoice number for date/format/series
    * `:validate_number` — validate an invoice number (format, duplicate, gap)
  """
  use Ash.Resource,
    simple_notifiers: [Firmowid.Core.Notifiers.InboxChanged],
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshEvents.Events, AshOban],
    notifiers: [Ash.Notifier.PubSub]

  use Gettext, backend: Firmowid.Gettext

  import Ash.Expr, only: [expr: 1]

  alias AshMoney.Types.Money
  alias AshOban.Checks.AshObanInteraction
  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Core.Organization
  alias Firmowid.Finances
  alias Firmowid.Invoicing, as: InvoicingDomain
  alias Firmowid.Invoicing.Actions.ClientLink
  alias Firmowid.Invoicing.Actions.PaymentReminder
  alias Firmowid.Invoicing.Actions.SendInvoiceEmail
  alias Firmowid.Invoicing.Actions.SendPaymentReminder
  alias Firmowid.Invoicing.Calculations.TaxIdType
  alias Firmowid.Invoicing.Changes
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.MarginScheme
  alias Firmowid.Invoicing.Preparations.FilterByDateField
  alias Firmowid.Invoicing.SalesInvoice.Dispatchers.Communication
  alias Firmowid.Invoicing.SalesInvoice.NumberFormat
  alias Firmowid.Invoicing.SalesInvoice.Numbering
  alias Firmowid.Invoicing.SalesInvoice.Preview
  alias Firmowid.Invoicing.SalesInvoiceCorrectionShare
  alias Firmowid.Invoicing.SalesInvoiceEmailDelivery
  alias Firmowid.Invoicing.SalesInvoiceExpectedTransaction
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.SalesInvoiceKsefSubmission
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.Invoicing.Services.SalesInvoiceCopy
  alias Firmowid.Invoicing.Signals
  alias Firmowid.Invoicing.TransferTitle
  alias Firmowid.Invoicing.Types.InvoiceInput
  alias Firmowid.Invoicing.Validations
  alias Firmowid.Invoicing.VatExemption
  alias Firmowid.Ksef.VatRate
  alias Firmowid.LocalDate
  alias Firmowid.Preparations.FilterByAmount
  alias Firmowid.Resource
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Taxes.Changes.RecalculateForecasts

  require Firmowid.Invoicing.SalesInvoice.EffectiveFields, as: EffectiveFields
  require Resource

  # A draft is the complete invoice except for its number; issuance dates it today.
  @draft_fields Keyword.keys(InvoiceInput.subtype_constraints()[:fields]) --
                  [
                    :sales_invoice_items,
                    :settlement_entries,
                    :third_parties,
                    :invoice_number,
                    :issue_date,
                    :correction_reason,
                    :correction_effect
                  ]
  # An imported document arrives complete, with the seller and dates the other software issued,
  # and already locked like an invoice KSeF confirmed.
  @ksef_import_fields (@draft_fields --
                         [
                           :counterparty_id,
                           :internal_note,
                           :skip_invoicing,
                           :should_send_emails,
                           :paid_on
                         ]) ++
                        [
                          :invoice_number,
                          :issue_date,
                          :correction_reason,
                          :correction_effect,
                          :seller_nip,
                          :seller_vat_prefix,
                          :seller_display_name,
                          :seller_address,
                          :seller_account_swift,
                          :seller_account_own_bank,
                          :seller_account_bank_name,
                          :seller_account_description,
                          :split_payment,
                          :margin_scheme,
                          :payment_description,
                          :ksef_number,
                          :ksef_invoice_checksum,
                          :ksef_permanent_storage_date,
                          :corrected_invoice_number,
                          :corrected_invoice_date,
                          :locked_at
                        ]

  @outside_ksef_description "Issue the invoice outside KSeF. Allowed only for a sale to a private person who does not " <>
                              "buy for a business; refused otherwise."

  # A correction corrects one document: an invoice (KOR), an advance invoice (KOR_ZAL) or a
  # settlement invoice (KOR_ROZ).
  @correction_kinds [:kor, :kor_advance, :kor_settlement]

  @doc """
  The kinds of a correction invoice, whichever document they correct.

  Use it pinned in an Ash expression, as in `ksef_invoice_kind in ^SalesInvoice.correction_kinds()`.
  """
  @spec correction_kinds() :: [atom()]
  def correction_kinds, do: @correction_kinds

  @doc "Whether the kind, or the `ksef_invoice_kind` of the invoice, is that of a correction."
  @spec correction?(map() | atom()) :: boolean()
  def correction?(kind) when is_atom(kind), do: kind in @correction_kinds
  def correction?(%{ksef_invoice_kind: kind}), do: correction?(kind)

  @doc "Matches a correction kind in guards, function heads and `case` clauses."
  defguard is_correction_kind(kind) when kind in @correction_kinds

  @doc """
  The title the buyer pays the invoice with. `:is_corrected` must be loaded.

  A company with a Polish NIP gets the KSeF number in it (`Firmowid.Invoicing.TransferTitle`).
  Whether both sides are active VAT payers counts on the day of payment, which nobody knows here,
  and a payer without the duty may give the number too. A buyer registered for VAT in Poland has a
  NIP, so consumers and buyers invoiced on a foreign tax ID get the invoice number alone.

  The Ministry of Finance does not say which KSeF number pays a corrected invoice, so a correction
  and an invoice that has one keep the invoice number alone.
  """
  @spec transfer_title(map()) :: String.t() | nil
  def transfer_title(invoice) do
    if correction?(invoice) or invoice.is_corrected or not polish_company?(invoice),
      do: invoice.invoice_number,
      else: TransferTitle.build(invoice.ksef_number, invoice.invoice_number)
  end

  defp polish_company?(invoice),
    do: CountryCodes.tax_id_type(invoice.buyer_country, invoice.buyer_pesel, invoice.buyer_type) == :nip

  postgres do
    table "sales_invoices"
    repo Firmowid.Repo

    references do
      reference :corrected_invoice, match_tenant?: true, on_delete: :restrict
    end

    custom_statements do
      statement :allow_pending_sales_invoice_entity_tags do
        up "DROP TRIGGER sales_invoice_entity_tag_taggable_trigger ON sales_invoice_entity_tags;"

        down """
        CREATE TRIGGER sales_invoice_entity_tag_taggable_trigger
        BEFORE INSERT ON sales_invoice_entity_tags
        FOR EACH ROW EXECUTE FUNCTION check_sales_invoice_entity_tag_taggable();
        """
      end
    end

    # `Changes.SetCurrencyRates` gives every line of an issued foreign-currency invoice its rate.
    check_constraints do
      check_constraint :currency_rate_source,
                       "sales_invoices_issued_foreign_currency_has_rates",
                       check: """
                       invoice_number IS NULL OR currency IS NULL OR currency = 'PLN'
                       OR currency_rate_source IS NOT NULL
                       """,
                       message: "must be set on an issued invoice in a foreign currency"

      # Only a correction of an invoice issued outside KSeF states its own corrected invoice:
      # every other correction links the invoice it corrects instead.
      check_constraint :corrected_invoice_number,
                       "sales_invoices_corrected_invoice_reference_only_outside_ksef",
                       check: """
                       (corrected_invoice_number IS NULL AND corrected_invoice_date IS NULL)
                       OR (
                         COALESCE(ksef_invoice_kind IN ('kor', 'kor_advance', 'kor_settlement'), false)
                         AND corrected_invoice_id IS NULL
                         AND corrected_invoice_number IS NOT NULL AND corrected_invoice_date IS NOT NULL
                       )
                       """,
                       message: "may name a corrected invoice only on a correction of one issued outside KSeF"

      # An invoice issued outside KSeF is final at once, and KSeF never gets it.
      check_constraint :ksef_exemption,
                       "sales_invoices_outside_ksef_is_final",
                       check: """
                       ksef_exemption IS NULL OR (
                         invoice_number IS NOT NULL AND locked_at IS NOT NULL
                         AND ksef_number IS NULL AND ksef_offline_xml IS NULL
                       )
                       """,
                       message: "may be set only on an issued, locked invoice KSeF does not have"

      # Mirrors `Validations.ValidateBuyerOtherTaxId`, so no write path can mark another buyer.
      check_constraint :buyer_other_tax_id,
                       "sales_invoices_buyer_other_tax_id_only_eu_company",
                       check: Validations.ValidateBuyerOtherTaxId.check_constraint(),
                       message: "may mark only the tax ID of a company in another EU country"
    end

    custom_indexes do
      # The target of references with `match_tenant?`.
      index [:id], unique: true, concurrently: true
    end
  end

  # Whether an invoice is paid or skipped stays hidden from those who only issue invoices.
  field_policies do
    # `reconciliation_status` is private; every other private field stays readable through `:*`.
    private_fields :include

    field_policy [
      :reconciliation_status,
      :skip_invoicing,
      :transferred_amount,
      :outstanding_amount,
      :has_payment_on_correction
    ] do
      forbid_if {ActorRole, role: :sales_invoicing}
      authorize_if always()
    end

    field_policy :* do
      authorize_if always()
    end
  end

  events do
    event_log Firmowid.Events.Event

    only_actions [
      :connect_transactions,
      :disconnect_transactions,
      :disconnect_all_transactions,
      :release_overpaid_amount
    ]
  end

  oban do
    scheduled_actions do
      schedule :dispatch_overdue_sales_invoice_reminders, "15 7 * * *" do
        action :dispatch_overdue_sales_invoice_reminders
        queue :invoicing
        list_tenants {Firmowid.Invoicing.SalesInvoice.OrganizationTenantList, []}

        worker_module_name Firmowid.Invoicing.SalesInvoice.Worker.DispatchOverdueSalesInvoiceReminders
      end
    end
  end

  code_interface do
    # Reads
    define :by_id, args: [:id], action: :by_id
    define :get, args: [:id], action: :by_id
    define :read, action: :read
    define :list, action: :list
    define :by_share_token, args: [:token]

    define :public_shared_chain,
      action: :public_shared_chain,
      args: [:root_invoice_id, :root_share_token]

    # Writes
    define :draft, action: :draft
    define :correct, action: :correct
    define :import_from_ksef, action: :import_from_ksef
    define :revise, action: :revise
    define :return_to_draft, action: :return_to_draft
    define :wait_for_ksef_submissions, args: [:invoice_ids]
    define :destroy, action: :destroy
    define :cancel, args: [:invoice_id], action: :cancel
    define :release_overpaid_amount, action: :release_overpaid_amount
    define :update_internal_note, args: [:internal_note], action: :update_internal_note
    define :generate_share_token, action: :generate_share_token
    define :revoke_share_token, action: :revoke_share_token
    define :match_pending_invoices, args: [:signal]
    define :dispatch_ksef_confirmation, args: [:signal]
    define :start_ksef_submission, action: :start_ksef_submission
    define :record_ksef_submission, action: :record_ksef_submission
    define :confirm_in_ksef, action: :confirm_in_ksef
    define :withdraw_ksef_submission, action: :withdraw_ksef_submission
    define :lock_outside_ksef, action: :lock_outside_ksef
    define :freeze_offline_xml, action: :freeze_offline_xml
    define :record_offline_rejection, action: :record_offline_rejection
    define :resend_to_ksef, action: :resend_to_ksef
    define :denormalize_item_names, action: :denormalize_item_names

    # Invoice numbering
    define :get_next_number, args: [:date, {:optional, :series}, {:optional, :omit_invoice_id}]
    define :validate_number, args: [:invoice_number, :issue_date, {:optional, :omit_invoice_id}]

    define :dispatch_overdue_sales_invoice_reminders,
      action: :dispatch_overdue_sales_invoice_reminders
  end

  actions do
    defaults [:read]

    read :list do
      description "List sales invoices with search, status, and reconciliation filters."

      pagination do
        required? false
        keyset? true
        max_page_size 100
      end

      argument :date_from, :date, description: "Inclusive start of the date_field range (YYYY-MM-DD)."

      argument :date_to, :date, description: "Inclusive end of the date_field range (YYYY-MM-DD)."

      argument :query, :string,
        constraints: [max_length: 500],
        description: "Full-text search over buyer names, tax ID, email and description, invoice number and item names."

      argument :currency, :string,
        description: "ISO currency code, e.g. PLN. Never add up amounts in different currencies."

      argument :amount_from, :decimal, description: "Minimum gross amount, inclusive, compared as an absolute value."

      argument :amount_to, :decimal, description: "Maximum gross amount, inclusive, compared as an absolute value."

      argument :documents, :boolean,
        default: false,
        description:
          "List every document on its own, a correction next to the invoice it corrects, and compare " <>
            "each document's own dates and amount. By default each invoice is listed once in its state " <>
            "after corrections."

      argument :date_field, :atom do
        constraints one_of: [:issue_date, :sale_date, :due_date, :any]
        default :issue_date

        description "Date compared with date_from and date_to; any matches either issue_date or sale_date."
      end

      argument :kind, :atom do
        constraints one_of: [:vat, :kor, :advance, :settlement, :kor_advance, :kor_settlement]

        description "Document kind: vat for a regular invoice, kor for a correction, " <>
                      "advance for an advance invoice (KSeF ZAL), settlement for a settlement " <>
                      "invoice (KSeF ROZ), which leaves out the advances it settles, and " <>
                      "kor_advance or kor_settlement for a correction of an advance or a " <>
                      "settlement invoice."
      end

      argument :overdue_on, :date,
        description: "Only unpaid transfer invoices overdue on this date, using corrected dates and amounts."

      argument :reconciliation, :atom do
        constraints one_of: [:pending, :matched, :skipped]

        description "Payment matching with bank transactions: pending still waits for a payment or for the " <>
                      "rest of it, so an invoice paid in part is pending unless skipped (outstanding_amount is what is left), " <>
                      "matched is paid whole by the linked transactions, has the expected payment of an " <>
                      "invoice paid on issue, or is a paid advance correction or a settlement invoice its " <>
                      "advances cover in full, skipped is excluded from matching."
      end

      argument :submission, :atom do
        constraints one_of: [:draft, :confirmed]

        description "draft returns unnumbered drafts; confirmed returns issued invoices with a number, " <>
                      "whatever their KSeF status."
      end

      argument :ids, {:array, :uuid_v7}, description: "Return only invoices with these IDs."

      argument :inserted_from, :utc_datetime,
        description: "Inclusive lower bound of when the invoice was recorded in Firmowid, not its document date."

      argument :inserted_to, :utc_datetime,
        description: "Exclusive upper bound of when the invoice was recorded in Firmowid, not its document date."

      argument :buyer_type, :atom, constraints: [one_of: [:company, :individual]]
      argument :is_cash, :boolean, description: "When true, return only invoices paid in cash."
      argument :is_reverse_charge, :boolean, description: "Filter by reverse-charge VAT."

      argument :limit, :integer do
        constraints min: 1
        description "Page size, at most 100."
      end

      argument :listing_sort, :atom,
        constraints: [one_of: [:newest, :oldest]],
        description: "Order by issue date, newest or oldest first."

      validate compare(:date_to, greater_than_or_equal_to: :date_from),
        where: [present(:date_from), present(:date_to)],
        message: "Must be on or after date_from"

      prepare fn query, _context ->
        case Ash.Query.get_argument(query, :currency) do
          nil -> query
          currency -> Ash.Query.set_argument(query, :currency, String.upcase(currency))
        end
      end

      validate one_of(:currency, Enum.map(Elixir.Money.known_currencies(), &to_string/1)),
        message: "Must be a recognized currency code"

      # Date filtering — conditional on date_field
      prepare {FilterByDateField, effective?: true} do
        where argument_does_not_equal(:documents, true)
      end

      prepare {FilterByDateField, []} do
        where argument_equals(:documents, true)
      end

      prepare {Firmowid.Preparations.ParadeDBSearch,
               columns:
                 ~w(buyer_full_name buyer_given_name buyer_surname invoice_number buyer_email buyer_description buyer_id item_names)a}

      # Kind filter
      prepare build(filter: expr(ksef_invoice_kind == ^arg(:kind))) do
        where present(:kind)
      end

      prepare build(filter: expr(amount[:currency] == ^arg(:currency))) do
        where present(:currency)
      end

      prepare {FilterByAmount, field: :effective_amount} do
        where argument_does_not_equal(:documents, true)
      end

      prepare {FilterByAmount, []} do
        where argument_equals(:documents, true)
      end

      # An invoice in Firmowid stands for its corrections: they are its state, not invoices of their own.
      # A collective correction is folded into the invoices it corrects through its shares.
      prepare build(
                filter:
                  expr(
                    ksef_invoice_kind not in ^@correction_kinds or
                      (is_nil(corrected_invoice_id) and not exists(given_correction_shares, true))
                  )
              ) do
        where [argument_does_not_equal(:documents, true), absent(:kind), absent(:ids)]
      end

      prepare build(
                filter:
                  expr(
                    not is_paid_advance_correction and
                      effective_due_date < ^arg(:overdue_on) and
                      outstanding_amount[:amount] > 0 and
                      effective_payment_method == :transfer and
                      skip_invoicing == false and
                      awaiting_history_reconciliation == false and
                      not exists(expected_transactions, true) and
                      not has_payment_on_correction
                  )
              ) do
        where present(:overdue_on)
      end

      prepare build(filter: expr(reconciliation_status == ^arg(:reconciliation))) do
        where present(:reconciliation)
      end

      # :draft — no invoice_number assigned yet
      prepare build(filter: expr(is_nil(invoice_number))) do
        where argument_equals(:submission, :draft)
      end

      # :confirmed — has invoice_number
      prepare build(filter: expr(not is_nil(invoice_number))) do
        where argument_equals(:submission, :confirmed)
      end

      # Filter by IDs
      prepare build(filter: expr(id in ^arg(:ids))) do
        where present(:ids)
      end

      prepare build(filter: expr(inserted_at >= ^arg(:inserted_from))) do
        where present(:inserted_from)
      end

      prepare build(filter: expr(inserted_at < ^arg(:inserted_to))) do
        where present(:inserted_to)
      end

      prepare build(filter: expr(buyer_type == ^arg(:buyer_type))) do
        where present(:buyer_type)
      end

      prepare build(filter: expr(payment_method == :cash)) do
        where argument_equals(:is_cash, true)
      end

      prepare build(filter: expr(is_reverse_charge == true)) do
        where argument_equals(:is_reverse_charge, true)
      end

      prepare build(sort: [issue_date: :desc, id: :asc]) do
        where absent(:query)
      end

      prepare build(limit: arg(:limit)) do
        where present(:limit)
      end

      prepare Firmowid.Invoicing.Preparations.SortInvoiceListing
    end

    read :by_id do
      description "Fetch a sales invoice by ID."
      get_by [:id]
    end

    read :by_external_id do
      description "Fetch the sales invoice issued for another system's order ID."
      get_by [:external_id]
    end

    read :public_shared_chain do
      description "Fetch the root shared invoice and its corrections authorized by the root share token."

      argument :root_invoice_id, :uuid_v7, allow_nil?: false
      argument :root_share_token, :string, allow_nil?: false

      filter expr(
               (id == ^arg(:root_invoice_id) and share_token == ^arg(:root_share_token)) or
                 (corrected_invoice_id == ^arg(:root_invoice_id) and
                    corrected_invoice.share_token == ^arg(:root_share_token))
             )
    end

    action :by_share_token, :map do
      description "Fetch the shared invoice chain, VAT display setting, logo URL and Firmowid branding authorized by its public token."
      constraints preserve_nil_values?: true
      allow_nil? true
      argument :token, :string, allow_nil?: false

      run Firmowid.Invoicing.Actions.FetchSharedInvoice
    end

    # -- Write actions ---------------------------------------------------------

    create :draft do
      description "Save a complete VAT invoice without a number. Finalizing it later dates it that day."
      primary? true
      accept @draft_fields
      argument :input, InvoiceInput
      argument :sales_invoice_items, {:array, :map}
      argument :settlement_entries, {:array, :map}
      argument :third_parties, {:array, :map}
      argument :confirmation_id, :uuid_v7, public?: false

      change Changes.ApplyInvoiceInput

      change set_attribute(:id, arg(:confirmation_id)) do
        where present(:confirmation_id)
      end

      pipe_through [:prepare_invoice_body, :apply_invoice_body]

      validate Validations.CompleteInvoice
      validate Validations.ValidatePositiveItemQuantities

      pipe_through [:buyer_tax_id, :buyer_name, :internal_note]
    end

    create :issue do
      description "Issue a new invoice dated today and, unless it is issued outside KSeF, queue its KSeF submission in the same transaction."
      accept [:invoice_number | @draft_fields]
      argument :input, InvoiceInput
      argument :sales_invoice_items, {:array, :map}
      argument :settlement_entries, {:array, :map}
      argument :third_parties, {:array, :map}
      argument :confirmation_id, :uuid_v7

      argument :outside_ksef, :boolean do
        allow_nil? false
        default false
        description @outside_ksef_description
      end

      # Set only by :issue_from_api, which first checks that no invoice has it.
      argument :external_id, :string, public?: false

      # Set only by the invoice of a Stripe payment made by a method FA(3) has no code for, such as
      # Przelewy24 or PayPal: the invoice names it (PlatnoscInna) instead of a payment method.
      argument :payment_description, :string, public?: false

      change Changes.LockIssuance
      change Changes.ApplyInvoiceInput
      change set_attribute(:external_id, arg(:external_id)), where: present(:external_id)

      change set_attribute(:payment_description, arg(:payment_description)),
        where: present(:payment_description)

      change set_attribute(:payment_method, nil), where: present(:payment_description)

      change set_attribute(:id, arg(:confirmation_id)) do
        where present(:confirmation_id)
      end

      pipe_through [:prepare_invoice_body, :apply_invoice_body]
      change Changes.RememberCashAccounting
      change Changes.ExpectPayment
      change Changes.FreezeOfflineDocument, where: argument_equals(:outside_ksef, false)
      change Changes.SendOfflineInvoice, where: argument_equals(:outside_ksef, false)
      # Last, so the submission job is queued only after every other write of this transaction.
      change Changes.SubmitIssuedInvoice, where: argument_equals(:outside_ksef, false)
      change Changes.IssueOutsideKsef, where: argument_equals(:outside_ksef, true)
      # Captures the analytics event for the path that issued the invoice, once it is committed.
      change Changes.CaptureInvoiceCreated

      validate present(:invoice_number) do
        message gettext_noop("Choose an invoice number before issuing the invoice.")
      end

      validate Validations.CheckInvoiceNumberFree
      # Again under the lock, for a number another issuance took in the meantime.
      validate Validations.CheckInvoiceNumberFree, before_action?: true

      validate Validations.CompleteInvoice
      validate Validations.ValidatePositiveItemQuantities

      pipe_through [:buyer_tax_id]
      validate {Validations.ValidateEuVatNumber, other_tax_id_field: :buyer_other_tax_id}
      pipe_through [:buyer_name, :internal_note]
    end

    create :correct do
      description "Issue a correction of an issued invoice and, unless it is issued outside KSeF, queue its KSeF submission in the same transaction."

      accept [
        :invoice_number,
        :issue_date,
        :sale_date,
        :due_date,
        :correction_reason,
        :correction_effect,
        :payment_method,
        :payment_description,
        :currency,
        :seller_account_number,
        :seller_account_swift,
        :seller_account_own_bank,
        :seller_account_bank_name,
        :seller_account_description,
        :vat_exemption_type,
        :vat_exemption_basis,
        :buyer_type,
        :buyer_id,
        :buyer_full_name,
        :buyer_given_name,
        :buyer_surname,
        :buyer_pesel,
        :buyer_display_name,
        :buyer_address,
        :buyer_country,
        :buyer_address_country,
        :buyer_email,
        :buyer_phone,
        :buyer_description,
        :should_send_emails,
        :is_reverse_charge,
        :is_cash_account,
        :split_payment,
        :related_parties,
        :receipt_invoice
      ]

      argument :original_invoice_id, :uuid_v7, allow_nil?: false
      argument :sales_invoice_items, {:array, :map}
      argument :third_parties, {:array, :map}
      argument :input, InvoiceInput
      argument :confirmation_id, :uuid_v7
      argument :preview?, :boolean, default: false, public?: false

      argument :outside_ksef, :boolean do
        allow_nil? false
        default false
        description @outside_ksef_description
      end

      argument :confirm_corrected_buyer_vat_id, :boolean,
        default: false,
        description: "Repeat a corrected invoice's buyer VAT number that breaks its country's format."

      change Changes.LockIssuance
      change Changes.ApplyInvoiceInput
      change set_new_attribute(:issue_date, &LocalDate.today/0)

      change set_attribute(:id, arg(:confirmation_id)) do
        where present(:confirmation_id)
      end

      change {Changes.PrepareCorrection, []}
      change Changes.InheritItemMarkers
      change Changes.PrepareInvoiceItems

      # Rates the invoice would not be issued with today stay unless its reverse charge changes.
      change {Changes.NormalizeReverseChargeVatRates, source: :argument, field: :sales_invoice_items} do
        where Validations.CorrectedRatesNormalized
      end

      # After the rates are prepared, so a line matches the corrected one only at the rate it is
      # issued with.
      change Changes.InheritStatedAmounts

      change Changes.SetCurrencyRates
      change manage_relationship(:sales_invoice_items, type: :direct_control)
      change Changes.SetItemNames

      change Changes.PrepareThirdParties
      change Changes.CorrectThirdParties
      validate {Validations.ValidateThirdParties, correction?: true}
      change manage_relationship(:third_parties, type: :direct_control)

      change {Changes.ValidateCountryCode, field: :buyer_country}
      change {Changes.ValidateCountryCode, field: :buyer_address_country}

      # A correction is issued offline too, once KSeF numbered the invoice it corrects.
      change Changes.FreezeOfflineDocument do
        where [argument_equals(:preview?, false), argument_equals(:outside_ksef, false)]
      end

      change Changes.SendOfflineInvoice do
        where [argument_equals(:preview?, false), argument_equals(:outside_ksef, false)]
      end

      # Last, so the submission job is queued only after every other write of this transaction.
      change Changes.SubmitIssuedInvoice do
        where [argument_equals(:preview?, false), argument_equals(:outside_ksef, false)]
      end

      change Changes.IssueOutsideKsef do
        where [argument_equals(:preview?, false), argument_equals(:outside_ksef, true)]
      end

      validate present(:invoice_number) do
        where argument_equals(:preview?, false)
        message gettext_noop("Field is required")
      end

      validate Validations.CheckInvoiceNumberFree do
        where argument_equals(:preview?, false)
      end

      # Again under the lock, for a number another issuance took in the meantime.
      validate Validations.CheckInvoiceNumberFree, before_action?: true

      validate string_length(:correction_reason, max: 256),
        message: gettext_noop("The correction reason can be at most 256 characters")

      validate {Validations.CompleteInvoice, as_in_ksef?: true}

      pipe_through [:buyer_tax_id]

      validate {Validations.ValidateEuVatNumber,
                confirmation_argument: :confirm_corrected_buyer_vat_id, other_tax_id_field: :buyer_other_tax_id}

      pipe_through [:buyer_name_in_ksef, :internal_note]
    end

    create :import_from_ksef do
      description "Record an invoice issued outside Firmowid that KSeF already stores."
      accept @ksef_import_fields

      argument :sales_invoice_items, {:array, :map},
        description: "The lines after the document; nil for a correction that lists none."

      argument :corrected_invoice_ksef_number, :string
      argument :corrected_invoice_ksef_numbers, {:array, :string}, default: []
      argument :corrected_invoice_count, :integer, default: 1
      argument :corrected_lines, {:array, :map}

      argument :corrected_difference_lines, {:array, :map},
        description: "The lines a correction that lists only its differences changes."

      argument :ksef_gross_total, :decimal, allow_nil?: false
      argument :ksef_vat, :map, allow_nil?: false
      argument :stated_vat_pln, :map

      argument :ksef_amount_before, :decimal,
        description: "The amount a correction of an advance or a settlement invoice states before it (P_15ZK)."

      argument :advance_invoice_ksef_numbers, {:array, :string},
        default: [],
        description: "The KSeF numbers of the advance invoices a settlement invoice settles."

      argument :settlement_entries, {:array, :map}, default: []
      argument :third_parties, {:array, :map}, default: []

      change Changes.LinkCorrectedKsefInvoice
      change Changes.RecordCollectiveCorrectionShares
      change Changes.ComposeCorrectedItems

      # Locked from the start, so its item names are set before it is saved.
      change fn changeset, _context ->
        names =
          changeset
          |> Ash.Changeset.get_argument(:sales_invoice_items)
          |> List.wrap()
          |> Enum.map_join(" ", & &1.name)

        Ash.Changeset.force_change_attribute(changeset, :item_names, names)
      end

      # Only an import keeps the VAT the document states in PLN for itself.
      change set_attribute(:stated_vat_pln, arg(:stated_vat_pln))

      # The document's own VAT rates are kept, so no reverse-charge normalization here.
      change Changes.PrepareInvoiceItems
      change {Changes.SetCurrencyRates, from_document?: true}
      change manage_relationship(:sales_invoice_items, type: :direct_control)
      # Before its entries are managed, as it sets them.
      change Changes.LinkSettledKsefAdvances
      change manage_relationship(:settlement_entries, type: :direct_control)
      change Changes.PrepareThirdParties
      change manage_relationship(:third_parties, type: :direct_control)
      change {Changes.ValidateCountryCode, field: :buyer_country}
      change {Changes.ValidateCountryCode, field: :buyer_address_country}

      change {Changes.BindInvoiceCounterparty,
              tax_id: :buyer_id, country: :buyer_country, type: :buyer_type, pesel: :buyer_pesel}

      # Only a VAT invoice and a standalone correction await history reconciliation; a correction
      # settled with the invoice it corrects is not read on its own.
      change Changes.ReconcileHistory
      # An advance invoice from other software documents a payment received like one issued here:
      # it has no payment term, and its payment is expected as a transaction.
      change Changes.PayOnIssue, where: [attribute_equals(:ksef_invoice_kind, :advance)]
      change Changes.ExpectPayment
      # Last, to compare the saved invoice and its items with the KSeF document.
      change Changes.VerifyImportedDocument
      # After the check, which bounds the difference it settles.
      change Changes.MatchStatedAmountDue

      validate {Validations.CompleteInvoice, as_in_ksef?: true}

      pipe_through [:buyer_tax_id, :buyer_name_in_ksef]
    end

    update :revise do
      description "Revise a saved, unnumbered VAT invoice draft."
      primary? true
      require_atomic? false
      accept @draft_fields -- [:skip_invoicing]
      argument :input, InvoiceInput
      argument :sales_invoice_items, {:array, :map}
      argument :settlement_entries, {:array, :map}
      argument :third_parties, {:array, :map}

      change Changes.ApplyInvoiceInput
      change filter(expr(is_draft and not is_correction))
      pipe_through [:prepare_invoice_body]

      # A null list (agents send one for "unchanged") keeps the saved items, and the saved
      # settlement entries (see Changes.PrepareSettlementEntries).
      change fn changeset, _context ->
        case Ash.Changeset.fetch_argument(changeset, :sales_invoice_items) do
          {:ok, nil} -> Ash.Changeset.delete_argument(changeset, :sales_invoice_items)
          _items -> changeset
        end
      end

      pipe_through [:apply_invoice_body]

      validate Validations.InvoiceDraft
      validate {Validations.CheckIfLocked, []}, always_atomic?: true
      validate Validations.CompleteInvoice
      validate Validations.ValidatePositiveItemQuantities

      pipe_through [:buyer_tax_id, :buyer_name, :internal_note]
    end

    update :finalize do
      description "Number a draft, date it today and, unless it is issued outside KSeF, queue its KSeF submission in the same transaction."
      require_atomic? false
      accept [:invoice_number | @draft_fields -- [:skip_invoicing]]
      argument :input, InvoiceInput
      argument :sales_invoice_items, {:array, :map}
      argument :settlement_entries, {:array, :map}
      argument :third_parties, {:array, :map}
      argument :expected_review, :map, public?: false

      argument :outside_ksef, :boolean do
        allow_nil? false
        default false
        description @outside_ksef_description
      end

      # Before the invoice's row is locked, see its moduledoc.
      change Changes.LockIssuance
      change get_and_lock_for_update()

      change Changes.VerifyInvoiceReview do
        where present(:expected_review)
      end

      change Changes.ApplyInvoiceInput
      change filter(expr(is_draft and not is_correction))
      pipe_through [:prepare_invoice_body, :apply_invoice_body]
      change Changes.RememberCashAccounting
      change Changes.ExpectPayment
      change Changes.FreezeOfflineDocument, where: argument_equals(:outside_ksef, false)
      change Changes.SendOfflineInvoice, where: argument_equals(:outside_ksef, false)
      # Last, so the submission job is queued only after every other write of this transaction.
      change Changes.SubmitIssuedInvoice, where: argument_equals(:outside_ksef, false)
      change Changes.IssueOutsideKsef, where: argument_equals(:outside_ksef, true)
      # Captures the analytics event for the path that issued the invoice, once it is committed.
      change Changes.CaptureInvoiceCreated

      validate Validations.InvoiceDraft

      validate present(:invoice_number) do
        message gettext_noop("Choose an invoice number before issuing the invoice.")
      end

      validate Validations.CheckInvoiceNumberFree
      # Again under the lock, for a number another issuance took in the meantime.
      validate Validations.CheckInvoiceNumberFree, before_action?: true

      validate {Validations.CheckIfLocked, []}, always_atomic?: true
      validate Validations.CompleteInvoice
      validate Validations.ValidatePositiveItemQuantities

      pipe_through [:buyer_tax_id]
      validate {Validations.ValidateEuVatNumber, other_tax_id_field: :buyer_other_tax_id}
      pipe_through [:buyer_name, :internal_note]
    end

    update :return_to_draft do
      description "Withdraw a VAT or advance invoice that KSeF did not accept back to an unnumbered draft."
      public? false
      require_atomic? false
      accept []

      change filter(expr(is_nil(ksef_number) and is_nil(ksef_exemption) and not is_correction))
      change Changes.SameKsefSending
      change set_attribute(:invoice_number, nil)
      change set_attribute(:locked_at, nil)
      change set_attribute(:ksef_invoice_checksum, nil)
      change Changes.ExpectPayment
    end

    update :link_counterparty do
      description "Link an unassigned invoice or draft to a counterparty, one the user confirmed, also when only the buyer name matches, or one saved with the buyer's identifiers. Keeps the issued buyer data."
      require_atomic? false
      accept []

      argument :counterparty_id, :uuid_v7, allow_nil?: false

      change filter(expr(is_nil(counterparty_id)))
      change {Changes.AttachSuggestedCounterparty, []}
    end

    destroy :destroy do
      primary? true
      description "Delete a sales invoice when deletion is allowed."
      require_atomic? false

      validate {Validations.CheckIfLocked, []}, always_atomic?: true

      validate absent(:ksef_number) do
        always_atomic? true
        message "KSeF-submitted invoices cannot be deleted"
      end

      # It may already be in the buyer's hands, and KSeF still has to receive it.
      validate absent(:ksef_offline_xml) do
        always_atomic? true
        message gettext_noop("An invoice issued offline cannot be deleted.")
      end

      change Changes.ExpectPayment
    end

    destroy :discard_draft do
      description "Delete a draft, an invoice that has no number yet."
      require_atomic? false

      validate absent(:invoice_number) do
        message gettext_noop("Only a draft can be deleted. An issued invoice is changed or cancelled with a correction.")
      end

      change filter(expr(is_draft))
    end

    update :update_internal_note do
      description "Update the internal note without changing the invoice or its KSeF submission."
      accept [:internal_note]
      pipe_through [:internal_note]
    end

    update :settle_history do
      description "Mark an invoice from a KSeF history import as reconciled, skipped when no payment was found."
      accept []
      argument :skip, :boolean, allow_nil?: false
      change set_attribute(:awaiting_history_reconciliation, false)
      change set_attribute(:skip_invoicing, true), where: [argument_equals(:skip, true)]
    end

    update :skip_for_matching do
      description "Settle an issued, unpaid invoice outside the bank; a skipped one stays unchanged."
      accept []
      require_atomic? false

      validate present(:invoice_number) do
        message gettext_noop("Only an issued invoice can be skipped.")
      end

      validate Validations.SettledOnItsOwn
      validate {Validations.NotMatched, paid_elsewhere: :has_payment_on_correction}
      change set_attribute(:skip_invoicing, true)

      change filter(
               expr(
                 is_confirmed and not has_original_invoice and
                   reconciliation_status != :matched and not has_payment_on_correction
               )
             )
    end

    update :restore_for_matching do
      description "Return a skipped invoice to payment matching; one that is not skipped stays unchanged."
      accept []
      change set_attribute(:skip_invoicing, false)
    end

    update :generate_share_token do
      description "Generate or return the public share token for this sales invoice."
      require_atomic? false
      accept []
      change {Changes.GenerateShareToken, []}
    end

    update :revoke_share_token do
      description "Remove the public share token, so the invoice's public link stops working."
      accept []
      change set_attribute(:share_token, nil)
    end

    update :denormalize_item_names do
      description "Internal action to update the denormalized item_names field. Used by SetItemNames change to avoid recursion."
      require_atomic? false
      accept [:item_names]

      validate {Validations.CheckIfLocked, []}, always_atomic?: true
    end

    update :start_ksef_submission do
      description """
      Lock an issued invoice while it is sent to KSeF, forgetting any previous attempt. Refused
      (`StaleRecord`) while another job sends it: of two jobs that start at once, one gets it.
      """

      require_atomic? false
      accept []

      argument :sending_mark, :string do
        description "Names the job that sends the invoice. Kept in place of the checksum until KSeF takes the invoice."
      end

      argument :retry?, :boolean do
        default false
        description "Whether the job was tried before, so a lock without a mark is its own."
      end

      # An interrupted attempt leaves the invoice locked, and only its own job may go on with it.
      # A lock without a mark comes from a release before the marks.
      change filter(
               expr(
                 not is_nil(invoice_number) and is_nil(ksef_number) and is_nil(ksef_exemption) and
                   (is_nil(locked_at) or ksef_invoice_checksum == ^arg(:sending_mark) or
                      (^arg(:retry?) and is_nil(ksef_invoice_checksum)))
               )
             )

      # Written even when equal to what the caller read: the sending before may have changed them since.
      change atomic_update(:locked_at, expr(now()))
      change atomic_update(:ksef_session_reference_number, expr(nil))
      change atomic_update(:ksef_invoice_checksum, expr(^arg(:sending_mark)))
    end

    update :record_ksef_submission do
      description "Record what KSeF reported about the invoice: its session, invoice reference or checksum and storage date."
      require_atomic? false

      accept [
        :ksef_session_reference_number,
        :ksef_invoice_checksum,
        :ksef_permanent_storage_date
      ]
    end

    update :confirm_in_ksef do
      description "Record the KSeF number and checksum KSeF assigned to the accepted invoice, and the session it accepted it in."
      require_atomic? false
      accept [:ksef_number, :ksef_invoice_checksum, :ksef_session_reference_number]

      validate present(:ksef_number)

      emit Signals, :sales_invoice_confirmed_in_ksef,
        fields: [sales_invoice_id: :id],
        where: [changing(:ksef_number)]
    end

    update :lock_outside_ksef do
      description "Record the exemption an invoice was issued outside KSeF on, and lock the document."
      public? false
      require_atomic? false
      accept [:ksef_exemption]
      validate present(:ksef_exemption)
      change set_attribute(:locked_at, &DateTime.utc_now/0)
      # Left by an attempt KSeF rejected, after which the invoice was a draft again.
      change set_attribute(:ksef_session_reference_number, nil)
    end

    update :freeze_offline_xml do
      description "Keep the FA(3) document of an invoice issued in offline24 mode, as KSeF will receive it."
      public? false
      require_atomic? false
      accept [:ksef_offline_xml]
    end

    update :record_offline_rejection do
      description "Remember the hash of the first offline24 document KSeF rejected, which the buyer's codes carry."
      public? false
      require_atomic? false
      accept []

      change fn changeset, _context ->
        case changeset.data do
          %{ksef_rejected_offline_hash: nil, ksef_offline_xml: xml} when is_binary(xml) ->
            hash = :sha256 |> :crypto.hash(xml) |> Base.encode64()
            Ash.Changeset.force_change_attribute(changeset, :ksef_rejected_offline_hash, hash)

          _remembered ->
            changeset
        end
      end
    end

    update :resend_to_ksef do
      description """
      Send an offline24 invoice KSeF did not accept again. After a rejection it goes as KSeF's
      technical correction: its document rendered anew with the same content, naming the rejected one.
      """

      require_atomic? false
      accept []

      change get_and_lock_for_update()

      change filter(expr(not is_nil(ksef_offline_xml) and is_nil(ksef_number) and is_nil(locked_at)))

      change Changes.RenderOfflineCorrection
      change Changes.SubmitIssuedInvoice
    end

    update :withdraw_ksef_submission do
      description "Unlock an invoice KSeF did not accept, keeping the session of the last attempt."
      require_atomic? false
      accept []
      change Changes.SameKsefSending
      change set_attribute(:ksef_number, nil)
      change set_attribute(:locked_at, nil)
      change set_attribute(:ksef_invoice_checksum, nil)
    end

    # -- Generic actions -------------------------------------------------------

    action :issue_from_api, :struct do
      description """
      Issue an invoice for another system's order, numbered in the organization's sequence. An
      order that already has an invoice gets that invoice back, in whatever state, so a retried
      request never issues a second one.
      """

      constraints instance_of: __MODULE__
      transaction? true

      argument :external_id, :string do
        allow_nil? false
        constraints max_length: 64
        description "The order's ID in the calling system; one invoice per ID."
      end

      argument :buyer_type, :atom do
        allow_nil? false
        constraints one_of: [:company, :individual]
      end

      argument :buyer_id, :string, description: "The company buyer's tax ID, such as a NIP."
      argument :buyer_full_name, :string, description: "The company buyer's name."
      argument :buyer_given_name, :string, description: "The individual buyer's given name."
      argument :buyer_surname, :string, description: "The individual buyer's surname."
      argument :buyer_address, :string, allow_nil?: false

      argument :buyer_country, :string do
        default "PL"
        description "ISO 3166-1 alpha-2 code, in either case; null means PL."
      end

      argument :buyer_address_country, :string do
        description "ISO 3166-1 alpha-2 code of the buyer's address when it is outside the country of its tax ID; null means the address is in `buyer_country`."
      end

      argument :buyer_email, :string
      argument :buyer_phone, :string

      argument :items, {:array, Firmowid.Invoicing.Types.InvoiceItemInput} do
        allow_nil? false
        constraints min_length: 1

        description "The invoice lines; `unit_price` is net, or gross on a VAT-exempt line (`vat_rate: \"zw\"`). " <>
                      "Leave `vat_rate` out for a company abroad that accounts for the VAT itself: its invoice then " <>
                      "states the reverse charge."
      end

      argument :third_parties, {:array, Firmowid.Invoicing.Types.ThirdPartyInput} do
        description "Third parties of the invoice (FA(3) Podmiot3), such as a recipient, a payer or a " <>
                      "municipality's school; a party with a NIP or internal ID gets the invoice in KSeF."
      end

      argument :sale_date, :date, description: "Defaults to the issue date, today."

      argument :paid_on, :date,
        description: "The day the buyer paid in full, by today. The invoice is then issued as paid, with no due date."

      argument :due_date, :date, description: "The payment due date of an invoice still to be paid."

      argument :payment_method, :atom do
        default :transfer
        constraints one_of: [:cash, :card, :voucher, :check, :credit, :transfer, :mobile]
      end

      argument :currency, :string, default: "PLN"

      argument :seller_account_number, :string,
        description: "The account to pay a transfer to; defaults to the organization's account for the currency."

      argument :invoice_note, :string

      argument :should_send_emails, :boolean,
        default: false,
        description:
          "E-mail the invoice once KSeF accepts it, or at once when it is issued outside KSeF: to the address of the counterparty matched by `buyer_id`, or else to `buyer_email`."

      argument :outside_ksef, :boolean do
        default false

        description "Issue the invoice outside KSeF, which needs no KSeF connection. Allowed only when the buyer is a " <>
                      "private person buying for their own use, not for a business; any other invoice is refused."
      end

      argument :numbering_format, :atom do
        default :monthly
        constraints one_of: [:monthly, :yearly]

        description "`monthly` (also for null) numbers the invoice NN/MM/YYYY[/SERIES], `yearly` [SERIES/]N/YYYY."
      end

      argument :numbering_series, :string

      run Firmowid.Invoicing.Actions.IssueFromApi
    end

    action :cancel, :struct do
      description "Cancel a VAT invoice KSeF accepted, or one issued outside KSeF, by creating a zero-value correction."
      constraints instance_of: __MODULE__
      argument :invoice_id, :uuid_v7, allow_nil?: false

      argument :correction_reason, :string,
        description: "Reason stated on the correction; omit for the default cancellation reason."

      argument :confirm_corrected_buyer_vat_id, :boolean,
        default: false,
        description: "Repeat a cancelled invoice's buyer VAT number that breaks its country's format."

      run Firmowid.Invoicing.Actions.CancelInvoice
    end

    action :copy_to_draft, :struct do
      description "Save a new draft with the data of an existing invoice after its corrections, and new dates."
      constraints instance_of: __MODULE__

      argument :invoice_id, :uuid_v7,
        allow_nil?: false,
        description: "ID of the invoice to copy."

      argument :sale_date, :date,
        allow_nil?: false,
        description: "Of the new sale; for an advance invoice the day its payment arrived."

      argument :due_date, :date,
        description: "Required, except for a copy of an advance invoice without corrections, which has none."

      run fn input, context ->
        scope = %Scope{actor: context.actor, tenant: context.tenant}

        with {:ok, draft} <-
               SalesInvoiceCopy.draft_input(
                 input.arguments.invoice_id,
                 Map.take(input.arguments, [:sale_date, :due_date]),
                 scope
               ),
             do: InvoicingDomain.draft_sales_invoice(%{input: draft}, scope: scope)
      end
    end

    action :create_client_link, :map do
      description "Return an issued invoice's public link, creating it when there is none."

      constraints fields: [
                    invoice_id: [type: :uuid, allow_nil?: false],
                    url: [type: :string, allow_nil?: false]
                  ]

      argument :invoice_id, :uuid_v7, allow_nil?: false, description: "ID of the issued invoice."
      run {ClientLink, operation: :create}
    end

    action :revoke_client_link, :map do
      description "Turn off an issued invoice's public link, also for its corrections."
      constraints fields: [invoice_id: [type: :uuid, allow_nil?: false]]
      argument :invoice_id, :uuid_v7, allow_nil?: false, description: "ID of the issued invoice."
      run {ClientLink, operation: :revoke}
    end

    action :create_payment_reminder, :map do
      description "Write the message asking the client to pay an overdue invoice, with its public link. Sends nothing."

      constraints fields: [
                    invoice_id: [type: :uuid, allow_nil?: false],
                    text: [type: :string, allow_nil?: false]
                  ]

      argument :invoice_id, :uuid_v7,
        allow_nil?: false,
        description: "ID of the overdue invoice, not of its correction."

      run PaymentReminder
    end

    action :send_email, :map do
      description "Queue the e-mail with an issued invoice to its buyer, as Firmowid sends it after issuing."

      # The counted request is saved only together with the queued e-mail.
      transaction? true

      constraints fields: [
                    invoice_id: [type: :uuid, allow_nil?: false],
                    recipient_email: [type: :string, allow_nil?: false]
                  ]

      argument :invoice_id, :uuid_v7, allow_nil?: false, description: "ID of the issued invoice."

      argument :recipient_email, :string,
        allow_nil?: false,
        description:
          "The address the user is told about: the e-mail of the invoice's counterparty, or buyer_email of the " <>
            "invoice when the counterparty has none. Another address is refused."

      run SendInvoiceEmail
    end

    action :send_payment_reminder, :map do
      description "Queue the payment reminder e-mail for an overdue invoice to its buyer, as Firmowid sends it on its own."

      # The counted request is saved only together with the queued e-mail.
      transaction? true

      constraints fields: [
                    invoice_id: [type: :uuid, allow_nil?: false],
                    recipient_email: [type: :string, allow_nil?: false]
                  ]

      argument :invoice_id, :uuid_v7, allow_nil?: false, description: "ID of the overdue invoice."

      argument :recipient_email, :string,
        allow_nil?: false,
        description:
          "The address the user is told about: the e-mail of the invoice's counterparty, or buyer_email of the " <>
            "invoice when the counterparty has none. Another address is refused."

      run SendPaymentReminder
    end

    action :preview_invoice, :struct do
      description "Validate and calculate an invoice without saving it."
      constraints instance_of: __MODULE__
      argument :invoice, InvoiceInput, allow_nil?: false

      argument :invoice_id, :uuid_v7, description: "ID of a saved draft to issue; omit for a new invoice."

      run fn input, context ->
        opts = Ash.Context.to_opts(context)

        case input.arguments[:invoice_id] do
          nil ->
            %{input: input.arguments.invoice}
            |> __MODULE__.changeset_to_draft(opts)
            |> Preview.from_changeset(opts)

          id ->
            with {:ok, invoice} <-
                   __MODULE__.by_id(
                     id,
                     Keyword.merge(opts,
                       not_found_error?: true,
                       load: [
                         :sales_invoice_items,
                         :settlement_entries,
                         :third_parties,
                         :reference_invoice,
                         :corrected_invoice
                       ]
                     )
                   ) do
              invoice
              |> __MODULE__.changeset_to_revise(%{input: input.arguments.invoice}, opts)
              |> Preview.from_changeset(opts)
            end
        end
      end
    end

    action :wait_for_ksef_submissions, {:array, :map} do
      description "Wait until KSeF accepts or rejects issued invoices, at most three minutes, and return their statuses."

      constraints items: [
                    fields: [
                      invoice_id: [type: :uuid, allow_nil?: false],
                      status: [
                        type: :atom,
                        allow_nil?: false,
                        constraints: [one_of: [:not_submitted, :submitting, :submitted, :failed]]
                      ],
                      ksef_number: [type: :string],
                      error: [type: :string]
                    ]
                  ]

      argument :invoice_ids, {:array, :uuid},
        allow_nil?: false,
        description: "IDs of the issued invoices."

      run Firmowid.Invoicing.Actions.WaitForKsefSubmissions
    end

    action :preview_correction, :struct do
      description "Validate and calculate a correction without saving it."
      constraints instance_of: __MODULE__
      argument :invoice, InvoiceInput, allow_nil?: false
      argument :original_invoice_id, :uuid_v7, allow_nil?: false

      run fn input, context ->
        opts = Ash.Context.to_opts(context)

        # A preview saves nothing; submitting the correction still requires the confirmation.
        %{
          input: input.arguments.invoice,
          original_invoice_id: input.arguments.original_invoice_id,
          confirm_corrected_buyer_vat_id: true
        }
        |> __MODULE__.changeset_to_correct(Keyword.put(opts, :private_arguments, %{preview?: true}))
        |> Preview.from_changeset(opts)
      end
    end

    action :get_next_number, :string do
      description "Return the next available invoice number for a date: in the organization's own numbering, or in the given format and series."
      argument :date, :date, allow_nil?: false
      argument :series, :string
      argument :omit_invoice_id, :uuid

      argument :format, :atom,
        constraints: [one_of: [:monthly, :yearly]],
        description: "The standard format to use, monthly when only a series is given."

      argument :buyer_type, :atom,
        constraints: [one_of: [:company, :individual]],
        description: "Who the invoice is for; read only without a format and a series."

      run fn input, context ->
        arguments = input.arguments
        opts = Ash.Context.to_opts(context)

        case {arguments[:format], arguments[:series]} do
          {nil, nil} ->
            {:ok,
             InvoicingDomain.next_sales_invoice_number(arguments.date, opts,
               buyer_type: arguments[:buyer_type],
               omit_invoice_id: arguments[:omit_invoice_id]
             )}

          {format, series} ->
            {:ok,
             opts
             |> Numbering.read_all_invoice_numbers(arguments[:omit_invoice_id])
             |> Numbering.next_number(
               NumberFormat.standard(format || :monthly, series),
               arguments.date
             )}
        end
      end
    end

    action :validate_number, {:array, :term} do
      description "Validate an invoice number and return any warnings about format, duplicates, or gaps."
      argument :invoice_number, :string, allow_nil?: false
      argument :issue_date, :date, allow_nil?: false
      argument :omit_invoice_id, :uuid

      argument :buyer_type, :atom,
        constraints: [one_of: [:company, :individual]],
        description: "Who the invoice is for, which decides the number suggested first."

      run fn input, context ->
        %{invoice_number: invoice_number, issue_date: issue_date} = input.arguments
        omit_invoice_id = input.arguments[:omit_invoice_id]
        opts = Ash.Context.to_opts(context)

        suggestions =
          InvoicingDomain.get_next_numbers_for_series(issue_date, opts,
            omit_invoice_id: omit_invoice_id,
            buyer_type: input.arguments[:buyer_type]
          )

        numbers = Numbering.read_all_invoice_numbers(opts, omit_invoice_id)
        {:ok, Numbering.warnings(invoice_number, issue_date, numbers, suggestions)}
      end
    end

    action :dispatch_overdue_sales_invoice_reminders, :integer do
      description "Scan overdue sales invoices and enqueue payment reminder emails for eligible invoices."
      run __MODULE__.Scanners.OverdueReminders
    end

    update :connect_transactions do
      description "Connect transactions to this sales invoice, each with the part of it that pays the invoice."
      require_atomic? false
      change Changes.RecordManualMatch
      argument :transaction_ids, {:array, :uuid}, allow_nil?: false

      argument :amount, Money,
        description:
          "How much of the one transaction pays this invoice. Without it, as much as the transaction " <>
            "has left and the invoice still needs."

      argument :known_payment?, :boolean,
        default: false,
        public?: false,
        description:
          "A person or the payer already tied the transactions to this invoice, so only they are checked, not the invoice."

      validate argument_does_not_equal(:transaction_ids, []),
        message: gettext_noop("Select at least one transaction.")

      change Changes.ValidateTransactionAvailability
      change Changes.AssignTransferAmounts
    end

    update :disconnect_transactions do
      description "Disconnect the provided transactions from this sales invoice."
      require_atomic? false

      # Before the event takes its lock, as linking does: in the other order the two end in a deadlock.
      change get_and_lock_for_update()
      change Changes.RecordManualMatch
      argument :transaction_ids, {:array, :uuid}, allow_nil?: false

      validate argument_does_not_equal(:transaction_ids, []),
        message: gettext_noop("Select at least one transaction.")

      change Changes.DropRepeatedTransactionIds
      change manage_relationship(:transaction_ids, :transactions, type: :remove)
    end

    update :disconnect_all_transactions do
      description "Disconnect all transactions from this sales invoice."
      require_atomic? false
      change get_and_lock_for_update()
      change {Changes.RecordManualMatch, current_transactions?: true}

      change fn changeset, _context ->
        Ash.Changeset.manage_relationship(changeset, :transactions, [], on_missing: :unrelate)
      end
    end

    update :release_overpaid_amount do
      description "Lower what the linked transactions pay to what is due after a correction, so that they have the rest again."
      require_atomic? false
      accept []
      change Changes.ReleaseOverpaidAmount
    end

    action :transaction_suggestions,
           {:array, Firmowid.Invoicing.Types.TransactionSuggestion} do
      description "List transactions connected to this invoice and score pending ones against it, best match first."

      argument :invoice_id, :uuid,
        allow_nil?: false,
        description: "ID of an original invoice, not a correction."

      run {Firmowid.Invoicing.Actions.TransactionSuggestions,
           load: [
             :effective_amount_due,
             :outstanding_amount,
             :effective_buyer_display_name_label,
             :transactions
           ]}
    end

    action :calculate_late_payment_interest, Firmowid.Invoicing.Types.LatePaymentClaims do
      description "Work out the statutory interest and compensation for overdue invoices not paid whole, as of today."

      argument :invoice_ids, {:array, :uuid_v7},
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 100],
        description: "IDs of issued invoices, not of their corrections."

      argument :public_medical_entity, :boolean,
        allow_nil?: false,
        default: false,
        description:
          "true when the buyer is a public hospital or another public medical entity, for which " <>
            "the law sets a lower rate. It applies to every invoice given, so call separately for such a buyer."

      run Firmowid.Invoicing.Actions.CalculateLatePaymentInterest
    end

    action :dispatch_ksef_confirmation do
      description "Sends the confirmation of an invoice accepted by KSeF to the buyer."
      argument :signal, Signals.SalesInvoiceConfirmedInKsef, allow_nil?: false

      run fn %{arguments: %{signal: signal}}, _context ->
        scope = %Scope{
          actor: %SystemActor{org_id: signal.organization_id, role: :sales_invoice_processor},
          tenant: signal.organization_id
        }

        with {:ok, invoice} <-
               InvoicingDomain.get_sales_invoice(signal.sales_invoice_id, scope: scope),
             {:ok, _result} <- Communication.dispatch(invoice, :ksef_confirmed, scope) do
          :ok
        end
      end
    end

    action :match_pending_invoices do
      description "Matches pending sales invoices after a bank account sync."
      argument :signal, Finances.Signals.BankAccountSynced, allow_nil?: false

      run fn %{arguments: %{signal: signal}}, _context ->
        signal.organization_id
        |> InvoiceMatching.matcher_scope()
        |> InvoiceMatching.match_sales_invoices()
      end
    end
  end

  policies do
    policy_group always() do
      policy action(:match_pending_invoices) do
        authorize_if signal_in(Finances.Signals, :bank_account_synced)
      end

      policy action(:dispatch_ksef_confirmation) do
        authorize_if signal_in(Signals, :sales_invoice_confirmed_in_ksef)
      end

      # The KSeF import and submission, the e-mails, the overdue reminder scan and the invoices
      # and corrections of a connected Stripe account.
      policy {SystemActorRole, roles: [:sales_invoice_processor]} do
        authorize_if action_type(:read)

        authorize_if action([
                       :issue,
                       :correct,
                       :get_next_number,
                       :denormalize_item_names,
                       :import_from_ksef,
                       :start_ksef_submission,
                       :record_ksef_submission,
                       :confirm_in_ksef,
                       :withdraw_ksef_submission,
                       :freeze_offline_xml,
                       :record_offline_rejection,
                       :return_to_draft,
                       :destroy,
                       :generate_share_token,
                       :dispatch_overdue_sales_invoice_reminders
                     ])
      end

      policy AshObanInteraction do
        authorize_if action([
                       :dispatch_overdue_sales_invoice_reminders,
                       :match_pending_invoices,
                       :dispatch_ksef_confirmation
                     ])
      end

      policy {SystemActorRole, roles: [:analysis_reader, :analysis_classifier, :item_suggester, :tax_forecaster]} do
        authorize_if action_type(:read)
      end

      policy {SystemActorRole, roles: [:invoice_matcher]} do
        authorize_if action([
                       :connect_transactions,
                       :disconnect_transactions,
                       :disconnect_all_transactions,
                       :release_overpaid_amount,
                       :settle_history
                     ])

        authorize_if action_type(:read)
      end

      policy {SystemActorRole, roles: [:ksef_session]} do
        authorize_if action([
                       :start_ksef_submission,
                       :record_ksef_submission,
                       :confirm_in_ksef,
                       :withdraw_ksef_submission
                     ])
      end

      policy {SystemActorRole, roles: [:anonymous]} do
        authorize_if action([:by_share_token, :public_shared_chain])
      end
    end

    policy_group {AtLeastRole, role: :invoicing} do
      policy action_type(:read) do
        authorize_if always()
      end

      policy action_type([:create, :update, :destroy, :action]) do
        authorize_if action([:transaction_suggestions, :calculate_late_payment_interest])
        authorize_if {AtLeastRole, role: :accountant}
      end

      # Only the KSeF import may record invoices KSeF stores; a user could otherwise fabricate one.
      policy action(:import_from_ksef) do
        forbid_if always()
      end

      # Only automatic matching runs it: a person changes a part by linking the transfer again.
      policy action(:release_overpaid_amount) do
        forbid_if always()
      end

      # Only system actors/AshOban may run scheduled reminder scans - users have no UI for this.
      policy action(:dispatch_overdue_sales_invoice_reminders) do
        forbid_if always()
      end
    end

    # Issues invoices and edits drafts without seeing payments: no matching, skipping,
    # corrections or cancellations, and the payment fields are hidden by the field policies.
    policy_group {ActorRole, role: :sales_invoicing} do
      policy action_type(:read) do
        authorize_if always()
      end

      # These filters tell which invoices are paid.
      policy action(:list) do
        forbid_if expr(not is_nil(^arg(:reconciliation)) or not is_nil(^arg(:overdue_on)))
        authorize_if always()
      end

      policy action_type([:create, :update, :destroy, :action]) do
        authorize_if action([
                       :draft,
                       :issue,
                       :issue_from_api,
                       :revise,
                       :finalize,
                       :destroy,
                       :discard_draft,
                       :denormalize_item_names,
                       :freeze_offline_xml,
                       :lock_outside_ksef,
                       :start_ksef_submission,
                       :resend_to_ksef,
                       :update_internal_note,
                       :generate_share_token,
                       :revoke_share_token,
                       :copy_to_draft,
                       :create_client_link,
                       :revoke_client_link,
                       :send_email,
                       :link_counterparty,
                       :preview_invoice,
                       :get_next_number,
                       :validate_number,
                       :wait_for_ksef_submissions
                     ])
      end

      # Skipping settles an invoice outside the bank, which is payment matching.
      policy action([:draft, :issue]) do
        forbid_if changing_attributes(skip_invoicing: [to: true])
        authorize_if always()
      end

      # Only a draft that never got a number.
      policy action(:destroy) do
        authorize_if expr(is_nil(invoice_number))
      end
    end
  end

  pub_sub do
    module FirmowidWeb.Core.Endpoint
    prefix "sales_invoice"

    publish_all :create, ["created", :_tenant]
    publish_all :destroy, ["destroyed", :_tenant]

    publish_all :update, ["updated", :_tenant],
      except: [
        :denormalize_item_names,
        :lock_outside_ksef,
        :start_ksef_submission,
        :record_ksef_submission,
        :confirm_in_ksef,
        :withdraw_ksef_submission,
        :freeze_offline_xml,
        :record_offline_rejection
      ]
  end

  changes do
    change {Changes.ClearVatExemptionBasis, []}
    change Changes.ResetBuyerOtherTaxId
    change RecalculateForecasts, on: [:create, :update, :destroy]
  end

  validations do
    validate Validations.ValidateBuyerOtherTaxId

    validate present(:vat_exemption_basis) do
      where attribute_equals(:vat_exemption_type, :other)
      message gettext_noop("Provide the legal basis for the VAT exemption.")
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :invoice_type, :atom,
      constraints: [one_of: [:poland, :foreign]],
      default: :poland,
      public?: true

    attribute :invoice_number, :string, public?: true

    attribute :external_id, :string,
      public?: true,
      constraints: [max_length: 64],
      description:
        "The ID another system, such as an online store, gave the invoice's order. At most one invoice " <>
          "of the organization has it, so the order is never invoiced twice."

    attribute :sale_date, :date, public?: true
    attribute :issue_date, :date, public?: true
    attribute :due_date, :date, public?: true

    attribute :paid_on, :date,
      public?: true,
      description:
        "The day a VAT invoice was paid in full, by its issue date. An advance invoice is paid on its sale date instead."

    attribute :payment_method, :atom,
      constraints: [one_of: ~w[cash card voucher check credit transfer mobile]a],
      default: :transfer,
      public?: true

    # Free-text other payment method (FA(3) PlatnoscInna/OpisPlatnosci), without a payment method code.
    attribute :payment_description, :string, public?: true, constraints: [max_length: 256]

    attribute :currency, :string, public?: true

    # Where the exchange rates of a foreign-currency invoice's lines come from: NBP's table, named
    # below, or the KSeF document the invoice was imported from (see `CurrencyRates`).
    attribute :currency_rate_source, :atom,
      constraints: [one_of: [:nbp, :document]],
      public?: true

    attribute :nbp_table, :string, public?: true
    attribute :nbp_table_date, :date, public?: true

    # The VAT in PLN an imported document states for each FA(3) rate group (P_14_1W..P_14_4W),
    # which converting its lines and rates need not give. Only an import keeps it, and a
    # correction states its change. Forecasts use it instead of that conversion.
    attribute :stated_vat_pln, :map,
      constraints: [
        fields: [
          {:P_14_1, [type: :decimal]},
          {:P_14_2, [type: :decimal]},
          {:P_14_3, [type: :decimal]},
          {:P_14_4, [type: :decimal]}
        ]
      ]

    attribute :seller_nip, :string, public?: true
    attribute :seller_vat_prefix, :string, public?: true
    attribute :seller_display_name, :string, public?: true
    attribute :seller_address, :string, public?: true
    attribute :seller_name, :string, public?: true
    attribute :seller_surname, :string, public?: true
    attribute :seller_account_number, :string, public?: true
    attribute :seller_account_swift, :string, public?: true
    # FA(3) RachunekWlasnyBanku: 1-3 mark the account as the bank's own, each a different kind.
    attribute :seller_account_own_bank, :integer, public?: true, constraints: [min: 1, max: 3]
    # FA(3) NazwaBanku and OpisRachunku of the seller's account, kept from an imported invoice.
    attribute :seller_account_bank_name, :string, public?: true, constraints: [max_length: 256]
    attribute :seller_account_description, :string, public?: true, constraints: [max_length: 256]

    attribute :buyer_type, :atom,
      constraints: [one_of: [:individual, :company]],
      default: :company,
      public?: true

    attribute :buyer_id, :string, public?: true
    attribute :buyer_full_name, :string, public?: true
    attribute :buyer_given_name, :string, public?: true
    attribute :buyer_surname, :string, public?: true
    attribute :buyer_pesel, :string, public?: true
    attribute :buyer_display_name, :string, public?: true

    attribute :buyer_address, :string, public?: true
    attribute :buyer_country, :string, public?: true
    # The country of the buyer's address when it differs from the country of its tax ID; nil means
    # the address is in `buyer_country` (FA(3) Podmiot2/Adres/KodKraju).
    attribute :buyer_address_country, :string, public?: true

    attribute :buyer_other_tax_id, :boolean,
      allow_nil?: false,
      default: false,
      public?: true,
      description:
        "Whether `buyer_id` of a company in another EU country is a tax ID other than its EU VAT number " <>
          "(FA(3) KodKraju+NrID). False means its kind follows from the country."

    attribute :buyer_is_different_mail_address, :boolean, default: false, public?: true
    attribute :buyer_mail_address, :string, public?: true
    attribute :buyer_mail_country, :string, public?: true

    attribute :buyer_email, :string, public?: true
    attribute :buyer_phone, :string, public?: true
    attribute :buyer_description, :string, public?: true

    # Cash accounting of VAT (metoda kasowa, KSeF P_16), chosen on the invoice and independent of
    # the payment method. A new domestic invoice starts with the organization's last choice.
    attribute :is_cash_account, :boolean, default: false, public?: true
    # Split payment (mechanizm podzielonej płatności, KSeF P_18A).
    attribute :split_payment, :boolean, default: false, public?: true
    attribute :is_reverse_charge, :boolean, default: false, public?: true
    # KSeF markers: a transaction between related parties (TP) and an invoice for a receipt (FP).
    attribute :related_parties, :boolean, default: false, public?: true
    attribute :receipt_invoice, :boolean, default: false, public?: true

    # Only a KSeF import sets it: Firmowid issues no invoice under the margin scheme.
    attribute :margin_scheme, MarginScheme do
      public? true

      description "The VAT margin scheme the invoice is issued under (FA(3) P_PMarzy). Its lines without a " <>
                    "vat_rate have only gross amounts, repeated as net with zero VAT, since the VAT on the " <>
                    "margin is not stated and Firmowid does not know it."
    end

    attribute :skip_invoicing, :boolean, default: false, public?: true

    attribute :awaiting_history_reconciliation, :boolean do
      default false
      allow_nil? false

      description "Imported from KSeF more than two months after its issue and not yet linked to its " <>
                    "payment or skipped by Firmowid.Invoicing.HistoryReconciliation; until then it is not overdue."
    end

    attribute :should_send_emails, :boolean, default: false, public?: true

    attribute :item_names, :string, public?: true

    # The secret of the public link: private, so AI tools never return or filter on it.
    attribute :share_token, :string, sensitive?: true

    # Set only on an invoice issued outside KSeF; `Firmowid.Ksef.Obligation` decides it. An invoice
    # from before KSeF was mandatory has neither an exemption nor a KSeF number.
    attribute :ksef_exemption, :atom,
      constraints: [one_of: [:consumer]],
      public?: true,
      description:
        "Why the invoice was issued outside KSeF: `consumer` for a sale to a private person who does not " <>
          "buy for a business. Null for every other invoice."

    # KSeF submission tracking
    attribute :ksef_number, :string, public?: true
    attribute :ksef_session_reference_number, :string, public?: true
    attribute :ksef_invoice_checksum, :string, public?: true
    attribute :locked_at, :utc_datetime, public?: true
    # When KSeF permanently stored the invoice; the latest one is where the next import starts.
    attribute :ksef_permanent_storage_date, :naive_datetime, public?: true

    # Set on an invoice issued in offline24 mode: its FA(3) document as frozen at issue, untrimmed,
    # because the codes printed on the invoice carry its hash.
    attribute :ksef_offline_xml, :string, constraints: [trim?: false]

    # Set when KSeF rejected an offline24 invoice: the Base64 SHA-256 of the first rejected document,
    # whose codes the buyer may hold. Sending it again goes as KSeF's technical correction naming it.
    attribute :ksef_rejected_offline_hash, :string

    # KSeF FA(3) fields
    attribute :ksef_invoice_kind, :atom,
      constraints: [one_of: [:vat, :kor, :advance, :settlement, :kor_advance, :kor_settlement]],
      default: :vat,
      public?: true

    attribute :correction_reason, :string, public?: true

    # The invoice a correction corrects, kept only when it was issued outside KSeF: Firmowid holds
    # no such invoice to link the correction to, so the correction states its number and date itself.
    # Only a KSeF import sets them; no other action accepts them.
    attribute :corrected_invoice_number, :string, public?: false
    attribute :corrected_invoice_date, :date, public?: false

    # A correction's effect in the VAT register (FA(3) TypKorekty), set only when an imported
    # document states it: on the corrected invoice's date (1), on the correction's issue date (2)
    # or on other dates (3). Without it a correction counts on its issue date.
    attribute :correction_effect, :atom,
      constraints: [one_of: [:original_date, :issue_date, :other_dates]],
      public?: true

    # Public note visible on invoice/PDF and sent to KSeF (StopkaFaktury)
    attribute :invoice_note, :string, public?: true

    # Internal-only note, visible inside Firmowid only. Max 10_000 chars.
    attribute :internal_note, :string, public?: false

    attribute :vat_exemption_type, :atom,
      public?: true,
      allow_nil?: true,
      constraints: [one_of: VatExemption.valid_types()]

    attribute :vat_exemption_basis, :string,
      public?: true,
      allow_nil?: true,
      constraints: [max_length: 256, trim?: true, allow_empty?: false]

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Organization do
      allow_nil? false
    end

    belongs_to :counterparty, Counterparty do
      allow_nil? true
      attribute_writable? true
    end

    belongs_to :corrected_invoice, __MODULE__ do
      allow_nil? true
      attribute_writable? true
    end

    # In the order KSeF stored them, one still on its way to KSeF last (see SalesInvoiceChain).
    has_many :corrections, __MODULE__ do
      source_attribute :id
      destination_attribute :corrected_invoice_id
      # The times are whole seconds; the id, a UUIDv7, orders two corrections of the same second.
      sort locked_at: :asc_nils_last, inserted_at: :asc, id: :asc
    end

    # The correction that sets the invoice's current state: the last issued one. A correction is
    # issued once KSeF numbers it, or when it is issued offline24 or outside KSeF. One from before
    # KSeF was mandatory has no lock and corrects an invoice without a KSeF number. One on its way
    # to KSeF, possibly to be rejected, does not count until then.
    has_one :latest_correction, __MODULE__ do
      destination_attribute :corrected_invoice_id
      # The first of the corrections in this sort, also where a filter joins it.
      from_many? true

      filter expr(
               not is_nil(ksef_number) or not is_nil(ksef_offline_xml) or
                 not is_nil(ksef_exemption) or
                 (is_nil(parent(ksef_number)) and is_nil(parent(ksef_exemption)) and
                    is_nil(locked_at) and is_nil(ksef_session_reference_number))
             )

      sort locked_at: :desc_nils_first, inserted_at: :desc, id: :desc
    end

    # The parts of collective corrections that apply to this invoice. A collective correction has
    # no single corrected invoice, so it reduces this invoice's amount through these shares.
    has_many :collective_correction_shares, SalesInvoiceCorrectionShare do
      source_attribute :id
      destination_attribute :sales_invoice_id
    end

    # The shares a collective correction distributes across the invoices it corrects.
    has_many :given_correction_shares, SalesInvoiceCorrectionShare do
      source_attribute :id
      destination_attribute :correction_id
    end

    has_many :sales_invoice_items, SalesInvoiceItem do
      sort index: :asc
    end

    has_many :settlement_entries, Firmowid.Invoicing.SalesInvoiceSettlementEntry do
      public? true
      sort index: :asc
    end

    # FA(3) Podmiot3: parties of the invoice besides the seller and the buyer.
    has_many :third_parties, Firmowid.Invoicing.SalesInvoiceThirdParty do
      public? true
      sort index: :asc
    end

    # The pro forma the invoice was made from, if any.
    has_one :pro_forma, Firmowid.Invoicing.ProFormaInvoice do
      destination_attribute :sales_invoice_id
    end

    # The forecast the invoice was made from, if any; it leads to the cycle of a recurring one.
    has_one :expected_invoice, Firmowid.Invoicing.ExpectedInvoice do
      destination_attribute :sales_invoice_id
    end

    has_many :email_deliveries, SalesInvoiceEmailDelivery do
      source_attribute :id
      destination_attribute :sales_invoice_id
    end

    has_many :ksef_submissions, SalesInvoiceKsefSubmission do
      sort submitted_at: :asc
    end

    # A correction KSeF did not accept is deleted; its attempts stay with the invoice it corrected.
    has_many :deleted_correction_ksef_submissions, SalesInvoiceKsefSubmission do
      destination_attribute :corrected_invoice_id
      filter expr(is_nil(sales_invoice_id))
      sort submitted_at: :asc
    end

    many_to_many :transactions, Firmowid.Finances.Transaction do
      through SalesInvoiceTransaction
      source_attribute_on_join_resource :sales_invoice_id
      destination_attribute_on_join_resource :transaction_id
    end

    # The payment an invoice paid on issue documents, until a bank transaction fulfils it.
    many_to_many :expected_transactions, Firmowid.Finances.ExpectedTransaction do
      through SalesInvoiceExpectedTransaction
      source_attribute_on_join_resource :sales_invoice_id
      destination_attribute_on_join_resource :expected_transaction_id
    end

    has_many :entity_tags, Firmowid.Analysis.EntityTag do
      relationship_context %{data_layer: %{table: "sales_invoice_entity_tags"}}
      source_attribute :id
      destination_attribute :resource_id
    end
  end

  pipelines do
    pipeline :prepare_invoice_body do
      # Corrections are issued only by :correct, which links them to the invoice they correct.
      validate attribute_does_not_equal(:ksef_invoice_kind, :kor),
        message: gettext_noop("Choose a VAT or an advance invoice.")

      # A payment method named as text (FA(3) OpisPlatnosci), such as Przelewy24 on the draft of a
      # Stripe payment's invoice KSeF returned, gives way to a coded one chosen instead.
      change set_attribute(:payment_description, nil), where: present(:payment_method)

      change Changes.PrepareInvoiceSeller
      change Changes.PayOnIssue
      change Changes.PrepareInvoiceItems

      # Before the VAT rates, as it reads a draft's saved lines when the update gives none.
      change Changes.SetCurrencyRates

      change {Changes.NormalizeReverseChargeVatRates, source: :argument, field: :sales_invoice_items}
    end

    pipeline :apply_invoice_body do
      change Changes.DropStatedAmounts
      change manage_relationship(:sales_invoice_items, type: :direct_control)
      change Changes.PrepareSettlementEntries
      validate Validations.ValidateSettlementEntries
      change manage_relationship(:settlement_entries, type: :direct_control)
      change Changes.SetItemNames
      change {Changes.ValidateCountryCode, field: :buyer_country}
      change {Changes.ValidateCountryCode, field: :buyer_address_country}

      change {Changes.BindInvoiceCounterparty,
              tax_id: :buyer_id, country: :buyer_country, type: :buyer_type, pesel: :buyer_pesel}

      change Changes.PrepareThirdParties
      validate Validations.ValidateThirdParties
      change manage_relationship(:third_parties, type: :direct_control)
    end

    pipeline :buyer_tax_id do
      validate {Validations.ValidateTaxId,
                id_field: :buyer_id,
                country_field: :buyer_country,
                pesel_field: :buyer_pesel,
                type_field: :buyer_type,
                other_tax_id_field: :buyer_other_tax_id}
    end

    pipeline :buyer_name do
      validate {Validations.ValidateNameFields,
                type_field: :buyer_type,
                full_name_field: :buyer_full_name,
                given_name_field: :buyer_given_name,
                surname_field: :buyer_surname}
    end

    pipeline :buyer_name_in_ksef do
      validate {Validations.ValidateNameFields,
                type_field: :buyer_type,
                full_name_field: :buyer_full_name,
                given_name_field: :buyer_given_name,
                surname_field: :buyer_surname,
                as_in_ksef?: true}
    end

    pipeline :internal_note do
      validate string_length(:internal_note, max: 10_000) do
        where present(:internal_note)
      end
    end
  end

  signals_in do
    from Signals do
      on :sales_invoice_confirmed_in_ksef, :dispatch_ksef_confirmation,
        delivery: {AshOban.Signals, queue: :sales_invoice_emails, max_attempts: 3}
    end

    from Finances.Signals do
      # A failed pass is not repeated here: the hourly job is its retry.
      on :bank_account_synced, :match_pending_invoices,
        delivery:
          {AshOban.Signals,
           queue: :invoicing,
           max_attempts: 1,
           unique: [keys: [:organization_id], states: [:available, :scheduled, :retryable]]}
    end
  end

  calculations do
    EffectiveFields.effective_correction_calculations()

    # The document's totals are the sums of its VAT rate groups, each taxed group rounded to the
    # grosz as the document states it (FA(3) P_13_x, P_14_x and P_15, art. 106e ust. 1 pkt 13-15),
    # not the sums of its lines. They are zero for an invoice without lines.
    # `SalesInvoiceItem.totals/1` is the same rule for a document that is not saved.
    calculate :vat_value,
              :decimal,
              expr(
                untaxed_vat_value + round(vat_value_23, 2) + round(vat_value_8, 2) +
                  round(vat_value_5, 2) + round(vat_value_4, 2) + round(vat_value_3, 2)
              )

    # Lines priced in net compute it in grosz, so their group's rounded gross is that net and its
    # rounded VAT; a group priced in gross keeps the gross its lines state.
    calculate :gross_value,
              :decimal,
              expr(
                untaxed_gross_value + round(gross_value_23, 2) + round(gross_value_8, 2) +
                  round(gross_value_5, 2) + round(gross_value_4, 2) + round(gross_value_3, 2)
              )

    # What each group's gross leaves after its VAT: the sum of the lines' net when they are priced
    # in net.
    calculate :net_value, :decimal, expr(gross_value - vat_value)

    # The gross total in grosz, which it is already unless a line outside the taxed groups states
    # a fraction of one. A calculation of its own because Ash 3.38 cannot type `round/2` inside the
    # `composite_type` map below (`Round.can_return_nil?/1` matches only `round/1`).
    # TODO: Once Ash's `Round.can_return_nil?/1` handles `round/2`, inline
    # `round(gross_value, 2)` into `amount` and remove this calculation.
    calculate :rounded_gross_value, :decimal, expr(round(gross_value, 2))

    calculate :amount,
              Money,
              expr(
                if is_nil(currency) do
                  nil
                else
                  composite_type(
                    %{currency: currency, amount: rounded_gross_value},
                    Money
                  )
                end
              )

    # The gross total after corrections. A collective correction states only differences per VAT rate
    # group, so its shares add to it no matter where the other corrections of the chain stand.
    calculate :effective_gross_value,
              :decimal,
              expr(
                if is_nil(latest_correction_gross_value) do
                  rounded_gross_value
                else
                  latest_correction_gross_value
                end + collective_correction_gross
              )

    calculate :effective_amount,
              Money,
              expr(
                if is_nil(effective_currency) do
                  nil
                else
                  composite_type(
                    %{currency: effective_currency, amount: effective_gross_value},
                    Money
                  )
                end
              )

    # What the buyer pays (FA(3) DoZaplaty): the gross total plus the charges and minus the
    # deductions of the invoice's settlement. Negative when the deductions exceed the total, which
    # the document states as an overpayment to settle (DoRozliczenia).
    calculate :amount_due,
              Money,
              expr(
                if is_nil(currency) do
                  nil
                else
                  composite_type(
                    %{
                      currency: currency,
                      amount: rounded_gross_value + settlement_charges - settlement_deductions
                    },
                    Money
                  )
                end
              )

    # The charges and deductions belong to the invoice they settle: a correction carries none,
    # so after one the buyer pays its gross total adjusted by the original's settlement. A
    # cancelled invoice asks for nothing, its settlement included.
    calculate :effective_amount_due,
              Money,
              expr(
                cond do
                  is_cancelled ->
                    composite_type(%{currency: currency, amount: 0}, Money)

                  is_nil(effective_currency) ->
                    nil

                  true ->
                    composite_type(
                      %{
                        currency: effective_currency,
                        amount: effective_gross_value + settlement_charges - settlement_deductions
                      },
                      Money
                    )
                end
              )

    calculate :outstanding_amount,
              Money,
              expr(
                cond do
                  not exists(transactions_join_assoc, true) and
                      not exists(expected_transactions, true) ->
                    effective_amount_due

                  # A draft without a currency: an amount without one cannot be read.
                  is_nil(effective_amount_due[:currency]) ->
                    nil

                  exists(expected_transactions, true) or
                    exists(transactions_join_assoc, is_nil(amount)) or
                      effective_amount_due[:amount] <= transferred_amount[:amount] ->
                    composite_type(%{currency: effective_amount_due[:currency], amount: 0}, Money)

                  true ->
                    composite_type(
                      %{
                        currency: effective_amount_due[:currency],
                        amount: effective_amount_due[:amount] - transferred_amount[:amount]
                      },
                      Money
                    )
                end
              ) do
      description "What is left to pay: `effective_amount_due` without what the linked transfers paid, " <>
                    "never below zero once one is linked. Zero for an invoice paid on issue, whatever transfers " <>
                    "came. It ignores the skip flag."
    end

    calculate :invoice_source,
              :string,
              expr(
                cond do
                  not is_nil(ksef_number) ->
                    "ksef"

                  not is_nil(ksef_session_reference_number) ->
                    "ksef"

                  is_nil(invoice_number) ->
                    "draft"

                  true ->
                    "document"
                end
              )

    calculate :effective_snapshot,
              :struct,
              Firmowid.Invoicing.Calculations.EffectiveSnapshot do
      description "Latest correction if exists, otherwise self."
      constraints instance_of: __MODULE__
    end

    calculate :reference_invoice, :struct, Firmowid.Invoicing.Calculations.ReferenceInvoice do
      constraints instance_of: __MODULE__
    end

    # Boolean status calculations — DB-pushable, filterable, sortable
    calculate :is_draft, :boolean, expr(is_nil(invoice_number))
    calculate :is_confirmed, :boolean, expr(not is_nil(invoice_number))

    calculate :ksef_submission_status,
              :atom,
              Firmowid.Invoicing.Calculations.KsefSubmissionStatus do
      constraints one_of: [:not_submitted, :submitting, :submitted, :failed]
      public? true
    end

    calculate :is_deletable,
              :boolean,
              expr(is_nil(ksef_number) and is_nil(locked_at) and is_nil(ksef_offline_xml))

    # Facts about the document kind. Callers load or filter by these instead of comparing kinds.
    calculate :is_correction, :boolean, expr(ksef_invoice_kind in ^@correction_kinds) do
      description "Corrects an issued document. Every other kind is issued as a new document."
    end

    calculate :has_original_invoice,
              :boolean,
              expr(not is_nil(corrected_invoice_id) or exists(given_correction_shares, true)) do
      description "A correction of an invoice in Firmowid, or a collective one of several, settled with them."
    end

    calculate :is_paid_on_issue,
              :boolean,
              expr(ksef_invoice_kind == :advance or not is_nil(paid_on)) do
      description "Documents a payment already received (an advance invoice or a VAT invoice paid " <>
                    "by its issue date), so nothing is due: it has no payment term and gets no reminder, and " <>
                    "its payment is expected as a transaction once it is issued."
    end

    # A correction of an advance invoice issued outside KSeF stands for the advance itself.
    calculate :is_paid_advance_correction,
              :boolean,
              expr(
                ksef_invoice_kind == :kor_advance and is_nil(corrected_invoice_id) and
                  not exists(given_correction_shares, true) and effective_amount_due[:amount] >= 0
              ) do
      description "A standalone correction of an advance invoice that owes the buyer nothing: paid on " <>
                    "issue like the advance it corrects, so it is never due, overdue or matched to a payment."
    end

    # A cancelled invoice asks for nothing either, but not because it was paid.
    calculate :is_settled_by_advances,
              :boolean,
              expr(
                ksef_invoice_kind == :settlement and is_confirmed and not is_cancelled and
                  effective_amount_due[:amount] == 0
              ) do
      description "A settlement invoice whose advance invoices cover its whole amount, so nothing is left " <>
                    "to pay or to match."
    end

    calculate :payment_date,
              :date,
              expr(if(ksef_invoice_kind in [:advance, :kor_advance], do: sale_date, else: paid_on)) do
      description "The day an invoice paid on issue was paid: an advance invoice's or its " <>
                    "correction's sale date, or a VAT invoice's `paid_on`."
    end

    # A collective correction of the invoice is not in its chain, so a correction issued here
    # would state the wrong amount before it.
    calculate :is_correctable,
              :boolean,
              expr(
                ksef_invoice_kind == :vat and is_confirmed and is_nil(margin_scheme) and
                  is_nil(latest_correction.margin_scheme) and
                  not exists(collective_correction_shares, true)
              ) do
      description "Firmowid can issue a correction of it: an issued VAT invoice. " <>
                    "An advance invoice would need a KOR_ZAL and one under the margin scheme a correction " <>
                    "with its marker, which Firmowid does not issue. " <>
                    "One reduced by a collective correction needs a correction issued in KSeF."
    end

    # The chain belongs to the buyer of its current state. A correction keeps the counterparty it
    # was issued with, none when the invoice was linked to one only later; then the invoice's own.
    calculate :effective_counterparty_id,
              :uuid_v7,
              expr(^ref([:latest_correction], :counterparty_id) || counterparty_id) do
      description "The counterparty the invoice belongs to: the buyer of its state after corrections."
    end

    calculate :is_corrected,
              :boolean,
              expr(not is_nil(latest_correction.id) or exists(collective_correction_shares, true)) do
      description "Has an issued correction, of its own or a collective one."
    end

    # KSeF knows no cancellation: an invoice is cancelled by a correction to zero.
    calculate :is_cancelled,
              :boolean,
              expr(is_corrected and effective_amount[:amount] == 0) do
      description "Cancelled: its latest correction, or the collective corrections of it, bring its total to zero."
    end

    calculate :is_cancellable,
              :boolean,
              expr(
                is_correctable and (not is_nil(ksef_number) or not is_nil(ksef_exemption)) and
                  not is_cancelled
              ) do
      description "Can be cancelled with a zero-value correction: a correctable invoice KSeF accepted, " <>
                    "or one issued outside KSeF, not cancelled yet."
    end

    calculate :reconciliation_status,
              :atom,
              expr(
                cond do
                  is_paid_advance_correction or exists(expected_transactions, true) ->
                    :matched

                  # A transfer that paid only a part leaves the invoice waiting for the rest.
                  exists(transactions, true) and outstanding_amount[:amount] <= 0 ->
                    :matched

                  skip_invoicing == true ->
                    :skipped

                  is_settled_by_advances ->
                    :matched

                  true ->
                    :pending
                end
              ) do
      description "Invoice reconciliation state derived from linked bank or expected transactions, " <>
                    "the skip flag, `is_paid_advance_correction` and `is_settled_by_advances`."

      constraints one_of: [:pending, :matched, :skipped]
    end

    # A new transfer cannot be linked to a correction, but links made before that rule stay.
    calculate :has_payment_on_correction,
              :boolean,
              expr(exists(corrections, exists(transactions, true))) do
      description "A bank transaction is linked to one of its corrections, so money for the invoice is " <>
                    "in the books, though `reconciliation_status` and `outstanding_amount` do not count it."
    end

    calculate :buyer_id_type, :atom, {TaxIdType, other_tax_id: :buyer_other_tax_id} do
      description "Tax ID type for the buyer based on country, PESEL, buyer type and its other tax ID mark."
    end

    calculate :transaction_match, :map, Firmowid.Invoicing.Calculations.TransactionMatch do
      description "How the invoice came to be connected to a transaction: its source and, when automatic, the model's score."
      argument :transaction_id, :uuid, allow_nil?: false
    end

    calculate :is_editable, :boolean, Firmowid.Invoicing.Calculations.IsEditable do
      description "Whether the invoice can be edited. KOR: only if latest correction. VAT: only if no corrections exist."
    end

    # Display name calculation — DB-pushable version of buyer_display_name/1
    calculate :buyer_display_name_label,
              :string,
              expr(
                cond do
                  not is_nil(buyer_display_name) and buyer_display_name != "" ->
                    buyer_display_name

                  buyer_type == :company ->
                    buyer_full_name

                  # An imported consumer may be named by one word.
                  is_nil(buyer_given_name) ->
                    buyer_surname

                  true ->
                    buyer_given_name <> " " <> buyer_surname
                end
              )
  end

  aggregates do
    # Each taxed rate group's VAT and gross, named by the group's first rate, and those of the lines
    # at the other rates, for `:vat_value` and `:gross_value` to add up.
    for [rate | _] = rates <- VatRate.taxed_groups(), field <- [:vat_value, :gross_value] do
      sum :"#{field}_#{rate}", :sales_invoice_items, field do
        filter expr(vat_rate in ^rates)
        default 0
      end
    end

    for field <- [:vat_value, :gross_value] do
      sum :"untaxed_#{field}", :sales_invoice_items, field do
        filter expr(is_nil(vat_rate) or vat_rate not in ^List.flatten(VatRate.taxed_groups()))
        default 0
      end
    end

    # Aggregated, so that the query works it out once however many amounts and states use it. Whoever
    # reads the invoice reads its amounts after the correction, also by a share link, which does not
    # let them list corrections.
    first :latest_correction_gross_value, :latest_correction, :rounded_gross_value do
      authorize? false
    end

    sum :transferred_amount, :transactions_join_assoc, :amount do
      description "What the linked transfers paid of the invoice, without links that settle all of it."
    end

    sum :settlement_charges, :settlement_entries, :amount do
      filter expr(kind == :charge)
      default 0
    end

    sum :settlement_deductions, :settlement_entries, :amount do
      filter expr(kind == :deduction)
      default 0
    end

    sum :collective_correction_gross, :collective_correction_shares, :gross, default: 0
  end

  identities do
    # KSeF rejects a repeated number only when the seller, the number and the document kind all
    # repeat (error 440), so an advance and the correction numbered like it may both exist.
    identity :invoice_number_per_org, [:invoice_number, :ksef_invoice_kind, :organization_id],
      nils_distinct?: true,
      message: gettext_noop("the invoice number already exists for this organization")

    identity :external_id_per_org, [:external_id, :organization_id], nils_distinct?: true
  end

  # A correction of one or more invoices issued outside KSeF, which Firmowid holds no invoice to
  # link it to: it stands on its own. Every other correction links the invoice it corrects; a
  # collective one shares its amounts between them.
  @standalone_correction expr(
                           ksef_invoice_kind in ^@correction_kinds and
                             is_nil(corrected_invoice_id) and
                             not exists(given_correction_shares, true)
                         )

  @doc """
  Whether the invoice, or the changeset attributes of one, is a correction of an invoice issued
  outside KSeF, standing on its own.

  A collective correction shares its amounts with the invoices it corrects, so it is not one;
  callers that may meet it load its shares. Changeset attributes have none yet, and their
  context tells a collective correction apart.
  """
  @spec standalone_correction?(map()) :: boolean()
  def standalone_correction?(%{ksef_invoice_kind: kind, corrected_invoice_id: nil} = invoice)
      when is_correction_kind(kind) do
    not shares?(invoice)
  end

  def standalone_correction?(_invoice), do: false

  @doc """
  Whether the invoice is a collective correction, whose amounts are divided among the invoices it
  corrects. Callers load `:given_correction_shares`.
  """
  @spec collective_correction?(t()) :: boolean()
  def collective_correction?(%__MODULE__{given_correction_shares: shares}) when is_list(shares), do: shares != []

  defp shares?(%{given_correction_shares: %Ash.NotLoaded{}}), do: false
  defp shares?(%{given_correction_shares: shares}), do: shares != []
  defp shares?(_invoice), do: false

  @doc """
  Whether the document records a payment already received, so it states the payment date where
  others state what is due and when: an invoice paid on issue or a paid correction of an advance.

  Callers load `:is_paid_on_issue` and, for a saved invoice, `:is_paid_advance_correction`;
  Firmowid issues no correction of an advance, so a preview never is one.
  """
  @spec states_payment?(map()) :: boolean()
  def states_payment?(invoice),
    do: invoice.is_paid_on_issue == true or Map.get(invoice, :is_paid_advance_correction) == true

  @doc """
  The filter selecting a correction of an invoice issued outside KSeF, standing on its own.

  Splice it into an expr() to select or exclude such corrections in a query.
  """
  @spec standalone_correction_filter() :: Ash.Expr.t()
  def standalone_correction_filter, do: @standalone_correction

  # An advance invoice is paid on issue, so a correction of one is never counted on its own.
  @standalone_counted_kinds [:kor, :kor_settlement]

  @doc """
  The filter selecting the documents that count as revenue: VAT and settlement invoices and
  standalone corrections. A correction that links or shares the invoice it corrects is not
  counted on its own, and neither is a correction of an advance invoice.
  """
  @spec revenue_filter() :: Ash.Expr.t()
  def revenue_filter do
    expr(
      ksef_invoice_kind in [:vat, :settlement] or
        (ksef_invoice_kind in ^@standalone_counted_kinds and ^standalone_correction_filter())
    )
  end

  @doc """
  The filter selecting the documents payment matching may settle: VAT and settlement invoices
  and standalone corrections still due. A correction the organization owes the buyer back is no
  receivable, and a correction of an advance invoice, paid on issue, is none either.
  """
  @spec payable_filter() :: Ash.Expr.t()
  def payable_filter do
    expr(
      ksef_invoice_kind in [:vat, :settlement] or
        (ksef_invoice_kind in ^@standalone_counted_kinds and ^standalone_correction_filter() and
           effective_amount_due[:amount] > 0)
    )
  end
end
