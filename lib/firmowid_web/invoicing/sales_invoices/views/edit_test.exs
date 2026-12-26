defmodule FirmowidWeb.Invoicing.SalesInvoices.Views.EditTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.SalesInvoiceThirdParty
  alias Firmowid.InvoicingFixtures

  test "draft review preserves edits and issues the selected custom number to KSeF", %{conn: conn} do
    admin = admin_fixture()
    scope = %{tenant: admin.member.organization_id, actor: admin}
    invoice = draft_fixture!(admin)
    InvoicingFixtures.accept_ksef_submissions!(admin.member.organization_id)

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")

    view
    |> form("#invoice-form", form: %{internal_note: "Changed before review"})
    |> render_submit()

    assert has_element?(view, "#invoice-review")
    assert has_element?(view, "#back-to-edit", "Wróć")
    assert has_element?(view, "#internal-note", "Changed before review")
    assert is_nil(SalesInvoice.get!(invoice.id, scope: scope).invoice_number)

    view
    |> form("#invoice-number-form", invoice_number: "CUSTOM/2026/42")
    |> render_change()

    view
    |> form("#invoice-notes-form", invoice_note: "Visible note", internal_note: "Private comment")
    |> render_change()

    view |> element("#back-to-edit") |> render_click()

    assert has_element?(
             view,
             "#invoice-form textarea[name='form[internal_note]']",
             "Private comment"
           )

    view |> form("#invoice-form") |> render_submit()
    assert has_element?(view, "#invoice-number[value='CUSTOM/2026/42']")

    view |> element("#confirm-invoice-button") |> render_click()
    assert_redirect(view, ~p"/sprzedazowe/#{invoice.id}/podsumowanie")

    confirmed = SalesInvoice.get!(invoice.id, scope: scope)
    assert confirmed.invoice_number == "CUSTOM/2026/42"
    assert confirmed.invoice_note == "Visible note"
    assert confirmed.internal_note == "Private comment"
    assert confirmed.ksef_number
  end

  test "draft review lets a third party's e-mail be switched off before issuing", %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = %{tenant: organization_id, actor: admin}
    invoice = draft_fixture!(admin)
    InvoicingFixtures.accept_ksef_submissions!(organization_id)

    # As a draft from the API has it: a payer with an address is e-mailed by default.
    Ash.Seed.seed!(
      SalesInvoiceThirdParty,
      %{
        organization_id: organization_id,
        sales_invoice_id: invoice.id,
        index: 0,
        role: :payer,
        type: :company,
        country: "PL",
        tax_id: "1234563218",
        full_name: "Acme Holding S.A.",
        address: "ul. Finansowa 20, 00-003 Warszawa",
        email: "platnosci@acme-holding.example",
        send_email: true
      },
      tenant: organization_id
    )

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/sprzedazowe/#{invoice.id}/edytuj")
    view |> form("#invoice-form") |> render_submit()

    assert has_element?(view, "#invoice-party-emails-form input[name='parties[0]'][checked]")

    # A browser sends no value for an unchecked box; the test helper cannot leave one out.
    view
    |> element("#invoice-party-emails-form")
    |> render_change(%{"parties" => %{"0" => "false"}})

    refute has_element?(view, "#invoice-party-emails-form input[name='parties[0]'][checked]")

    # The choice survives going back to the form and reviewing again.
    view |> element("#back-to-edit") |> render_click()
    view |> form("#invoice-form") |> render_change()
    view |> form("#invoice-form") |> render_submit()
    assert has_element?(view, "#invoice-party-emails-form input[name='parties[0]']")
    refute has_element?(view, "#invoice-party-emails-form input[name='parties[0]'][checked]")

    view |> element("#confirm-invoice-button") |> render_click()
    assert_redirect(view, ~p"/sprzedazowe/#{invoice.id}/podsumowanie")

    assert %{invoice_number: number, third_parties: [%{role: :payer, send_email: false}]} =
             SalesInvoice.get!(invoice.id, scope: scope, load: [:third_parties])

    assert is_binary(number)
  end

  test "saving from draft review keeps the invoice unnumbered", %{conn: conn} do
    admin = admin_fixture()
    scope = %{tenant: admin.member.organization_id, actor: admin}
    invoice = draft_fixture!(admin)
    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")

    view |> form("#invoice-form") |> render_submit()
    view |> form("#invoice-number-form", invoice_number: "") |> render_change()
    assert has_element?(view, "#confirm-invoice-button[disabled]")
    view |> form("#invoice-number-form", invoice_number: "") |> render_submit()
    assert has_element?(view, "#invoice-review")
    assert is_nil(SalesInvoice.get!(invoice.id, scope: scope).invoice_number)
    view |> form("#invoice-number-form", invoice_number: "NOT-YET-ISSUED") |> render_change()
    view |> element("#invoice-review button[phx-click='save_as_draft']") |> render_click()
    assert_redirect(view, ~p"/sprzedazowe/#{invoice.id}")
    assert is_nil(SalesInvoice.get!(invoice.id, scope: scope).invoice_number)
  end

  test "switching the discount off clears the line discount the draft is saved with", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = %{tenant: admin.member.organization_id, actor: admin}
    invoice = draft_fixture!(admin)
    [item] = invoice.sales_invoice_items
    Ash.Seed.update!(item, %{discount: Decimal.new("10")})
    {:ok, view, _html} = live(log_in_user(conn, admin), ~p"/sprzedazowe/#{invoice.id}/edytuj")

    assert has_element?(view, "input[name='form[sales_invoice_items][0][discount]'][value='10']")

    # The switch-off event still carries the discount input that is about to disappear.
    view
    |> form("#invoice-form")
    |> render_change(%{
      "_target" => ["form", "line_discounts"],
      "form" => %{
        "line_discounts" => "false",
        "sales_invoice_items" => %{"0" => %{"discount" => "10"}}
      }
    })

    refute has_element?(
             view,
             "input[name='form[sales_invoice_items][0][discount]'][type='number']"
           )

    # Switching back on starts from an empty discount, not the saved one.
    view |> form("#invoice-form") |> render_change(%{"form" => %{"line_discounts" => "true"}})

    assert has_element?(
             view,
             "input[name='form[sales_invoice_items][0][discount]'][type='number']"
           )

    refute has_element?(view, "input[name='form[sales_invoice_items][0][discount]'][value='10']")

    view |> form("#invoice-form") |> render_change(%{"form" => %{"line_discounts" => "false"}})
    view |> form("#invoice-form") |> render_submit()
    view |> element("#invoice-review button[phx-click='save_as_draft']") |> render_click()

    saved = SalesInvoice.get!(invoice.id, scope: scope, load: [sales_invoice_items: [:net_value]])
    assert [%{discount: nil, net_value: net_value}] = saved.sales_invoice_items
    assert Decimal.equal?(net_value, Decimal.new("100"))
  end

  test "issuing without KSeF is unavailable, while saving the draft still works", %{conn: conn} do
    admin = admin_fixture()
    invoice = draft_fixture!(admin)
    {:ok, view, _html} = live(log_in_user(conn, admin), ~p"/sprzedazowe/#{invoice.id}/edytuj")

    view |> form("#invoice-form") |> render_submit()

    assert has_element?(view, "#confirm-invoice-button[disabled]")
    assert has_element?(view, "#ksef-required-notice")
    assert has_element?(view, "#invoice-review button[phx-click='save_as_draft']")
  end

  defp foreign_draft_fixture!(admin) do
    InvoicingFixtures.seed_sales_invoice!(
      %{
        invoice_number: nil,
        issue_date: Date.utc_today(),
        sale_date: Date.utc_today(),
        due_date: Date.add(Date.utc_today(), 14),
        payment_method: :transfer,
        seller_account_number: "PL61109010140000071219812874",
        invoice_type: :foreign,
        currency: "EUR",
        seller_nip: "6161525811",
        seller_display_name: "Bytecraft",
        seller_address: "Address",
        buyer_type: :company,
        buyer_id: "1111111111",
        buyer_full_name: "Buyer Company",
        buyer_display_name: "Buyer",
        buyer_address: "Buyer address",
        buyer_country: "PL",
        sales_invoice_items: [
          %{
            index: 0,
            name: "Line",
            quantity: Decimal.new("2"),
            unit: "szt",
            unit_price: Decimal.new("10"),
            vat_rate: "np I"
          }
        ]
      },
      tenant: admin.member.organization_id,
      actor: admin
    )
  end

  defp draft_fixture!(admin) do
    admin.member.organization_id
    |> Core.get_organization!(actor: admin, tenant: admin.member.organization_id)
    |> Ash.Seed.update!(%{address: "Seller address"})

    Ash.Seed.seed!(SalesInvoice, %{
      organization_id: admin.member.organization_id,
      issue_date: Date.utc_today(),
      sale_date: Date.utc_today(),
      due_date: Date.add(Date.utc_today(), 7),
      payment_method: :cash,
      currency: "PLN",
      buyer_type: :company,
      buyer_country: "PL",
      buyer_id: "1111111111",
      buyer_full_name: "Buyer Company",
      buyer_address: "Buyer address",
      sales_invoice_items: [
        %{
          organization_id: admin.member.organization_id,
          index: 0,
          name: "Consulting",
          quantity: Decimal.new(1),
          unit: "szt",
          unit_price: Decimal.new(100),
          vat_rate: "23"
        }
      ]
    })
  end

  test "payment step selects the invoice-currency account for a formatted legacy IBAN", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = %{tenant: admin.member.organization_id, actor: admin}
    iban = "DE02120300000000202020202020"

    {:ok, pln_account} =
      Finances.create_manual_bank_account(
        %{iban: iban, name: "Rachunek PLN", currency: "PLN"},
        scope: scope
      )

    {:ok, eur_account} =
      Finances.create_manual_bank_account(
        %{iban: iban, name: "Rachunek EUR", currency: "EUR"},
        scope: scope
      )

    # Not the default, so only its number can select it.
    Finances.clear_bank_account_default!(eur_account, scope: scope)

    {:ok, invoice} =
      InvoicingFixtures.seed_sales_invoice(
        %{
          invoice_number: nil,
          issue_date: Date.utc_today(),
          sale_date: Date.utc_today(),
          due_date: Date.add(Date.utc_today(), 14),
          payment_method: :transfer,
          invoice_type: :foreign,
          currency: "EUR",
          seller_account_number: "de02 1203 0000 0000 2020 2020 2020",
          seller_nip: "6161525811",
          seller_display_name: "Bytecraft",
          seller_address: "Address",
          buyer_type: :company,
          buyer_id: "1111111111",
          buyer_full_name: "Buyer Company",
          buyer_display_name: "Buyer",
          buyer_address: "Buyer address",
          buyer_country: "PL",
          sales_invoice_items: [
            %{
              index: 0,
              name: "Line",
              quantity: Decimal.new("2"),
              unit: "szt",
              unit_price: Decimal.new("10"),
              vat_rate: "np I"
            }
          ]
        },
        tenant: admin.member.organization_id,
        actor: admin
      )

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")
    assert has_element?(view, "#bank-account-option-#{pln_account.id}", "PLN")
    assert has_element?(view, "#bank-account-option-#{eur_account.id}", "EUR")
    assert has_element?(view, "#bank-account-option-#{pln_account.id} button", "Wybierz")
    assert has_element?(view, "#bank-account-option-#{eur_account.id} button", "Odznacz")
  end

  test "editing foreign invoice does not crash preview money rendering", %{conn: conn} do
    admin = admin_fixture()

    invoice = foreign_draft_fixture!(admin)

    conn = log_in_user(conn, admin)

    assert {:ok, _view, html} = live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")
    assert html =~ "Edytuj fakturę"
  end

  test "editing a KSeF invoice renders the correction preview amount", %{conn: conn} do
    admin = admin_fixture()

    {:ok, invoice} =
      InvoicingFixtures.seed_sales_invoice(
        %{
          invoice_number: "FV/TEST/KSEF",
          issue_date: Date.utc_today(),
          sale_date: Date.utc_today(),
          due_date: Date.add(Date.utc_today(), 14),
          payment_method: :transfer,
          seller_account_number: "PL61109010140000071219812874",
          invoice_type: :foreign,
          currency: "EUR",
          seller_nip: "6161525811",
          seller_display_name: "Bytecraft",
          seller_address: "Address",
          buyer_type: :company,
          buyer_id: "1111111111",
          buyer_full_name: "Buyer Company",
          buyer_display_name: "Buyer",
          buyer_address: "Buyer address",
          buyer_country: "PL",
          sales_invoice_items: [
            %{
              index: 0,
              name: "Line",
              quantity: Decimal.new("2"),
              unit: "szt",
              unit_price: Decimal.new("10"),
              vat_rate: "np I"
            }
          ]
        },
        tenant: admin.member.organization_id,
        actor: admin
      )

    Ash.Seed.update!(invoice, %{
      ksef_number: "KSEF-TEST",
      ksef_invoice_checksum: "test-checksum"
    })

    conn = log_in_user(conn, admin)

    assert {:ok, _view, html} = live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")
    assert html =~ "Faktura korygująca"
  end

  test "a correction keeps an imported invoice's described payment method", %{conn: conn} do
    admin = admin_fixture()
    InvoicingFixtures.accept_ksef_submissions!(admin.member.organization_id)

    {:ok, invoice} =
      InvoicingFixtures.seed_sales_invoice(
        %{
          invoice_number: "FV/TEST/OTHER",
          currency: "PLN",
          issue_date: Date.utc_today(),
          sale_date: Date.utc_today(),
          due_date: Date.add(Date.utc_today(), 14),
          payment_method: nil,
          payment_description: "Przekaz pocztowy",
          split_payment: true,
          seller_nip: "6161525811",
          seller_display_name: "Acme",
          seller_address: "Address",
          buyer_type: :company,
          buyer_id: "1111111111",
          buyer_full_name: "Buyer Company",
          buyer_display_name: "Buyer",
          buyer_address: "Buyer address",
          buyer_country: "PL",
          sales_invoice_items: [
            %{
              index: 0,
              name: "Line",
              quantity: Decimal.new("1"),
              unit: "szt",
              unit_price: Decimal.new("10"),
              vat_rate: "23"
            }
          ]
        },
        tenant: admin.member.organization_id,
        actor: admin
      )

    Ash.Seed.update!(invoice, %{ksef_number: "KSEF-TEST", ksef_invoice_checksum: "test-checksum"})

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")

    assert has_element?(
             view,
             "select[name='form[payment_method]'] option:first-child[value='']",
             "Przekaz pocztowy"
           )

    view |> form("#invoice-form", form: %{payment_method: "transfer"}) |> render_change()

    view
    |> form("#invoice-form",
      form: %{payment_method: "", due_date: Date.to_iso8601(Date.add(Date.utc_today(), 30))}
    )
    |> render_submit()

    [correction] =
      SalesInvoice.get!(invoice.id,
        load: [:corrections],
        scope: %{tenant: admin.member.organization_id, actor: admin}
      ).corrections

    assert correction.payment_method == nil
    assert correction.payment_description == "Przekaz pocztowy"
    assert correction.split_payment
  end

  test "a correction states its settlement period and keeps the receipt-invoice marker", %{
    conn: conn
  } do
    admin = admin_fixture()
    InvoicingFixtures.accept_ksef_submissions!(admin.member.organization_id)

    {:ok, invoice} =
      InvoicingFixtures.seed_sales_invoice(
        %{
          invoice_number: "FV/TEST/MARKERS",
          currency: "PLN",
          issue_date: Date.utc_today(),
          sale_date: Date.utc_today(),
          due_date: Date.add(Date.utc_today(), 14),
          payment_method: :transfer,
          seller_account_number: "PL61109010140000071219812874",
          seller_nip: "6161525811",
          seller_display_name: "Acme",
          seller_address: "Address",
          buyer_type: :company,
          buyer_id: "1111111111",
          buyer_full_name: "Buyer Company",
          buyer_display_name: "Buyer",
          buyer_address: "Buyer address",
          buyer_country: "PL",
          receipt_invoice: true,
          sales_invoice_items: [
            %{
              index: 0,
              name: "Line",
              quantity: Decimal.new("1"),
              unit: "szt",
              unit_price: Decimal.new("10"),
              vat_rate: "23"
            }
          ]
        },
        tenant: admin.member.organization_id,
        actor: admin
      )

    Ash.Seed.update!(invoice, %{ksef_number: "KSEF-TEST", ksef_invoice_checksum: "test-checksum"})

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")

    # Both markers start as the corrected invoice has them.
    assert has_element?(view, "input[name='form[receipt_invoice]'][checked]")
    refute has_element?(view, "input[name='form[related_parties]'][checked]")

    params = %{correction_effect: "issue_date", related_parties: "true"}

    view |> form("#invoice-form", form: params) |> render_change()
    assert has_element?(view, "input[name='form[related_parties]'][checked]")

    view |> form("#invoice-form", form: params) |> render_submit()

    [correction] =
      SalesInvoice.get!(invoice.id,
        load: [:corrections],
        scope: %{tenant: admin.member.organization_id, actor: admin}
      ).corrections

    assert correction.correction_effect == :issue_date
    assert correction.related_parties
    assert correction.receipt_invoice
  end

  test "payment suggestions set due date from invoice issue date in edit", %{conn: conn} do
    admin = admin_fixture()

    {:ok, invoice} =
      InvoicingFixtures.seed_sales_invoice(
        %{
          invoice_number: nil,
          issue_date: ~D[2026-01-10],
          sale_date: ~D[2026-01-10],
          due_date: ~D[2026-01-24],
          payment_method: :transfer,
          seller_account_number: "PL61109010140000071219812874",
          invoice_type: :foreign,
          currency: "EUR",
          seller_nip: "6161525811",
          seller_display_name: "Bytecraft",
          seller_address: "Address",
          buyer_type: :company,
          buyer_id: "1111111111",
          buyer_full_name: "Buyer Company",
          buyer_display_name: "Buyer",
          buyer_address: "Buyer address",
          buyer_country: "PL",
          sales_invoice_items: [
            %{
              index: 0,
              name: "Line",
              quantity: Decimal.new("2"),
              unit: "szt",
              unit_price: Decimal.new("10"),
              vat_rate: "np I"
            }
          ]
        },
        tenant: admin.member.organization_id,
        actor: admin
      )

    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")

    view
    |> element("button[phx-click='suggest_payment_date'][phx-value-field='due_date'][phx-value-suggestion='days_7']")
    |> render_click()

    # A draft is issued today, so payment suggestions count from today.
    assert render(view) =~ ~s(value="#{Date.add(Firmowid.LocalDate.today(), 7)}")
  end

  test "correction form edits precise prices and rejects discounts above the edited line value",
       %{
         conn: conn
       } do
    admin = admin_fixture()
    invoice = foreign_draft_fixture!(admin)
    [item] = invoice.sales_invoice_items

    Ash.Seed.update!(item, %{
      quantity: Decimal.new("1"),
      unit_price: Decimal.new("100"),
      discount: Decimal.new("10"),
      vat_rate: "23"
    })

    Ash.Seed.seed!(SalesInvoiceItem, %{
      organization_id: admin.member.organization_id,
      sales_invoice_id: invoice.id,
      index: 1,
      name: "Precise line",
      quantity: Decimal.new("1"),
      unit: "szt.",
      unit_price: Decimal.new("0.3333"),
      vat_rate: "23",
      currency_rate: Decimal.new("4.0")
    })

    Ash.Seed.update!(invoice, %{
      invoice_number: "FV/TEST/DISCOUNT",
      ksef_number: "KSEF-TEST",
      ksef_invoice_checksum: "test-checksum"
    })

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")

    assert has_element?(
             view,
             "input[name='form[sales_invoice_items][0][discount]'][type='number'][step='any']"
           )

    assert has_element?(
             view,
             "input[name='form[sales_invoice_items][1][unit_price]'][value='0.3333'][step='any']"
           )

    html =
      view
      |> form("#invoice-form", %{
        "form" => %{
          "sales_invoice_items" => %{
            "0" => %{
              "index" => "0",
              "name" => "Line",
              "quantity" => "0",
              "unit" => "szt.",
              "unit_price" => "100",
              "discount" => "10",
              "vat_rate" => "23"
            },
            "1" => %{
              "index" => "1",
              "name" => "Precise line",
              "quantity" => "1",
              "unit" => "szt.",
              "unit_price" => "0.3333",
              "vat_rate" => "23"
            }
          }
        }
      })
      |> render_submit()

    assert html =~ "Rabat musi mieścić się między zerem a wartością pozycji przed rabatem."
  end

  test "a correction's summary keeps the amounts its unchanged lines are issued with", %{
    conn: conn
  } do
    admin = admin_fixture()
    invoice = draft_fixture!(admin)
    [item] = invoice.sales_invoice_items

    # Each line states the net of 0.333 its invoice was issued with, so the three add up to 1.23
    # gross, while three nets rounded to 0.33 would give 1.22.
    line = %{
      quantity: Decimal.new(1),
      unit_price: Decimal.new("0.333"),
      vat_rate: "23",
      stated_net_value: Decimal.new("0.333"),
      stated_vat_value: Decimal.new("0.07659"),
      stated_gross_value: Decimal.new("0.40959")
    }

    Ash.Seed.update!(item, line)

    for index <- [1, 2] do
      Ash.Seed.seed!(
        SalesInvoiceItem,
        Map.merge(line, %{
          organization_id: admin.member.organization_id,
          sales_invoice_id: invoice.id,
          index: index,
          name: "Consulting",
          unit: "szt"
        })
      )
    end

    Ash.Seed.update!(invoice, %{
      invoice_number: "FV/TEST/STATED",
      ksef_number: "KSEF-TEST",
      ksef_invoice_checksum: "test-checksum"
    })

    conn = log_in_user(conn, admin)
    {:ok, view, html} = live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")

    assert html =~ "1,23"
    refute html =~ "1,22"

    assert view |> form("#invoice-form") |> render_change() =~ "1,23"
  end

  test "a correction keeps a line's own VAT rate when the buyer's context fixes another", %{
    conn: conn
  } do
    admin = admin_fixture()
    invoice = foreign_draft_fixture!(admin)
    [item] = invoice.sales_invoice_items

    Ash.Seed.update!(item, %{
      quantity: Decimal.new("1"),
      unit_price: Decimal.new("450"),
      vat_rate: "23"
    })

    # A German company with a VAT-EU id takes np II, while the line was invoiced at 23%.
    Ash.Seed.update!(invoice, %{
      buyer_country: "DE",
      buyer_id: "DE123456789",
      buyer_address: "Hafenstrasse 12, 20359 Hamburg",
      invoice_number: "KZ/DE/TEST/2026",
      ksef_number: "KSEF-TEST",
      ksef_invoice_checksum: "test-checksum"
    })

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")

    vat_select = "select[name='form[sales_invoice_items][0][vat_rate]']"
    assert has_element?(view, vat_select <> " option[value='23'][selected]")

    # Validating the form after another change, as a browser does, keeps the saved rate.
    view
    |> form("#invoice-form", form: %{correction_reason: "Poprawa adresu nabywcy"})
    |> render_change()

    assert has_element?(view, vat_select <> " option[value='23'][selected]")
    assert has_element?(view, "#items_list", "553,50")
  end

  test "a correction of a reverse-charge invoice issued with oo abroad keeps it until the user changes it",
       %{
         conn: conn
       } do
    admin = admin_fixture()
    invoice = foreign_draft_fixture!(admin)
    [item] = invoice.sales_invoice_items
    Ash.Seed.update!(item, %{vat_rate: "oo"})

    Ash.Seed.update!(invoice, %{
      buyer_country: "DE",
      buyer_id: "123456789",
      buyer_address: "Hafenstrasse 12, 20359 Hamburg",
      is_reverse_charge: true,
      invoice_number: "KZ/DE/TEST/2026",
      ksef_number: "KSEF-TEST",
      ksef_invoice_checksum: "test-checksum"
    })

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")
    vat_select = "select[name='form[sales_invoice_items][0][vat_rate]']"

    view
    |> form("#invoice-form", form: %{correction_reason: "Poprawa adresu nabywcy"})
    |> render_change()

    assert has_element?(view, vat_select <> " option[value='oo'][selected]")

    view
    |> form("#invoice-form", form: %{sales_invoice_items: %{"0" => %{vat_rate: "np II"}}})
    |> render_change()

    assert has_element?(view, vat_select <> " option[value='np II'][selected]")
    assert has_element?(view, vat_select <> " option[value='oo']")

    # Without reverse charge nothing is issued with `oo`, so the form does not offer it.
    view |> form("#invoice-form", form: %{is_reverse_charge: false}) |> render_change()
    refute has_element?(view, vat_select <> " option[value='oo']")
  end

  test "a correction of an invoice issued with VAT shows its rates to a seller who no longer charges it",
       %{
         conn: conn
       } do
    admin = admin_fixture()
    invoice = draft_fixture!(admin)

    Ash.Seed.update!(invoice, %{
      invoice_number: "FV/TEST/NO-VAT-ORG",
      ksef_number: "KSEF-TEST",
      ksef_invoice_checksum: "test-checksum"
    })

    # The seller charged VAT when the invoice was issued; today the organization is exempt.
    Ash.Seed.update!(
      Core.get_organization!(admin.member.organization_id,
        scope: %{tenant: admin.member.organization_id, actor: admin}
      ),
      %{is_vat_payer: false, vat_exemption_type: :art_113}
    )

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")

    vat_select = "select[name='form[sales_invoice_items][0][vat_rate]']"
    assert has_element?(view, vat_select <> " option[value='23'][selected]")

    view
    |> form("#invoice-form", form: %{correction_reason: "Poprawa adresu nabywcy"})
    |> render_change()

    assert has_element?(view, vat_select <> " option[value='23'][selected]")
    assert has_element?(view, "#items_list", "123,00")
  end

  test "a correction whose lines all became zw still shows the VAT column after a reload", %{
    conn: conn
  } do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    original = draft_fixture!(admin)

    Ash.Seed.update!(original, %{
      invoice_number: "FV/TEST/TAXED",
      ksef_number: "KSEF-TEST",
      ksef_invoice_checksum: "test-checksum"
    })

    # The seller charged VAT when it issued the invoice; today the organization is exempt.
    Ash.Seed.update!(
      Core.get_organization!(organization_id, scope: %{tenant: organization_id, actor: admin}),
      %{is_vat_payer: false, vat_exemption_type: :art_113}
    )

    correction =
      Ash.Seed.seed!(SalesInvoice, %{
        organization_id: organization_id,
        invoice_number: "KZ/TEST/ZW",
        issue_date: Date.utc_today(),
        sale_date: original.sale_date,
        due_date: original.due_date,
        payment_method: :cash,
        currency: "PLN",
        buyer_type: :company,
        buyer_country: "PL",
        buyer_id: "1111111111",
        buyer_full_name: "Buyer Company",
        buyer_address: "Buyer address",
        ksef_number: "KSEF-TEST-KOR",
        ksef_invoice_checksum: "test-checksum-kor",
        ksef_invoice_kind: :kor,
        corrected_invoice_id: original.id,
        correction_reason: "Poprawa stawki",
        sales_invoice_items: [
          %{
            organization_id: organization_id,
            index: 0,
            name: "Consulting",
            quantity: Decimal.new(1),
            unit: "szt",
            unit_price: Decimal.new(100),
            vat_rate: "zw"
          }
        ]
      })

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{correction.id}/edytuj")

    vat_select = "select[name='form[sales_invoice_items][0][vat_rate]']"
    assert has_element?(view, vat_select <> " option[value='zw'][selected]")
  end

  test "a company's invoice from before KSeF is corrected in KSeF, unless it already was corrected",
       %{
         conn: conn
       } do
    admin = admin_fixture()
    invoice = foreign_draft_fixture!(admin)
    conn = log_in_user(conn, admin)

    assert {:ok, _view, html} = live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")
    assert html =~ "Edycja faktury"

    Ash.Seed.update!(invoice, %{invoice_number: "FV/TEST/3"})
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")
    assert has_element?(view, "#submit-invoice-button", "Wystaw korektę")
    refute has_element?(view, "#issue-outside-ksef-button")

    Ash.Seed.update!(invoice, %{
      ksef_invoice_kind: :kor,
      corrected_invoice_id: foreign_draft_fixture!(admin).id
    })

    show_path = "/sprzedazowe/#{invoice.id}"

    assert {:error, {:live_redirect, %{to: ^show_path, flash: %{"error" => message}}}} =
             live(conn, ~p"/sprzedazowe/#{invoice.id}/edytuj")

    assert message =~ "była już korygowana"
  end
end
