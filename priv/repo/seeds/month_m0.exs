# credo:disable-for-this-file Credo.Check.Readability.Specs
defmodule Firmowid.Seeds.MonthM0 do
  @moduledoc """
  Seeds for M-0 (current month) — mostly unmatched, KSeF showcase.

  Unmatched transactions (raw bank feed): TacoOverflow partial, OVH, Regus,
    OpenCode, Biuro Plus, ING bank fee, GitHub.

  Transfer the bank has not booked yet: Hosting Przykład, ordered today.

  Unmatched cost invoice: OVH Cloud (current month).

  Overdue costs without a transfer, to skip in a conversation as paid elsewhere: three of
    Hurtownia Przykład and one of Serwis Drukarek.

  Regular supplier without an invoice this month: Acme, six monthly invoices before it.

  Unpaid three days past their due dates, without a transfer, for the inbox: a cost invoice from
    Drukarnia Kolorowa and a sales invoice (07/) for Północny Kod.

  Two cost invoice files that could not be read: a receipt without a legible date and amount, and an
  invoice whose reading broke off.

  Regular client without an invoice this month: Studio Wzór, three monthly invoices before it.

  KSeF showcase invoices for Północny Kod (2 states):
    01/ — plain invoice, no KSeF
    02/ — confirmed draft (locked), not submitted to KSeF

  One matched entry: GhostPet partial month ($3,400).
  THB bank fee: -150 THB (skip_invoicing, :internal).

  S08 deterministic assistant scenario:
    Current-month unmatched sales invoice for Aurora Retail: 1,230.00 PLN.
    (paired with M-1 seeded aggregate transactions in MonthM1)

  Counterparty suggestions scenario:
    Two unlinked invoices for GhostPet and two for Samsung, matching only by
    normalized buyer tax ID, so the management counterparty page can suggest
    linking them.
  """

  alias Firmowid.Analysis.EntityTag
  alias Firmowid.Core.Member
  alias Firmowid.Core.User
  alias Firmowid.Finances.ExpectedTransaction.PendingAtBank
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Scope
  alias Firmowid.Seeds.Helpers
  alias Firmowid.SystemActor
  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Inbox.Utilities.Queue.Item

  require Ash.Query

  @seed_actor %User{
    id: "00000000-0000-0000-0000-000000000000",
    member: %Member{role: :admin}
  }

  def seed!(ctx) do
    %{bytecraft: bytecraft, bank_accounts: banks, projects: projects, counterparties: cps} = ctx

    prefix = Helpers.month_prefix(0)

    seed_unmatched_transactions(bytecraft, banks)
    seed_transfer_not_booked(bytecraft, banks)
    seed_thb_fee(bytecraft, banks)
    seed_matched_ghostpet(bytecraft, banks, projects, cps, prefix)
    seed_unmatched_cost_invoice(bytecraft, prefix)
    seed_costs_paid_elsewhere(bytecraft)
    seed_overdue_costs(bytecraft)
    seed_late_supplier(bytecraft)
    seed_unpaid_invoices(bytecraft, cps, prefix)
    seed_unread_files(bytecraft)
    seed_regular_client(bytecraft)
    seed_ksef_scenarios(bytecraft, cps, prefix)
    seed_s08_current_month_invoice(bytecraft, prefix)
    seed_counterparty_suggestion_invoices(bytecraft, cps)
  end

  # — Transfer ordered today, as a synchronization keeps it until the bank books it —
  defp seed_transfer_not_booked(bytecraft, banks) do
    transfer = %{
      creditor_name: "Hosting Przykład Sp. z o.o.",
      creditor_account: nil,
      debtor_name: nil,
      debtor_account: nil,
      amount: Helpers.money!("PLN", "-369.00"),
      value_date: Date.to_iso8601(Helpers.today()),
      remittance_information_unstructured: "Serwer, opłata za miesiąc"
    }

    scope = Scope.new!(%SystemActor{org_id: bytecraft.id, role: :bank_sync}, bytecraft.id)
    :ok = PendingAtBank.replace([transfer], banks.pln, scope)
  end

  # — Unmatched transactions (raw bank feed) —
  defp seed_unmatched_transactions(bytecraft, banks) do
    transactions = [
      %{
        internal_transaction_id: "m0_taco_partial",
        creditor_name: "Biuro Cyfrowe sp. z o.o.",
        creditor_account: "PL85105000997603123456789013",
        debtor_name: "TacoOverflow Inc.",
        debtor_account: "DE89370400440532013000",
        amount: Helpers.money!("EUR", 3_250.00),
        booking_date: Helpers.date_this_month(3),
        bank_account_id: banks.eur.id,
        organization_id: bytecraft.id,
        skip_invoicing: false,
        remittance_information_unstructured: "Częściowa — TacoOverflow sprint Serii A"
      },
      %{
        internal_transaction_id: "m0_ovh",
        creditor_name: "OVH Cloud Sp. z o.o.",
        creditor_account: "PL50102013300000210201234567",
        debtor_name: "Biuro Cyfrowe sp. z o.o.",
        debtor_account: "PL97105000997603123456789012",
        amount: Helpers.money!("PLN", -2_400.00),
        booking_date: Helpers.date_this_month(5),
        bank_account_id: banks.pln.id,
        organization_id: bytecraft.id,
        skip_invoicing: false,
        remittance_information_unstructured: "OVH Cloud — serwery dedykowane"
      },
      %{
        internal_transaction_id: "m0_rent",
        creditor_name: "Regus Business Centre Sp. z o.o.",
        creditor_account: "PL15109024020000000134672891",
        debtor_name: "Biuro Cyfrowe sp. z o.o.",
        debtor_account: "PL97105000997603123456789012",
        amount: Helpers.money!("PLN", -4_500.00),
        booking_date: Helpers.date_this_month(1),
        bank_account_id: banks.pln.id,
        organization_id: bytecraft.id,
        skip_invoicing: false,
        remittance_information_unstructured: "Regus — wynajem biura"
      },
      %{
        internal_transaction_id: "m0_opencode",
        creditor_name: "OpenCode GmbH",
        creditor_account: "DE44500105175407324931",
        debtor_name: "Biuro Cyfrowe sp. z o.o.",
        debtor_account: "PL85105000997603123456789013",
        amount: Helpers.money!("EUR", -120.00),
        booking_date: Helpers.date_this_month(7),
        bank_account_id: banks.eur.id,
        organization_id: bytecraft.id,
        skip_invoicing: false,
        remittance_information_unstructured: "OpenCode Zen — asystent AI do programowania"
      },
      %{
        internal_transaction_id: "m0_biuro",
        creditor_name: "Biuro Plus Sp. z o.o.",
        creditor_account: "PL88109024020000000139876543",
        debtor_name: "Biuro Cyfrowe sp. z o.o.",
        debtor_account: "PL97105000997603123456789012",
        amount: Helpers.money!("PLN", -550.00),
        booking_date: Helpers.date_this_month(8),
        bank_account_id: banks.pln.id,
        organization_id: bytecraft.id,
        skip_invoicing: false,
        remittance_information_unstructured: "Biuro Plus — materiały biurowe, krzesło ergonomiczne"
      },
      %{
        internal_transaction_id: "m0_bankfee_pln",
        creditor_name: "ING Bank Śląski S.A.",
        creditor_account: "INTERNAL",
        debtor_name: "Biuro Cyfrowe sp. z o.o.",
        debtor_account: "PL97105000997603123456789012",
        amount: Helpers.money!("PLN", -25.00),
        booking_date: Helpers.date_this_month(1),
        bank_account_id: banks.pln.id,
        organization_id: bytecraft.id,
        skip_invoicing: true,
        remittance_information_unstructured: "Opłata za prowadzenie rachunku"
      },
      # The bank names no recipient of its own fees.
      %{
        internal_transaction_id: "m0_foreign_transfer_fee",
        creditor_name: nil,
        creditor_account: nil,
        debtor_name: "Biuro Cyfrowe sp. z o.o.",
        debtor_account: "PL97105000997603123456789012",
        amount: Helpers.money!("PLN", -18.00),
        booking_date: Helpers.date_this_month(4),
        bank_account_id: banks.pln.id,
        organization_id: bytecraft.id,
        skip_invoicing: false,
        remittance_information_unstructured: "Prowizja za przelew zagraniczny"
      },
      %{
        internal_transaction_id: "m0_github",
        creditor_name: "GitHub, Inc.",
        creditor_account: "N/A",
        debtor_name: "Biuro Cyfrowe sp. z o.o.",
        debtor_account: "PL42105000997603123456789014",
        amount: Helpers.money!("USD", -250.00),
        booking_date: Helpers.date_this_month(3),
        bank_account_id: banks.usd.id,
        organization_id: bytecraft.id,
        skip_invoicing: false,
        remittance_information_unstructured: "GitHub Actions CI/CD + Copilot Business"
      }
    ]

    Enum.each(transactions, fn attrs ->
      Helpers.seed_transaction!(Map.delete(attrs, :organization_id), bytecraft.id)
    end)
  end

  # — THB bank fee —
  defp seed_thb_fee(bytecraft, banks) do
    txn =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m0_thb_bankfee",
          creditor_name: "Bank Millennium S.A.",
          creditor_account: "INTERNAL",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL73116022020000000512345678",
          amount: Helpers.money!("THB", -150.00),
          booking_date: Helpers.date_this_month(1),
          bank_account_id: banks.thb.id,
          skip_invoicing: true,
          remittance_information_unstructured: "Opłata za prowadzenie rachunku walutowego THB"
        },
        bytecraft.id
      )

    EntityTag.set_entity_category!(
      %{entity_type: :transaction, resource_id: txn.id, kind: :internal},
      scope: seed_scope(bytecraft)
    )
  end

  # — Matched: GhostPet partial month —
  defp seed_matched_ghostpet(bytecraft, banks, projects, cps, prefix) do
    txn =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m0_sale_ghostpet",
          creditor_name: "Biuro Cyfrowe sp. z o.o.",
          creditor_account: "PL42105000997603123456789014",
          debtor_name: "GhostPet Inc.",
          debtor_account: "N/A",
          amount: Helpers.money!("USD", 3_400.00),
          booking_date: Helpers.date_this_month(10),
          bank_account_id: banks.usd.id,
          skip_invoicing: false,
          remittance_information_unstructured: "Faktura BC/05/#{prefix} — GhostPet niepełny miesiąc"
        },
        bytecraft.id
      )

    invoice =
      Helpers.get_or_create_sales_invoice("BC/05/#{prefix}", bytecraft.id, %{
        "invoice_type" => "foreign",
        "issue_date" => Helpers.date_this_month(9),
        "sale_date" => Helpers.date_this_month(8),
        "due_date" => Helpers.date_this_month(22),
        "currency" => "USD",
        "buyer_display_name" => "GhostPet Inc.",
        "buyer_full_name" => "GhostPet Inc.",
        "buyer_address" => "440 N Barranca Ave #7658, Covina, CA 91723",
        "buyer_country" => "US",
        "buyer_id" => "US-EIN-47-8830291",
        "buyer_type" => "company",
        "payment_method" => "transfer",
        "is_reverse_charge" => false,
        "is_cash_account" => false,
        "counterparty_id" => cps.ghostpet.id,
        "sales_invoice_items" => [
          %{
            "name" => "GhostPet silnik rozmów — rozwój w niepełnym miesiącu",
            "quantity" => 20,
            "unit" => "godz.",
            "unit_price" => 170.00,
            "vat_rate" => "np I"
          }
        ]
      })

    Helpers.connect_sales_invoice_transaction!(invoice.id, txn.id, bytecraft.id)

    EntityTag.set_entity_project_tags!(
      %{
        entity_type: :sales_invoice,
        resource_id: invoice.id,
        tag_definition_ids: [projects.ghostpet.tag_definition_id]
      },
      scope: seed_scope(bytecraft)
    )
  end

  # — Unmatched cost invoice —
  defp seed_unmatched_cost_invoice(bytecraft, prefix) do
    Helpers.get_or_create_cost_invoice("OVH/#{prefix}", bytecraft.id, %{
      seller: "OVH Cloud Sp. z o.o.",
      seller_display_name: "OVH Cloud",
      seller_address: "ul. Swobodna 1, 50-088 Wrocław",
      seller_nip: "1234563218",
      # Another account than last month's, so the invoice's page warns about it.
      account_number: "PL37114020040000000012345678",
      sale_date: Helpers.date_this_month(1),
      issue_date: Helpers.date_this_month(5),
      due_date: Helpers.date_this_month(19),
      amount: Helpers.money!("PLN", -2_400.00),
      vat_amount: Helpers.vat_from_gross(2_400.00),
      description: "Serwery dedykowane — środowisko produkcyjne + staging",
      payment_method: :bank_transfer,
      items_list: [
        %{
          "name" => "Serwer dedykowany, środowisko produkcyjne",
          "quantity" => 1,
          "price" => 1_200.00
        },
        %{"name" => "Serwer dedykowany, środowisko staging", "quantity" => 1, "price" => 551.22},
        %{"name" => "Kopia zapasowa 500 GB", "quantity" => 2, "price" => 100.00}
      ],
      skip_invoicing: false
    })
  end

  # — Overdue costs paid in cash —
  # Counted from today, so they are overdue on whichever day the database is seeded.
  defp seed_costs_paid_elsewhere(bytecraft) do
    for {number, seller, days_overdue, amount, description} <- [
          {"HP/101", "Hurtownia Przykład", 24, 410.00, "Papier i segregatory"},
          {"HP/117", "Hurtownia Przykład", 17, 615.00, "Krzesło biurowe"},
          {"HP/123", "Hurtownia Przykład", 10, 215.00, "Kawa i środki czystości"},
          {"SD/58", "Serwis Drukarek", 12, 307.50, "Naprawa drukarki"}
        ] do
      due_date = Date.add(Helpers.today(), -days_overdue)
      issue_date = Date.add(due_date, -7)

      Helpers.get_or_create_cost_invoice(number, bytecraft.id, %{
        seller: seller <> " Sp. z o.o.",
        seller_display_name: seller,
        seller_address: "ul. Przykładowa 2, 00-001 Warszawa",
        sale_date: issue_date,
        issue_date: issue_date,
        due_date: due_date,
        amount: Helpers.money!("PLN", -amount),
        vat_amount: Helpers.vat_from_gross(amount),
        description: description,
        payment_method: :bank_transfer,
        skip_invoicing: false
      })
    end
  end

  # — Overdue costs —
  # Bills imported from KSeF months after their due dates share one row of the inbox; those a few
  # days late on arrival stand on their own. Seller, days overdue, amount.
  @overdue_costs [
    {"Papirus Sp. z o.o.", 212, 184.50},
    {"Drukarnia Kolor S.C.", 176, 639.60},
    {"Czysty Kąt Sp. z o.o.", 149, 492.00},
    {"Papirus Sp. z o.o.", 118, 96.80},
    {"Serwis Klimatyzacji Mróz", 87, 861.00},
    {"Czysty Kąt Sp. z o.o.", 64, 492.00},
    {"Kurier Express Sp. z o.o.", 9, 73.80},
    {"Papirus Sp. z o.o.", 3, 221.40}
  ]

  defp seed_overdue_costs(bytecraft) do
    for {{seller, days, amount}, index} <- Enum.with_index(@overdue_costs, 1) do
      due_date = Date.add(Helpers.today(), -days)
      issue_date = Date.add(due_date, -14)

      Helpers.get_or_create_cost_invoice(
        "FV/#{index}/#{Calendar.strftime(issue_date, "%m/%Y")}",
        bytecraft.id,
        %{
          ksef_number:
            "1234563218-#{Calendar.strftime(issue_date, "%Y%m%d")}-#{String.pad_leading("#{index}", 12, "0")}-00",
          ksef_permanent_storage_date: NaiveDateTime.new!(issue_date, ~T[12:00:00]),
          seller: seller,
          seller_display_name: seller,
          seller_address: "ul. Przykładowa #{index}, 00-001 Warszawa",
          account_number: "PL61114020040000310212345678",
          sale_date: issue_date,
          issue_date: issue_date,
          due_date: due_date,
          amount: Helpers.money!("PLN", -amount),
          vat_amount: Helpers.vat_from_gross(amount),
          payment_method: :bank_transfer,
          skip_invoicing: false
        }
      )
    end
  end

  # — Regular supplier whose invoice is late —
  # Invoices on the 1st of each of the six months before the one being closed, so the inbox asks
  # about the next one on whichever day the database is seeded, until that month is closed.
  defp seed_late_supplier(bytecraft) do
    closed = Item.closing_month(Helpers.today())

    for months_back <- 1..6 do
      date = Date.shift(closed, month: -months_back)

      Helpers.get_or_create_cost_invoice(
        "ACME/#{Calendar.strftime(date, "%m/%Y")}",
        bytecraft.id,
        %{
          seller: "Acme Sp. z o.o.",
          seller_display_name: "Acme",
          seller_nip: "1234567890",
          seller_address: "ul. Przykładowa 1, 00-001 Warszawa",
          sale_date: date,
          issue_date: date,
          due_date: date,
          amount: Helpers.money!("PLN", -369.00),
          vat_amount: Helpers.vat_from_gross(369.00),
          description: "Obsługa informatyczna — abonament miesięczny",
          payment_method: :card,
          skip_invoicing: true
        }
      )
    end
  end

  # — Cost invoice files that could not be read —
  # Added yesterday; the application deletes them after 14 days. The receipt is an empty page, the
  # courier's invoice is legible, so reading it again adds a cost.
  defp seed_unread_files(bytecraft) do
    yesterday = DateTime.utc_now() |> DateTime.shift(day: -1) |> DateTime.truncate(:second)

    courier_invoice =
      Helpers.text_pdf([
        "Faktura VAT nr FV/118/2026",
        "Data wystawienia: #{Date.add(Helpers.today(), -4)}",
        "Data sprzedazy: #{Date.add(Helpers.today(), -4)}",
        "Termin platnosci: #{Date.add(Helpers.today(), 10)}",
        "Metoda platnosci: przelew",
        "Sprzedawca: Kurier Testowy Sp. z o.o., ul. Testowa 5, 00-001 Warszawa",
        "Nabywca: Biuro Cyfrowe Sp. z o.o., ul. Testowa 1, 00-002 Warszawa",
        "1. Przesylka krajowa, 1 szt., netto 40,00 PLN, VAT 23% 9,20 PLN, brutto 49,20 PLN",
        "Razem do zaplaty: 49,20 PLN"
      ])

    for {name, failure, contents} <- [
          {"paragon_stacja.pdf",
           %{
             error: ":invalid_document",
             error_code: "invalid_document",
             error_message: "The file does not contain the data required for a cost invoice.",
             unreadable_fields: ["issue_date", "total_amount"]
           }, Helpers.text_pdf([])},
          {"faktura_kurier.pdf",
           %{
             error: ":timeout",
             error_code: "processing_failed",
             error_message: "Could not process the file."
           }, courier_invoice}
        ] do
      Helpers.seed_blob!(
        %{
          blob_path: "seeds/unread/#{name}",
          blob_checksum: :sha256 |> :crypto.hash("unread:#{name}") |> Base.encode16(case: :lower),
          original_filename: name,
          processing_target: :cost_invoice,
          processing_state: :failed,
          processing_metadata: failure,
          inserted_at: yesterday,
          updated_at: yesterday
        },
        bytecraft.id,
        contents
      )
    end
  end

  # Invoices on the 1st of each of the three months before this one, so on whichever day the database
  # is seeded the inbox proposes a cycle, or on the free plan says that the next one is due.
  defp seed_regular_client(bytecraft) do
    for months_back <- 1..3 do
      date = Helpers.date_months_ago(months_back, 1)
      number = "BC/08/#{Helpers.month_prefix(months_back)}"

      Helpers.get_or_create_sales_invoice(number, bytecraft.id, %{
        "invoice_type" => "poland",
        "issue_date" => date,
        "sale_date" => date,
        "due_date" => Date.add(date, 14),
        "currency" => "PLN",
        "buyer_display_name" => "Studio Wzór",
        "buyer_full_name" => "Studio Wzór spółka z ograniczoną odpowiedzialnością",
        "buyer_address" => "ul. Przykładowa 7, 00-001 Warszawa",
        "buyer_country" => "PL",
        "buyer_id" => "9999999999",
        "buyer_type" => "company",
        "payment_method" => "transfer",
        "is_reverse_charge" => false,
        "is_cash_account" => false,
        "sales_invoice_items" => [
          %{
            "name" => "Opieka nad stroną internetową, #{TimeFormatter.format_date(date, "LLLL y")}",
            "quantity" => 1,
            "unit" => "szt.",
            "unit_price" => 1200.00,
            "vat_rate" => "23"
          }
        ],
        # Sent to KSeF from here, and paid outside the bank accounts Firmowid sees.
        ksef_session_reference_number: "SEED-#{number}",
        skip_invoicing: true
      })
    end
  end

  # — KSeF test scenarios —
  # Two domestic PLN invoices for the Polish seed counterparty cover the four
  # VAT rates available in the invoice form: 23%, 8%, 5%, and zw.

  @ksef_buyer %{
    "buyer_display_name" => "Północny Kod",
    "buyer_full_name" => "Północny Kod spółka z ograniczoną odpowiedzialnością",
    "buyer_address" => "ul. Warmińska 18/4, 80-857 Gdańsk",
    "buyer_country" => "PL",
    "buyer_id" => "9876543210",
    "buyer_type" => "company",
    "payment_method" => "transfer",
    "is_reverse_charge" => false,
    "is_cash_account" => false
  }

  defp seed_ksef_scenarios(bytecraft, cps, prefix) do
    seed_ksef_audit_draft(bytecraft, cps, prefix)
    seed_ksef_mvp_draft(bytecraft, cps, prefix)
  end

  # Drafts ready to issue against the KSeF test environment.
  defp seed_ksef_audit_draft(bytecraft, cps, prefix) do
    Helpers.get_or_create_sales_invoice_draft(
      "Scenariusz KSeF: audyt architektury (#{prefix})",
      bytecraft.id,
      Map.merge(@ksef_buyer, %{
        "invoice_type" => "poland",
        "issue_date" => Helpers.date_this_month(15),
        "sale_date" => Helpers.date_this_month(15),
        "due_date" => Helpers.date_this_month(28),
        "currency" => "PLN",
        "counterparty_id" => cps.polnocny_kod.id,
        "sales_invoice_items" => [
          %{
            "name" => "Audyt architektury — migracja do mikroserwisów",
            "quantity" => 40,
            "unit" => "godz.",
            "unit_price" => 250.00,
            "vat_rate" => "23"
          },
          %{
            "name" => "Konsultacje DevOps — konfiguracja CI/CD dla systemu tras",
            "quantity" => 8,
            "unit" => "godz.",
            "unit_price" => 300.00,
            "vat_rate" => "8"
          }
        ]
      })
    )
  end

  defp seed_ksef_mvp_draft(bytecraft, cps, prefix) do
    Helpers.get_or_create_sales_invoice_draft(
      "Scenariusz KSeF: prototyp MVP (#{prefix})",
      bytecraft.id,
      Map.merge(@ksef_buyer, %{
        "invoice_type" => "poland",
        "issue_date" => Helpers.date_this_month(10),
        "sale_date" => Helpers.date_this_month(10),
        "due_date" => Helpers.date_this_month(24),
        "currency" => "PLN",
        "counterparty_id" => cps.polnocny_kod.id,
        "sales_invoice_items" => [
          %{
            "name" => "Prototyp MVP — panel analityczny Północnego Kodu",
            "quantity" => 10,
            "unit" => "godz.",
            "unit_price" => 200.00,
            "vat_rate" => "5"
          },
          %{
            "name" => "Konsultacje dostępności cyfrowej",
            "quantity" => 4,
            "unit" => "godz.",
            "unit_price" => 180.00,
            "vat_rate" => "zw"
          }
        ]
      })
    )
  end

  # — S08 deterministic assistant scenario (current month invoice) —
  defp seed_s08_current_month_invoice(bytecraft, prefix) do
    Helpers.get_or_create_sales_invoice("BC/06/#{prefix}", bytecraft.id, %{
      "invoice_type" => "poland",
      "issue_date" => Helpers.date_this_month(14),
      "sale_date" => Helpers.date_this_month(14),
      "due_date" => Helpers.date_this_month(28),
      "currency" => "PLN",
      "buyer_display_name" => "Aurora Retail Sp. z o.o.",
      "buyer_full_name" => "Aurora Retail Sp. z o.o.",
      "buyer_address" => "ul. Handlowa 12, 00-950 Warszawa",
      "buyer_country" => "PL",
      "buyer_id" => "5252445767",
      "buyer_type" => "company",
      "payment_method" => "transfer",
      "is_reverse_charge" => false,
      "is_cash_account" => false,
      "sales_invoice_items" => [
        %{
          "name" => "Pakiet wdrożeniowy Aurora Retail",
          "quantity" => 1,
          "unit" => "szt.",
          "unit_price" => 1000.00,
          "vat_rate" => "23"
        }
      ]
    })
  end

  # — Counterparty suggestions on management page —
  defp seed_counterparty_suggestion_invoices(bytecraft, cps) do
    seed_ghostpet_suggestion_invoices(bytecraft, cps)
    seed_samsung_suggestion_invoices(bytecraft, cps)
  end

  defp seed_ghostpet_suggestion_invoices(bytecraft, cps) do
    base_attrs = %{
      "invoice_type" => "foreign",
      "buyer_display_name" => "GhostPet Inc.",
      "buyer_full_name" => "GhostPet Inc.",
      "buyer_address" => "440 N Barranca Ave #7658, Covina, CA 91723",
      "buyer_country" => "US",
      "buyer_type" => "company",
      "payment_method" => "transfer",
      "is_reverse_charge" => false,
      "is_cash_account" => false,
      "sales_invoice_items" => [
        %{
          "name" => "GhostPet — test dopasowania kontrahenta po znormalizowanym identyfikatorze",
          "quantity" => 12,
          "unit" => "godz.",
          "unit_price" => 170.00,
          "vat_rate" => "np I"
        }
      ]
    }

    Helpers.get_or_create_sales_invoice(
      "UI/GHOST/01/2026",
      bytecraft.id,
      Map.merge(base_attrs, %{
        "issue_date" => Helpers.date_this_month(16),
        "sale_date" => Helpers.date_this_month(16),
        "due_date" => Helpers.date_this_month(30),
        "currency" => "USD",
        "buyer_id" => "US EIN 47 8830291"
      })
    )

    Helpers.get_or_create_sales_invoice(
      "UI/GHOST/02/2026",
      bytecraft.id,
      Map.merge(base_attrs, %{
        "issue_date" => Helpers.date_this_month(17),
        "sale_date" => Helpers.date_this_month(17),
        "due_date" => Helpers.date_this_month(min(Date.days_in_month(Helpers.today()), 31)),
        "currency" => "USD",
        "buyer_id" => "us-ein-47-8830291"
      })
    )

    cps
  end

  defp seed_samsung_suggestion_invoices(bytecraft, cps) do
    base_attrs = %{
      "invoice_type" => "foreign",
      "buyer_display_name" => "Samsung",
      "buyer_full_name" => "Samsung",
      "buyer_address" => "Huwaeng 12321/321, Seoul",
      "buyer_country" => "KR",
      "buyer_type" => "company",
      "payment_method" => "transfer",
      "is_reverse_charge" => false,
      "is_cash_account" => false,
      "sales_invoice_items" => [
        %{
          "name" => "Samsung — wdrożenie panelu partnera",
          "quantity" => 20,
          "unit" => "godz.",
          "unit_price" => 170.00,
          "vat_rate" => "np I"
        }
      ]
    }

    Helpers.get_or_create_sales_invoice(
      "UI/SAMSUNG/01/2026",
      bytecraft.id,
      Map.merge(base_attrs, %{
        "issue_date" => Helpers.date_this_month(19),
        "sale_date" => Helpers.date_this_month(19),
        "due_date" => Helpers.date_this_month(min(Date.days_in_month(Helpers.today()), 31)),
        "currency" => "USD",
        "buyer_id" => "123-123-12"
      })
    )

    Helpers.get_or_create_sales_invoice(
      "UI/SAMSUNG/02/2026",
      bytecraft.id,
      Map.merge(base_attrs, %{
        "issue_date" => Helpers.date_this_month(20),
        "sale_date" => Helpers.date_this_month(20),
        "due_date" => Helpers.date_this_month(min(Date.days_in_month(Helpers.today()), 31)),
        "currency" => "USD",
        "buyer_id" => "123 123 12"
      })
    )

    cps
  end

  # — Unpaid invoices whose due dates have just passed —
  # Counted from today, so the inbox shows them on whichever day the database is seeded.
  defp seed_unpaid_invoices(bytecraft, cps, prefix) do
    due_date = Date.add(Helpers.today(), -3)
    issue_date = Date.add(due_date, -14)

    Helpers.get_or_create_cost_invoice("DK/#{prefix}", bytecraft.id, %{
      seller: "Drukarnia Kolorowa Sp. z o.o.",
      seller_display_name: "Drukarnia Kolorowa",
      seller_address: "ul. Przykładowa 5, 00-001 Warszawa",
      account_number: "PL61109010140000071219812874",
      sale_date: issue_date,
      issue_date: issue_date,
      due_date: due_date,
      amount: Helpers.money!("PLN", -246.00),
      vat_amount: Helpers.vat_from_gross(246.00),
      description: "Wizytówki",
      payment_method: :bank_transfer,
      skip_invoicing: false
    })

    Helpers.get_or_create_sales_invoice(
      "BC/07/#{prefix}",
      bytecraft.id,
      Map.merge(@ksef_buyer, %{
        "invoice_type" => "poland",
        "issue_date" => issue_date,
        "sale_date" => issue_date,
        "due_date" => due_date,
        "currency" => "PLN",
        "counterparty_id" => cps.polnocny_kod.id,
        "sales_invoice_items" => [
          %{
            "name" => "Warsztat z dostępności cyfrowej",
            "quantity" => 1,
            "unit" => "szt.",
            "unit_price" => 700.00,
            "vat_rate" => "23"
          }
        ]
      })
    )
  end

  # Builds a scope for Ash calls in seeds. Uses bytecraft.id as tenant and a
  # synthetic admin actor to bypass policies.
  defp seed_scope(bytecraft) do
    %Firmowid.Scope{
      actor: %User{
        id: "00000000-0000-0000-0000-000000000000",
        member: %Member{role: :admin, organization_id: bytecraft.id}
      },
      tenant: bytecraft.id
    }
  end

  defp find_sales_invoice(inv_number, org_id) do
    query =
      SalesInvoice
      |> Ash.Query.filter(invoice_number == ^inv_number and organization_id == ^org_id)
      |> Ash.Query.limit(1)

    case SalesInvoice.list(query: query, tenant: org_id, actor: @seed_actor) do
      {:ok, [invoice | _]} -> invoice
      _ -> nil
    end
  end
end
