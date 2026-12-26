# credo:disable-for-this-file Credo.Check.Readability.Specs
defmodule Firmowid.Seeds.MonthM1 do
  @moduledoc """
  Seeds for M-1 (1 month ago) — mostly matched & tagged.

  Revenue (matched):
    GhostPet    50h × $170 = $8,500 (USD)   → project:GhostPet
    FlatMate    30h × £112 = £3,360 (GBP)    → project:FlatMate
    TacoOverflow 45h × €130 = €5,850 (EUR)   → project:TacoOverflow

  Revenue (unpaid, overdue — the inbox offers a reminder for the client):
    Północny Kod 15h × 200 PLN + 23% VAT = 3,690 PLN

  Costs (matched):
    OVH Cloud hosting     -2,400 PLN  → project:Firmowid
    OpenCode Zen           -€120 EUR  → :company
    Regus office rent     -4,500 PLN  → :company
    Biuro Plus supplies     -380 PLN  → untagged
    ING bank fee             -25 PLN  → :company

  Unmatched — for grouping tests:
    Hetzner (3 txns, same creditor, cost — should group)
    DigitalPigeon Inc. (2 txns, same debtor, income — should group)
    Spotify (1 txn, cost — should NOT group, too few)

  Wages (skip_invoicing, :company):
    Kinga Nowak       -4,500 PLN (30h × 150 PLN/h)
    Tomasz Wiśniewski     -4,560 PLN (38h × 120 PLN/h)
    Sabina Kowalczyk      -1,600 PLN (16h × 100 PLN/h)
    Julia Wójcik     -3,250 PLN (25h × 130 PLN/h)
    Marek Lewandowski     -3,300 PLN (30h × 110 PLN/h)

  THB:
    Outgoing conversion   -50,000 THB → :internal (skip_invoicing)
    PLN side of conv.     +4,750 PLN  → :internal (skip_invoicing)

  S08 deterministic assistant scenario (unmatched, previous month):
    Aurora Retail (5 PLN txns) +250 +300 +180 +200 +300 = +1,230 PLN
  """

  alias Firmowid.Analysis.EntityTag
  alias Firmowid.Seeds.Helpers

  def seed!(ctx) do
    %{bytecraft: bytecraft, bank_accounts: banks, projects: projects, counterparties: cps} = ctx

    sale_date = Helpers.date_months_ago(1, 15)
    issue_date = Helpers.date_months_ago(1, 16)
    due_date = Helpers.date_months_ago(1, 28)
    booking = Helpers.date_months_ago(1, 20)
    prefix = Helpers.month_prefix(1)

    seed_unmatched_for_grouping(bytecraft, banks)
    seed_never_invoiced(bytecraft, banks)
    seed_s08_sales_assistant_transactions(bytecraft, banks)

    # — Revenue transactions —

    txn_ghostpet =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_sale_ghostpet",
          creditor_name: "Biuro Cyfrowe sp. z o.o.",
          creditor_account: "PL42105000997603123456789014",
          debtor_name: "GhostPet Inc.",
          debtor_account: "N/A",
          amount: Helpers.money!("USD", 8_500.00),
          booking_date: booking,
          bank_account_id: banks.usd.id,
          skip_invoicing: false,
          remittance_information_unstructured: "Faktura BC/01/#{prefix} — GhostPet moduł papugi i AI wsparcia w żałobie"
        },
        bytecraft.id
      )

    txn_flatmate =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_sale_flatmate",
          creditor_name: "Biuro Cyfrowe sp. z o.o.",
          creditor_account: "PL19105000997603123456789015",
          debtor_name: "FlatEarth Dating Ltd.",
          debtor_account: "N/A",
          amount: Helpers.money!("GBP", 3_360.00),
          booking_date: booking,
          bank_account_id: banks.gbp.id,
          skip_invoicing: false,
          remittance_information_unstructured: "Faktura BC/02/#{prefix} — FlatMate system powiadomień na krawędzi dysku"
        },
        bytecraft.id
      )

    txn_taco =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_sale_taco",
          creditor_name: "Biuro Cyfrowe sp. z o.o.",
          creditor_account: "PL85105000997603123456789013",
          debtor_name: "TacoOverflow Inc.",
          debtor_account: "DE89370400440532013000",
          amount: Helpers.money!("EUR", 5_850.00),
          booking_date: booking,
          bank_account_id: banks.eur.id,
          skip_invoicing: false,
          remittance_information_unstructured: "Faktura BC/03/#{prefix} — TacoOverflow system odznak ostrości"
        },
        bytecraft.id
      )

    # — Cost transactions —

    txn_ovh =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_cost_ovh",
          creditor_name: "OVH Cloud Sp. z o.o.",
          creditor_account: "PL50102013300000210201234567",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL61105000997603123456789012",
          amount: Helpers.money!("PLN", -2_400.00),
          booking_date: Helpers.date_months_ago(1, 5),
          bank_account_id: banks.pln.id,
          skip_invoicing: false,
          remittance_information_unstructured: "OVH Cloud — serwery dedykowane"
        },
        bytecraft.id
      )

    txn_opencode =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_cost_opencode",
          creditor_name: "OpenCode GmbH",
          creditor_account: "DE44500105175407324931",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL85105000997603123456789013",
          amount: Helpers.money!("EUR", -120.00),
          booking_date: Helpers.date_months_ago(1, 7),
          bank_account_id: banks.eur.id,
          skip_invoicing: false,
          remittance_information_unstructured: "OpenCode Zen — asystent AI do programowania, plan zespołowy"
        },
        bytecraft.id
      )

    txn_rent =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_cost_rent",
          creditor_name: "Regus Business Centre Sp. z o.o.",
          creditor_account: "PL15109024020000000134672891",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL61105000997603123456789012",
          amount: Helpers.money!("PLN", -4_500.00),
          booking_date: Helpers.date_months_ago(1, 1),
          bank_account_id: banks.pln.id,
          skip_invoicing: false,
          remittance_information_unstructured: "Regus — wynajem biura"
        },
        bytecraft.id
      )

    txn_biuro =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_cost_biuro",
          creditor_name: "Biuro Plus Sp. z o.o.",
          creditor_account: "PL88109024020000000139876543",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL61105000997603123456789012",
          amount: Helpers.money!("PLN", -380.00),
          booking_date: Helpers.date_months_ago(1, 12),
          bank_account_id: banks.pln.id,
          skip_invoicing: false,
          remittance_information_unstructured: "Biuro Plus — papier, tonery, materiały biurowe"
        },
        bytecraft.id
      )

    txn_bankfee =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_cost_bankfee",
          creditor_name: "ING Bank Śląski S.A.",
          creditor_account: "INTERNAL",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL61105000997603123456789012",
          amount: Helpers.money!("PLN", -25.00),
          booking_date: Helpers.date_months_ago(1, 1),
          bank_account_id: banks.pln.id,
          skip_invoicing: true,
          remittance_information_unstructured: "Opłata za prowadzenie rachunku"
        },
        bytecraft.id
      )

    # — THB transactions —

    txn_thb_out =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_thb_conversion_out",
          creditor_name: "Bank Millennium S.A.",
          creditor_account: "INTERNAL",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL73116022020000000512345678",
          amount: Helpers.money!("THB", -50_000.00),
          booking_date: Helpers.date_months_ago(1, 10),
          bank_account_id: banks.thb.id,
          skip_invoicing: true,
          remittance_information_unstructured: "Przewalutowanie THB → PLN, kurs 0.095"
        },
        bytecraft.id
      )

    txn_thb_pln =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_thb_conversion_pln",
          creditor_name: "Biuro Cyfrowe sp. z o.o.",
          creditor_account: "PL61105000997603123456789012",
          debtor_name: "Bank Millennium S.A.",
          debtor_account: "INTERNAL",
          amount: Helpers.money!("PLN", 4_750.00),
          booking_date: Helpers.date_months_ago(1, 10),
          bank_account_id: banks.pln.id,
          skip_invoicing: true,
          remittance_information_unstructured: "Wpływ z przewalutowania THB → PLN (50,000 THB)"
        },
        bytecraft.id
      )

    # — Wage payment transactions (skip_invoicing — no invoice for salaries) —

    wage_booking = Helpers.date_months_ago(1, 28)

    txn_wage_kira =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_wage_kira",
          creditor_name: "Kinga Nowak",
          creditor_account: "PL11109024020000000187654321",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL61105000997603123456789012",
          amount: Helpers.money!("PLN", -4_500.00),
          booking_date: wage_booking,
          bank_account_id: banks.pln.id,
          skip_invoicing: true,
          remittance_information_unstructured: "Wynagrodzenie — Kinga Nowak, #{prefix}"
        },
        bytecraft.id
      )

    txn_wage_tomek =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_wage_tomek",
          creditor_name: "Tomasz Wiśniewski",
          creditor_account: "PL22109024020000000198765432",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL61105000997603123456789012",
          amount: Helpers.money!("PLN", -4_560.00),
          booking_date: wage_booking,
          bank_account_id: banks.pln.id,
          skip_invoicing: true,
          remittance_information_unstructured: "Wynagrodzenie — Tomasz Wiśniewski, #{prefix}"
        },
        bytecraft.id
      )

    txn_wage_sable =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_wage_sable",
          creditor_name: "Sabina Kowalczyk",
          creditor_account: "PL33109024020000000209876543",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL61105000997603123456789012",
          amount: Helpers.money!("PLN", -1_600.00),
          booking_date: wage_booking,
          bank_account_id: banks.pln.id,
          skip_invoicing: true,
          remittance_information_unstructured: "Wynagrodzenie — Sabina Kowalczyk, #{prefix}"
        },
        bytecraft.id
      )

    txn_wage_jules =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_wage_jules",
          creditor_name: "Julia Wójcik",
          creditor_account: "PL44109024020000000210987654",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL61105000997603123456789012",
          amount: Helpers.money!("PLN", -3_250.00),
          booking_date: wage_booking,
          bank_account_id: banks.pln.id,
          skip_invoicing: true,
          remittance_information_unstructured: "Wynagrodzenie — Julia Wójcik, #{prefix}"
        },
        bytecraft.id
      )

    txn_wage_maren =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_wage_maren",
          creditor_name: "Marek Lewandowski",
          creditor_account: "PL55109024020000000221098765",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL61105000997603123456789012",
          amount: Helpers.money!("PLN", -3_300.00),
          booking_date: wage_booking,
          bank_account_id: banks.pln.id,
          skip_invoicing: true,
          remittance_information_unstructured: "Wynagrodzenie — Marek Lewandowski, #{prefix}"
        },
        bytecraft.id
      )

    # — Sales invoices —

    sale_ghostpet =
      Helpers.get_or_create_sales_invoice("BC/01/#{prefix}", bytecraft.id, %{
        "invoice_type" => "foreign",
        "issue_date" => issue_date,
        "sale_date" => sale_date,
        "due_date" => due_date,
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
            "name" => "GhostPet moduł papugi — silnik rozmów nawiedzonych",
            "quantity" => 50,
            "unit" => "godz.",
            "unit_price" => 170.00,
            "vat_rate" => "np I"
          }
        ]
      })

    sale_flatmate =
      Helpers.get_or_create_sales_invoice("BC/02/#{prefix}", bytecraft.id, %{
        "invoice_type" => "foreign",
        "issue_date" => issue_date,
        "sale_date" => sale_date,
        "due_date" => due_date,
        "currency" => "GBP",
        "buyer_display_name" => "FlatMate",
        "buyer_full_name" => "FlatEarth Dating Ltd.",
        "buyer_address" => "17 Fictitious Lane, London EC2A 4NE",
        "buyer_country" => "GB",
        "buyer_type" => "company",
        "payment_method" => "transfer",
        "is_reverse_charge" => true,
        "is_cash_account" => false,
        "counterparty_id" => cps.flatearth.id,
        "sales_invoice_items" => [
          %{
            "name" => "FlatMate system powiadomień na krawędzi dysku i udostępnianie lokalizacji",
            "quantity" => 30,
            "unit" => "godz.",
            "unit_price" => 112.00,
            "vat_rate" => "np I"
          }
        ]
      })

    sale_taco =
      Helpers.get_or_create_sales_invoice("BC/03/#{prefix}", bytecraft.id, %{
        "invoice_type" => "foreign",
        "issue_date" => issue_date,
        "sale_date" => sale_date,
        "due_date" => due_date,
        "currency" => "EUR",
        "buyer_display_name" => "TacoOverflow",
        "buyer_full_name" => "TacoOverflow Inc.",
        "buyer_address" => "Friedrichstraße 123, 10117 Berlin",
        "buyer_country" => "DE",
        "buyer_id" => "317256842",
        "buyer_type" => "company",
        "payment_method" => "transfer",
        "is_reverse_charge" => true,
        "is_cash_account" => false,
        "counterparty_id" => cps.taco.id,
        "sales_invoice_items" => [
          %{
            "name" => "TacoOverflow system odznak ostrości i przygotowanie do Serii A",
            "quantity" => 45,
            "unit" => "godz.",
            "unit_price" => 130.00,
            "vat_rate" => "np II"
          }
        ]
      })

    # Overdue with no transfer that could pay it: the assistant computes the interest for it.
    Helpers.get_or_create_sales_invoice("BC/04/#{prefix}", bytecraft.id, %{
      "invoice_type" => "poland",
      "issue_date" => Helpers.date_months_ago(1, 16),
      "sale_date" => Helpers.date_months_ago(1, 16),
      "due_date" => Helpers.date_months_ago(1, 30),
      "currency" => "PLN",
      "buyer_display_name" => "Meblarnia Dębowa",
      "buyer_full_name" => "Meblarnia Dębowa Sp. z o.o.",
      "buyer_address" => "ul. Stolarska 7, 61-001 Poznań",
      "buyer_country" => "PL",
      "buyer_id" => "1111111111",
      "buyer_type" => "company",
      "payment_method" => "transfer",
      "is_reverse_charge" => false,
      "is_cash_account" => false,
      "sales_invoice_items" => [
        %{
          "name" => "Sklep internetowy z konfiguratorem mebli",
          "quantity" => 1,
          "unit" => "szt.",
          "unit_price" => 5_000.00,
          "vat_rate" => "23"
        }
      ]
    })

    # Unpaid past its term on whichever day the database is seeded, so the inbox offers a reminder.
    Helpers.get_or_create_sales_invoice("BC/05/#{prefix}", bytecraft.id, %{
      "invoice_type" => "poland",
      "issue_date" => issue_date,
      "sale_date" => sale_date,
      "due_date" => due_date,
      "currency" => "PLN",
      "buyer_display_name" => "Północny Kod",
      "buyer_full_name" => "Północny Kod spółka z ograniczoną odpowiedzialnością",
      "buyer_address" => "ul. Warmińska 18/4, 80-857 Gdańsk",
      "buyer_country" => "PL",
      "buyer_id" => "9876543210",
      "buyer_type" => "company",
      "payment_method" => "transfer",
      "is_reverse_charge" => false,
      "is_cash_account" => false,
      "counterparty_id" => cps.polnocny_kod.id,
      "sales_invoice_items" => [
        %{
          "name" => "Panel analityczny — utrzymanie i rozwój",
          "quantity" => 15,
          "unit" => "godz.",
          "unit_price" => 200.00,
          "vat_rate" => "23"
        }
      ]
    })

    # — Cost invoices —

    cost_ovh =
      Helpers.get_or_create_cost_invoice("OVH/#{prefix}", bytecraft.id, %{
        seller: "OVH Cloud Sp. z o.o.",
        seller_display_name: "OVH Cloud",
        seller_address: "ul. Swobodna 1, 50-088 Wrocław",
        seller_nip: "1234563218",
        account_number: "PL50102013300000210201234567",
        sale_date: sale_date,
        issue_date: issue_date,
        due_date: due_date,
        amount: Helpers.money!("PLN", -2_400.00),
        vat_amount: Helpers.vat_from_gross(2_400.00),
        description: "Serwery dedykowane — środowisko produkcyjne + staging",
        skip_invoicing: false
      })

    cost_opencode =
      Helpers.get_or_create_cost_invoice("OC/#{prefix}", bytecraft.id, %{
        seller: "OpenCode GmbH",
        seller_display_name: "OpenCode",
        seller_address: "Invalidenstraße 115, 10115 Berlin",
        sale_date: sale_date,
        issue_date: issue_date,
        due_date: due_date,
        amount: Helpers.money!("EUR", -120.00),
        vat_amount: Decimal.new(0),
        description: "OpenCode Zen — asystent AI do programowania, plan zespołowy, 5 stanowisk",
        skip_invoicing: false
      })

    cost_rent =
      Helpers.get_or_create_cost_invoice("REG/#{prefix}", bytecraft.id, %{
        seller: "Regus Business Centre Sp. z o.o.",
        seller_display_name: "Regus",
        seller_address: "ul. Marszałkowska 11, 00-624 Warszawa",
        sale_date: sale_date,
        issue_date: issue_date,
        due_date: due_date,
        amount: Helpers.money!("PLN", -4_500.00),
        vat_amount: Helpers.vat_from_gross(4_500.00),
        description: "Wynajem biura — open space + sala konferencyjna",
        skip_invoicing: false
      })

    cost_biuro =
      Helpers.get_or_create_cost_invoice("BP/#{prefix}", bytecraft.id, %{
        seller: "Biuro Plus Sp. z o.o.",
        seller_display_name: "Biuro Plus",
        seller_address: "ul. Biurowa 10, 31-200 Kraków",
        sale_date: sale_date,
        issue_date: issue_date,
        due_date: due_date,
        amount: Helpers.money!("PLN", -380.00),
        vat_amount: Helpers.vat_from_gross(380.00),
        description: "Artykuły biurowe: papier A4, tonery HP, materiały eksploatacyjne",
        skip_invoicing: false
      })

    # — Matching —

    Helpers.connect_sales_invoice_transaction!(sale_ghostpet.id, txn_ghostpet.id, bytecraft.id)
    Helpers.connect_sales_invoice_transaction!(sale_flatmate.id, txn_flatmate.id, bytecraft.id)
    Helpers.connect_sales_invoice_transaction!(sale_taco.id, txn_taco.id, bytecraft.id)

    Helpers.connect_cost_invoice_transaction!(cost_ovh.id, txn_ovh.id, bytecraft.id)
    Helpers.connect_cost_invoice_transaction!(cost_opencode.id, txn_opencode.id, bytecraft.id)
    Helpers.connect_cost_invoice_transaction!(cost_rent.id, txn_rent.id, bytecraft.id)
    Helpers.connect_cost_invoice_transaction!(cost_biuro.id, txn_biuro.id, bytecraft.id)

    # — Tagging —
    scope = seed_scope(bytecraft)

    # Revenue → project tags
    tag_project!(:sales_invoice, sale_ghostpet.id, [projects.ghostpet.tag_definition_id], scope)
    tag_project!(:sales_invoice, sale_flatmate.id, [projects.flatmate.tag_definition_id], scope)
    tag_project!(:sales_invoice, sale_taco.id, [projects.taco.tag_definition_id], scope)

    # Costs → mixed tags
    tag_project!(:cost_invoice, cost_ovh.id, [projects.firmowid.tag_definition_id], scope)
    tag_category!(:cost_invoice, cost_opencode.id, :company, scope)
    tag_category!(:cost_invoice, cost_rent.id, :company, scope)
    # cost_biuro intentionally untagged

    # Bank fee → :company
    tag_category!(:transaction, txn_bankfee.id, :company, scope)

    # THB → :internal
    tag_category!(:transaction, txn_thb_out.id, :internal, scope)
    tag_category!(:transaction, txn_thb_pln.id, :internal, scope)

    # Wages → project tags (all projects person worked on)
    tag_project!(
      :transaction,
      txn_wage_kira.id,
      [projects.firmowid.tag_definition_id, projects.flatmate.tag_definition_id],
      scope
    )

    tag_project!(
      :transaction,
      txn_wage_tomek.id,
      [
        projects.firmowid.tag_definition_id,
        projects.ghostpet.tag_definition_id,
        projects.taco.tag_definition_id
      ],
      scope
    )

    tag_project!(:transaction, txn_wage_sable.id, [projects.flatmate.tag_definition_id], scope)
    tag_project!(:transaction, txn_wage_jules.id, [projects.taco.tag_definition_id], scope)

    tag_project!(
      :transaction,
      txn_wage_maren.id,
      [projects.ghostpet.tag_definition_id, projects.taco.tag_definition_id],
      scope
    )
  end

  defp seed_s08_sales_assistant_transactions(bytecraft, banks) do
    transactions = [
      %{id: 1, amount: 250.00, day: 4},
      %{id: 2, amount: 300.00, day: 6},
      %{id: 3, amount: 180.00, day: 12},
      %{id: 4, amount: 200.00, day: 18},
      %{id: 5, amount: 300.00, day: 25}
    ]

    Enum.each(transactions, fn %{id: id, amount: amount, day: day} ->
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m1_s08_aurora_#{id}",
          creditor_name: "Biuro Cyfrowe sp. z o.o.",
          creditor_account: "PL61105000997603123456789012",
          debtor_name: "Aurora Retail Sp. z o.o.",
          debtor_account: "PL95109010140000071219812874",
          amount: Helpers.money!("PLN", amount),
          booking_date: Helpers.date_months_ago(1, day),
          bank_account_id: banks.pln.id,
          skip_invoicing: false,
          remittance_information_unstructured: "Aurora Retail — płatność częściowa #{id}/5"
        },
        bytecraft.id
      )
    end)
  end

  # — Unmatched transactions for grouping tests —

  defp seed_unmatched_for_grouping(bytecraft, banks) do
    transactions = [
      # Hetzner — 3 cost transactions from the same creditor → should group
      %{
        internal_transaction_id: "m1_hetzner_1",
        creditor_name: "Hetzner Online GmbH",
        creditor_account: "DE72100110012627388415",
        debtor_name: "Biuro Cyfrowe sp. z o.o.",
        debtor_account: "PL85105000997603123456789013",
        amount: Helpers.money!("EUR", -89.00),
        booking_date: Helpers.date_months_ago(1, 3),
        bank_account_id: banks.eur.id,
        skip_invoicing: false,
        remittance_information_unstructured: "Hetzner Cloud — CX41 serwer produkcyjny"
      },
      %{
        internal_transaction_id: "m1_hetzner_2",
        creditor_name: "Hetzner Online GmbH",
        creditor_account: "DE72100110012627388415",
        debtor_name: "Biuro Cyfrowe sp. z o.o.",
        debtor_account: "PL85105000997603123456789013",
        amount: Helpers.money!("EUR", -45.00),
        booking_date: Helpers.date_months_ago(1, 10),
        bank_account_id: banks.eur.id,
        skip_invoicing: false,
        remittance_information_unstructured: "Hetzner Cloud — CPX21 serwer staging"
      },
      %{
        internal_transaction_id: "m1_hetzner_3",
        creditor_name: "Hetzner Online GmbH",
        creditor_account: "DE72100110012627388415",
        debtor_name: "Biuro Cyfrowe sp. z o.o.",
        debtor_account: "PL85105000997603123456789013",
        amount: Helpers.money!("EUR", -12.50),
        booking_date: Helpers.date_months_ago(1, 15),
        bank_account_id: banks.eur.id,
        skip_invoicing: false,
        remittance_information_unstructured: "Hetzner Cloud — backup storage BX11"
      },
      # DigitalPigeon — 2 income transactions from the same debtor → should group
      %{
        internal_transaction_id: "m1_dpigeon_1",
        creditor_name: "Biuro Cyfrowe sp. z o.o.",
        creditor_account: "PL85105000997603123456789013",
        debtor_name: "DigitalPigeon Inc.",
        debtor_account: "DE89370400440532019999",
        amount: Helpers.money!("EUR", 1_200.00),
        booking_date: Helpers.date_months_ago(1, 8),
        bank_account_id: banks.eur.id,
        skip_invoicing: false,
        remittance_information_unstructured: "DigitalPigeon — konsultacje API integracji, faza 1"
      },
      %{
        internal_transaction_id: "m1_dpigeon_2",
        creditor_name: "Biuro Cyfrowe sp. z o.o.",
        creditor_account: "PL85105000997603123456789013",
        debtor_name: "DigitalPigeon Inc.",
        debtor_account: "DE89370400440532019999",
        amount: Helpers.money!("EUR", 800.00),
        booking_date: Helpers.date_months_ago(1, 18),
        bank_account_id: banks.eur.id,
        skip_invoicing: false,
        remittance_information_unstructured: "DigitalPigeon — konsultacje API integracji, faza 2"
      },
      # Spotify — 1 cost transaction, should NOT group (only 1 txn)
      %{
        internal_transaction_id: "m1_spotify",
        creditor_name: "Spotify AB",
        creditor_account: "SE3550000000058398257466",
        debtor_name: "Biuro Cyfrowe sp. z o.o.",
        debtor_account: "PL85105000997603123456789013",
        amount: Helpers.money!("EUR", -17.99),
        booking_date: Helpers.date_months_ago(1, 1),
        bank_account_id: banks.eur.id,
        skip_invoicing: false,
        remittance_information_unstructured: "Spotify Premium — subskrypcja zespołowa"
      }
    ]

    Enum.each(transactions, fn attrs ->
      Helpers.seed_transaction!(attrs, bytecraft.id)
    end)
  end

  # Payees that never send an invoice. Two parkings were skipped and two wait in the inbox: skipping
  # one of these teaches Firmowid to skip the other. It already learned the car wash.
  defp seed_never_invoiced(bytecraft, banks) do
    transfers = [
      {"m1_parking_1", "Zen Parking", -30.00, {3, 4}, %{skip_invoicing: true}},
      {"m1_parking_2", "Zen Parking", -24.00, {2, 11}, %{skip_invoicing: true}},
      {"m1_parking_3", "Zen Parking", -30.00, {1, 6}, %{}},
      {"m1_parking_4", "Zen Parking", -36.00, {1, 20}, %{}},
      {"m1_car_wash_1", "Myjnia Bąbelek", -45.00, {3, 8}, %{skip_invoicing: true}},
      {"m1_car_wash_2", "Myjnia Bąbelek", -45.00, {3, 22}, %{skip_invoicing: true}},
      {"m1_car_wash_3", "Myjnia Bąbelek", -45.00, {2, 15}, %{skip_invoicing: true}},
      {"m1_car_wash_4", "Myjnia Bąbelek", -45.00, {1, 14}, %{skip_invoicing: true, auto_skipped: true}}
    ]

    for {id, payee, amount, {months_ago, day}, attrs} <- transfers do
      Helpers.seed_transaction!(
        Map.merge(
          %{
            internal_transaction_id: id,
            creditor_name: payee,
            debtor_name: "Biuro Cyfrowe sp. z o.o.",
            debtor_account: "PL61105000997603123456789012",
            amount: Helpers.money!("PLN", amount),
            booking_date: Helpers.date_months_ago(months_ago, day),
            bank_account_id: banks.pln.id,
            skip_invoicing: false,
            remittance_information_unstructured: "Płatność kartą"
          },
          attrs
        ),
        bytecraft.id
      )
    end
  end

  defp tag_category!(entity_type, resource_id, kind, scope) do
    EntityTag.set_entity_category!(
      %{entity_type: entity_type, resource_id: resource_id, kind: kind},
      scope: scope
    )
  end

  defp tag_project!(entity_type, resource_id, tag_definition_ids, scope) do
    EntityTag.set_entity_project_tags!(
      %{
        entity_type: entity_type,
        resource_id: resource_id,
        tag_definition_ids: tag_definition_ids
      },
      scope: scope
    )
  end

  defp seed_scope(bytecraft) do
    %Firmowid.Scope{
      actor: %Firmowid.Core.User{
        id: "00000000-0000-0000-0000-000000000000",
        member: %Firmowid.Core.Member{role: :admin, organization_id: bytecraft.id}
      },
      tenant: bytecraft.id
    }
  end
end
