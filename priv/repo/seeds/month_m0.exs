# credo:disable-for-this-file Credo.Check.Readability.Specs
defmodule Firmowid.Seeds.MonthM0 do
  @moduledoc """
  Seeds for M-0 (current month) — mostly unmatched, KSeF showcase.

  Unmatched transactions (raw bank feed): TacoOverflow partial, OVH, Regus,
    OpenCode, Biuro Plus, ING bank fee, GitHub.

  Unmatched cost invoice: OVH Cloud (current month).

  Payment file: two invoices of Żółta Łąka, one with split payment, one without an account number,
    and one in EUR (Musterhost).

  Regular supplier without an invoice this month: Acme, six monthly invoices before it.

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
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Seeds.Helpers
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
    seed_thb_fee(bytecraft, banks)
    seed_matched_ghostpet(bytecraft, banks, projects, cps, prefix)
    seed_unmatched_cost_invoice(bytecraft, prefix)
    seed_payment_file_invoices(bytecraft, prefix)
    seed_foreign_cost_invoice(bytecraft, prefix)
    seed_late_supplier(bytecraft)
    seed_ksef_scenarios(bytecraft, cps, prefix)
    seed_s08_current_month_invoice(bytecraft, prefix)
    seed_counterparty_suggestion_invoices(bytecraft, cps)
  end

  # — Unmatched transactions (raw bank feed) —
  defp seed_unmatched_transactions(bytecraft, banks) do
    transactions = [
      %{
        internal_transaction_id: "m0_taco_partial",
        creditor_name: "Biuro Cyfrowe sp. z o.o.",
        creditor_account: "PL70105000997603123456789013",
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
        debtor_account: "PL70105000997603123456789013",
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
      %{
        internal_transaction_id: "m0_github",
        creditor_name: "GitHub, Inc.",
        creditor_account: "N/A",
        debtor_name: "Biuro Cyfrowe sp. z o.o.",
        debtor_account: "PL43105000997603123456789014",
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
          debtor_account: "PL22116022020000000512345678",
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
          creditor_account: "PL43105000997603123456789014",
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
      skip_invoicing: false
    })
  end

  # — Payment file: two transfers to one company, and one invoice for each reason to skip —
  defp seed_payment_file_invoices(bytecraft, prefix) do
    laka = %{
      seller: "Żółta Łąka — Usługi Porządkowe Świętosława Źrebiec Sp. z o.o.",
      seller_display_name: "Żółta Łąka",
      seller_nip: "1111111111",
      seller_address: "ul. Gęsia Szyja 7/12, 80-001 Gdańsk",
      account_number: "81109010140000071219800001"
    }

    for {identifier, ksef_number, due_day, amount, attrs} <- [
          {"FV/PORZADKI/#{prefix}/001", "1111111111-20260105-0A1B2C3D4E5F-01", 21, "1845.37", laka},
          {"FV/PORZADKI/#{prefix}/002", "1111111111-20260106-0A1B2C3D4E5F-02", 28, "310.05", laka},
          {"SP/#{prefix}", "2222222222-20260107-0A1B2C3D4E5F-03", 23, "18450.00",
           %{
             seller: "Stalbud Sp. z o.o.",
             seller_display_name: "Stalbud",
             seller_nip: "2222222222",
             seller_address: "ul. Hutnicza 3, 41-200 Sosnowiec",
             account_number: "46102010260000000099887766",
             split_payment: true
           }},
          {"KW/#{prefix}", "3333333333-20260108-0A1B2C3D4E5F-04", 24, "246.00",
           %{
             seller: "Kwiaciarnia Pod Bzem",
             seller_display_name: "Kwiaciarnia Pod Bzem",
             seller_nip: "3333333333",
             seller_address: "ul. Lipowa 5, 15-424 Białystok"
           }}
        ] do
      gross = Decimal.new(amount)

      Helpers.get_or_create_cost_invoice(
        identifier,
        bytecraft.id,
        Map.merge(
          %{
            ksef_number: ksef_number,
            ksef_downloaded_at: DateTime.utc_now(),
            sale_date: Helpers.date_this_month(4),
            issue_date: Helpers.date_this_month(6),
            due_date: Helpers.date_this_month(due_day),
            amount: Helpers.money!("PLN", Decimal.negate(gross)),
            vat_amount: Helpers.vat_from_gross(Decimal.to_float(gross)),
            description: "Faktura do paczki przelewów",
            payment_method: :bank_transfer,
            split_payment: false
          },
          attrs
        )
      )
    end
  end

  defp seed_foreign_cost_invoice(bytecraft, prefix) do
    Helpers.get_or_create_cost_invoice("MH-#{prefix}", bytecraft.id, %{
      seller: "Musterhost GmbH",
      seller_display_name: "Musterhost",
      seller_country_code: "DE",
      seller_address: "Musterstraße 1, 10115 Berlin",
      account_number: "DE89370400440532013000",
      sale_date: Helpers.date_this_month(3),
      issue_date: Helpers.date_this_month(3),
      due_date: Helpers.date_this_month(26),
      amount: Helpers.money!("EUR", -89.00),
      description: "Hosting kopii zapasowych",
      skip_invoicing: false
    })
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
