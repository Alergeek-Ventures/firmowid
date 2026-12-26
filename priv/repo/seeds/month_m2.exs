# credo:disable-for-this-file Credo.Check.Readability.Specs
defmodule Firmowid.Seeds.MonthM2 do
  @moduledoc """
  Seeds for M-2 (2 months ago) — fully matched & tagged.

  Revenue:
    GhostPet    35h × $170 = $5,950 (USD)   → project:GhostPet
    FlatMate    40h × £112 = £4,480 (GBP)    → project:FlatMate
    TacoOverflow 60h × €130 = €7,800 (EUR)   → project:TacoOverflow

  Costs:
    OVH Cloud hosting     -2,400 PLN  → project:Firmowid
    GitHub Actions+Copilot  -$250 USD → :company
    Regus office rent     -4,500 PLN  → :company
    Apple laptops (3×)   -18,000 PLN  → :company
    Dell monitors (3×)    -4,500 PLN  → untagged

  Wages (skip_invoicing, :company):
    Kinga Nowak       -4,800 PLN (32h × 150 PLN/h)
    Tomasz Wiśniewski     -4,320 PLN (36h × 120 PLN/h)
    Sabina Kowalczyk      -1,800 PLN (18h × 100 PLN/h)
    Julia Wójcik     -3,510 PLN (27h × 130 PLN/h)
    Marek Lewandowski     -3,080 PLN (28h × 110 PLN/h)

  THB:
    Incoming freelance   +150,000 THB → :internal (skip_invoicing)
    Outgoing conversion   -50,000 THB → :internal (skip_invoicing)
    PLN side of conv.     +4,800 PLN  → :internal (skip_invoicing)
  """

  alias Firmowid.Analysis.EntityTag
  alias Firmowid.Seeds.Helpers

  def seed!(ctx) do
    %{bytecraft: bytecraft, bank_accounts: banks, projects: projects, counterparties: cps} = ctx

    sale_date = Helpers.date_months_ago(2, 10)
    issue_date = Helpers.date_months_ago(2, 11)
    due_date = Helpers.date_months_ago(2, 25)
    booking = Helpers.date_months_ago(2, 15)
    prefix = Helpers.month_prefix(2)

    # — Revenue transactions —

    txn_ghostpet =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m2_sale_ghostpet",
          creditor_name: "Biuro Cyfrowe sp. z o.o.",
          creditor_account: "PL43105000997603123456789014",
          debtor_name: "GhostPet Inc.",
          debtor_account: "N/A",
          amount: Helpers.money!("USD", 5_950.00),
          booking_date: booking,
          bank_account_id: banks.usd.id,
          skip_invoicing: false,
          remittance_information_unstructured: "Faktura BC/01/#{prefix} — platforma rozmów AI z pupilami"
        },
        bytecraft.id
      )

    txn_flatmate =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m2_sale_flatmate",
          creditor_name: "Biuro Cyfrowe sp. z o.o.",
          creditor_account: "PL16105000997603123456789015",
          debtor_name: "FlatEarth Dating Ltd.",
          debtor_account: "N/A",
          amount: Helpers.money!("GBP", 4_480.00),
          booking_date: booking,
          bank_account_id: banks.gbp.id,
          skip_invoicing: false,
          remittance_information_unstructured: "Faktura BC/02/#{prefix} — FlatMate mapa dysku i silnik dopasowań"
        },
        bytecraft.id
      )

    txn_taco =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m2_sale_taco",
          creditor_name: "Biuro Cyfrowe sp. z o.o.",
          creditor_account: "PL70105000997603123456789013",
          debtor_name: "TacoOverflow Inc.",
          debtor_account: "DE89370400440532013000",
          amount: Helpers.money!("EUR", 7_800.00),
          booking_date: booking,
          bank_account_id: banks.eur.id,
          skip_invoicing: false,
          remittance_information_unstructured: "Faktura BC/03/#{prefix} — TacoOverflow silnik oceny ostrości i wdrożenie"
        },
        bytecraft.id
      )

    # — Cost transactions —

    txn_ovh =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m2_cost_ovh",
          creditor_name: "OVH Cloud Sp. z o.o.",
          creditor_account: "PL50102013300000210201234567",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL97105000997603123456789012",
          amount: Helpers.money!("PLN", -2_400.00),
          booking_date: Helpers.date_months_ago(2, 5),
          bank_account_id: banks.pln.id,
          skip_invoicing: false,
          remittance_information_unstructured: "OVH Cloud — serwery dedykowane, środowisko produkcyjne"
        },
        bytecraft.id
      )

    txn_github =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m2_cost_github",
          creditor_name: "GitHub, Inc.",
          creditor_account: "N/A",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL43105000997603123456789014",
          amount: Helpers.money!("USD", -250.00),
          booking_date: Helpers.date_months_ago(2, 3),
          bank_account_id: banks.usd.id,
          skip_invoicing: false,
          remittance_information_unstructured: "GitHub Actions CI/CD + Copilot Business — 5 stanowisk"
        },
        bytecraft.id
      )

    txn_rent =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m2_cost_rent",
          creditor_name: "Regus Business Centre Sp. z o.o.",
          creditor_account: "PL15109024020000000134672891",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL97105000997603123456789012",
          amount: Helpers.money!("PLN", -4_500.00),
          booking_date: Helpers.date_months_ago(2, 1),
          bank_account_id: banks.pln.id,
          skip_invoicing: false,
          remittance_information_unstructured: "Regus — wynajem biura, ul. Marszałkowska 11/4"
        },
        bytecraft.id
      )

    txn_laptops =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m2_cost_laptops",
          creditor_name: "Apple Polska Sp. z o.o.",
          creditor_account: "PL68109024020000000130567892",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL97105000997603123456789012",
          amount: Helpers.money!("PLN", -18_000.00),
          booking_date: Helpers.date_months_ago(2, 8),
          bank_account_id: banks.pln.id,
          skip_invoicing: false,
          remittance_information_unstructured: "Apple MacBook Pro 14\" M3 Pro × 3 szt."
        },
        bytecraft.id
      )

    txn_monitors =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m2_cost_monitors",
          creditor_name: "Dell Technologies Sp. z o.o.",
          creditor_account: "PL22109024020000000131987654",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL97105000997603123456789012",
          amount: Helpers.money!("PLN", -4_500.00),
          booking_date: Helpers.date_months_ago(2, 12),
          bank_account_id: banks.pln.id,
          skip_invoicing: false,
          remittance_information_unstructured: "Dell U2723QE 4K × 3 szt."
        },
        bytecraft.id
      )

    # — THB transactions (all skip_invoicing) —

    txn_thb_in =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m2_thb_freelance_in",
          creditor_name: "Biuro Cyfrowe sp. z o.o.",
          creditor_account: "PL22116022020000000512345678",
          debtor_name: "Siam Digital Co., Ltd.",
          debtor_account: "TH0212345678901234567890",
          amount: Helpers.money!("THB", 150_000.00),
          booking_date: Helpers.date_months_ago(2, 7),
          bank_account_id: banks.thb.id,
          skip_invoicing: true,
          remittance_information_unstructured: "Wpłata freelance — Julia Wójcik, projekt tajskiego startupu"
        },
        bytecraft.id
      )

    txn_thb_out =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m2_thb_conversion_out",
          creditor_name: "Bank Millennium S.A.",
          creditor_account: "INTERNAL",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL22116022020000000512345678",
          amount: Helpers.money!("THB", -50_000.00),
          booking_date: Helpers.date_months_ago(2, 9),
          bank_account_id: banks.thb.id,
          skip_invoicing: true,
          remittance_information_unstructured: "Przewalutowanie THB → PLN, kurs 0.096"
        },
        bytecraft.id
      )

    txn_thb_pln =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m2_thb_conversion_pln",
          creditor_name: "Biuro Cyfrowe sp. z o.o.",
          creditor_account: "PL97105000997603123456789012",
          debtor_name: "Bank Millennium S.A.",
          debtor_account: "INTERNAL",
          amount: Helpers.money!("PLN", 4_800.00),
          booking_date: Helpers.date_months_ago(2, 9),
          bank_account_id: banks.pln.id,
          skip_invoicing: true,
          remittance_information_unstructured: "Wpływ z przewalutowania THB → PLN (50,000 THB)"
        },
        bytecraft.id
      )

    # — Wage payment transactions (skip_invoicing — no invoice for salaries) —

    wage_booking = Helpers.date_months_ago(2, 28)

    txn_wage_kira =
      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "m2_wage_kira",
          creditor_name: "Kinga Nowak",
          creditor_account: "PL11109024020000000187654321",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL97105000997603123456789012",
          amount: Helpers.money!("PLN", -4_800.00),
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
          internal_transaction_id: "m2_wage_tomek",
          creditor_name: "Tomasz Wiśniewski",
          creditor_account: "PL22109024020000000198765432",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL97105000997603123456789012",
          amount: Helpers.money!("PLN", -4_320.00),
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
          internal_transaction_id: "m2_wage_sable",
          creditor_name: "Sabina Kowalczyk",
          creditor_account: "PL33109024020000000209876543",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL97105000997603123456789012",
          amount: Helpers.money!("PLN", -1_800.00),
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
          internal_transaction_id: "m2_wage_jules",
          creditor_name: "Julia Wójcik",
          creditor_account: "PL44109024020000000210987654",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL97105000997603123456789012",
          amount: Helpers.money!("PLN", -3_510.00),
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
          internal_transaction_id: "m2_wage_maren",
          creditor_name: "Marek Lewandowski",
          creditor_account: "PL55109024020000000221098765",
          debtor_name: "Biuro Cyfrowe sp. z o.o.",
          debtor_account: "PL97105000997603123456789012",
          amount: Helpers.money!("PLN", -3_080.00),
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
            "name" => "Platforma rozmów AI z pupilami — rozwój i utrzymanie",
            "quantity" => 35,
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
            "name" => "FlatMate mapa dysku i algorytm dopasowań — sprint 7-8",
            "quantity" => 40,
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
            "name" => "TacoOverflow silnik oceny ostrości i wdrożenie na Raspberry Pi",
            "quantity" => 60,
            "unit" => "godz.",
            "unit_price" => 130.00,
            "vat_rate" => "np II"
          }
        ]
      })

    # — Cost invoices —

    cost_ovh =
      Helpers.get_or_create_cost_invoice("OVH/#{prefix}", bytecraft.id, %{
        seller: "OVH Cloud Sp. z o.o.",
        seller_display_name: "OVH Cloud",
        seller_address: "ul. Swobodna 1, 50-088 Wrocław",
        sale_date: sale_date,
        issue_date: issue_date,
        due_date: due_date,
        amount: Helpers.money!("PLN", -2_400.00),
        vat_amount: Helpers.vat_from_gross(2_400.00),
        description: "Serwery dedykowane — środowisko produkcyjne + staging",
        skip_invoicing: false
      })

    cost_github =
      Helpers.get_or_create_cost_invoice("GH/#{prefix}", bytecraft.id, %{
        seller: "GitHub, Inc.",
        seller_display_name: "GitHub",
        seller_address: "88 Colin P Kelly Jr St, San Francisco, CA 94107",
        sale_date: sale_date,
        issue_date: issue_date,
        due_date: due_date,
        amount: Helpers.money!("USD", -250.00),
        vat_amount: Decimal.new(0),
        description: "GitHub Actions CI/CD minuty + Copilot Business — 5 stanowisk",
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

    cost_laptops =
      Helpers.get_or_create_cost_invoice("APL/#{prefix}", bytecraft.id, %{
        seller: "Apple Polska Sp. z o.o.",
        seller_display_name: "Apple",
        seller_address: "ul. Emilii Plater 53, 00-113 Warszawa",
        sale_date: Helpers.date_months_ago(2, 8),
        issue_date: Helpers.date_months_ago(2, 8),
        due_date: Helpers.date_months_ago(2, 22),
        amount: Helpers.money!("PLN", -18_000.00),
        vat_amount: Helpers.vat_from_gross(18_000.00),
        description: "MacBook Pro 14\" M3 Pro × 3 szt. — onboarding nowych pracowników",
        skip_invoicing: false
      })

    cost_monitors =
      Helpers.get_or_create_cost_invoice("DELL/#{prefix}", bytecraft.id, %{
        seller: "Dell Technologies Sp. z o.o.",
        seller_display_name: "Dell",
        seller_address: "ul. Domaniewska 39A, 02-672 Warszawa",
        sale_date: Helpers.date_months_ago(2, 12),
        issue_date: Helpers.date_months_ago(2, 12),
        due_date: Helpers.date_months_ago(2, 26),
        amount: Helpers.money!("PLN", -4_500.00),
        vat_amount: Helpers.vat_from_gross(4_500.00),
        description: "Dell U2723QE 27\" 4K USB-C × 3 szt.",
        skip_invoicing: false
      })

    # — Matching (invoice ↔ transaction) —

    Helpers.connect_sales_invoice_transaction!(sale_ghostpet.id, txn_ghostpet.id, bytecraft.id)
    Helpers.connect_sales_invoice_transaction!(sale_flatmate.id, txn_flatmate.id, bytecraft.id)
    Helpers.connect_sales_invoice_transaction!(sale_taco.id, txn_taco.id, bytecraft.id)

    Helpers.connect_cost_invoice_transaction!(cost_ovh.id, txn_ovh.id, bytecraft.id)
    Helpers.connect_cost_invoice_transaction!(cost_github.id, txn_github.id, bytecraft.id)
    Helpers.connect_cost_invoice_transaction!(cost_rent.id, txn_rent.id, bytecraft.id)
    Helpers.connect_cost_invoice_transaction!(cost_laptops.id, txn_laptops.id, bytecraft.id)
    Helpers.connect_cost_invoice_transaction!(cost_monitors.id, txn_monitors.id, bytecraft.id)

    # — Tagging —
    scope = seed_scope(bytecraft)

    # Revenue → project tags
    tag_project!(:sales_invoice, sale_ghostpet.id, [projects.ghostpet.tag_definition_id], scope)
    tag_project!(:sales_invoice, sale_flatmate.id, [projects.flatmate.tag_definition_id], scope)
    tag_project!(:sales_invoice, sale_taco.id, [projects.taco.tag_definition_id], scope)

    # Costs → mixed tags
    tag_project!(:cost_invoice, cost_ovh.id, [projects.firmowid.tag_definition_id], scope)
    tag_category!(:cost_invoice, cost_github.id, :company, scope)
    tag_category!(:cost_invoice, cost_rent.id, :company, scope)
    tag_category!(:cost_invoice, cost_laptops.id, :company, scope)
    # cost_monitors intentionally untagged

    # THB → :internal (skip_invoicing transactions tagged directly)
    tag_category!(:transaction, txn_thb_in.id, :internal, scope)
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
