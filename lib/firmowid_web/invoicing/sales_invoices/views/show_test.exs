# credo:disable-for-this-file ExDNA.Credo
defmodule FirmowidWeb.Invoicing.SalesInvoices.Views.ShowTest do
  @moduledoc false
  use FirmowidWeb.ConnCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceCorrectionShare
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.Invoicing.Services.SalesInvoiceSharing
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.KsefTestHelpers
  alias Firmowid.Ksef.OfflineCertificate
  alias Firmowid.Ksef.Workers.SubmissionWorker
  alias Firmowid.Repo
  alias Firmowid.Scope
  alias Firmowid.Test.Support.InvoicingCopyAssertions
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  test "draft metadata displays status instead of an empty invoice number", %{conn: conn} do
    admin = admin_fixture()
    invoice = admin |> sales_invoice_fixture!() |> Ash.Seed.update!(%{invoice_number: nil})
    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")

    assert has_element?(view, "label[for='invoice-status']", "Status faktury")
    assert has_element?(view, "#invoice-status", "Szkic")
    refute has_element?(view, "#inv-id")
  end

  test "downloads the e-invoice of an invoice for an EU company, or says why it has none", %{
    conn: conn
  } do
    admin = admin_fixture()
    invoice = KsefTestHelpers.build_reverse_charge_invoice(org_id: admin.member.organization_id)
    conn = log_in_user(conn, admin)
    form = "#invoice-download-modal-sales-download-#{invoice.id}-form"
    button = "#download-btn-sales-download-#{invoice.id}"

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")
    view |> form(form) |> render_change(%{download: %{file: "xml"}})

    path = ~p"/sprzedazowe/#{invoice.id}/e-faktura"
    assert has_element?(view, "#{button}[data-download-url='#{path}']:not([disabled])")

    response = get(conn, path)
    assert response(response, 200) =~ "<cbc:ID>#{invoice.invoice_number}</cbc:ID>"
    assert response_content_type(response, :xml)

    assert build_conn() |> log_in_user(admin_fixture()) |> get(path) |> response(404)

    [item] = invoice.sales_invoice_items
    Ash.Seed.update!(item, %{vat_rate: "23"})

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")
    view |> form(form) |> render_change(%{download: %{file: "xml"}})
    assert has_element?(view, "#{button}[disabled]")
    assert conn |> get(path) |> response(422)

    Ash.Seed.update!(invoice, %{buyer_country: "US"})
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")
    refute has_element?(view, "#{form} input[type=radio]")
  end

  test "an offline invoice for an EU company opens and has its e-invoice without a readable certificate",
       %{
         conn: conn
       } do
    admin = admin_fixture()
    organization_id = admin.member.organization_id

    invoice =
      [org_id: organization_id]
      |> KsefTestHelpers.build_reverse_charge_invoice()
      |> Ash.Seed.update!(%{ksef_offline_xml: "<Faktura/>"})

    credential =
      Ash.Seed.seed!(Credential, %{
        organization_id: organization_id,
        status: :working,
        auth_type: :token,
        credentials: "token"
      })

    Ash.Seed.seed!(OfflineCertificate, %{
      organization_id: organization_id,
      credential_id: credential.id,
      certificate: "{}",
      expires_on: ~D[2099-01-01]
    })

    conn = log_in_user(conn, admin)

    assert {:ok, _view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")

    assert conn |> get(~p"/sprzedazowe/#{invoice.id}/e-faktura") |> response(200) =~
             "/invoice/1234567890/"
  end

  test "opens a correction of an invoice issued outside KSeF on its own", %{conn: conn} do
    admin = admin_fixture()
    invoice = sales_invoice_fixture!(admin)

    correction =
      seed_correction!(admin, invoice, %{
        invoice_number: "KZ/POZA-KSEF/#{System.unique_integer([:positive])}",
        corrected_invoice_id: nil,
        corrected_invoice_number: "FV/POZA-KSEF/1",
        corrected_invoice_date: ~D[2026-01-05],
        sales_invoice_items: [
          %{
            name: "Korekta",
            quantity: Decimal.new("1"),
            unit: "szt",
            unit_price: Decimal.new("-20")
          }
        ]
      })

    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{correction.id}")

    assert has_element?(view, "#invoice-show")
    assert render(view) =~ correction.invoice_number
  end

  test "opens a correction of several invoices issued outside KSeF on its own", %{conn: conn} do
    admin = admin_fixture()
    invoice = sales_invoice_fixture!(admin)

    correction =
      seed_correction!(admin, invoice, %{
        invoice_number: "KZ/POZA-KSEF/#{System.unique_integer([:positive])}",
        corrected_invoice_id: nil,
        sales_invoice_items: [
          %{
            name: "Korekta",
            quantity: Decimal.new("1"),
            unit: "szt",
            unit_price: Decimal.new("-20")
          }
        ]
      })

    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{correction.id}")

    assert has_element?(view, "#invoice-show")
  end

  test "shows a negative standalone correction as a refund, not an overdue receivable", %{
    conn: conn
  } do
    admin = admin_fixture()
    invoice = sales_invoice_fixture!(admin)

    correction =
      seed_correction!(admin, invoice, %{
        invoice_number: "KZ/POZA-KSEF/#{System.unique_integer([:positive])}",
        corrected_invoice_id: nil,
        corrected_invoice_number: "FV/POZA-KSEF/1",
        corrected_invoice_date: ~D[2026-01-05],
        sales_invoice_items: [
          %{
            name: "Korekta",
            quantity: Decimal.new("1"),
            unit: "szt",
            unit_price: Decimal.new("-20")
          }
        ]
      })

    conn = log_in_user(conn, admin)

    {:ok, view, html} = live(conn, ~p"/sprzedazowe/#{correction.id}")
    assert has_element?(view, "#invoice-status-badge", "Korekta")
    assert html =~ "Razem do zwrotu"
    refute html =~ "Po terminie"
    refute has_element?(view, "#due-date")
    refute has_element?(view, "#invoice-payment")
    refute has_element?(view, "#bank-transfer-modal")
  end

  test "a client pays with the KSeF number until the invoice is corrected", %{conn: conn} do
    admin = admin_fixture()

    invoice =
      admin
      |> sales_invoice_fixture!()
      |> Ash.Seed.update!(%{ksef_number: "1234567890-20260101-0123456789AB-CD"})

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")

    assert has_element?(
             view,
             "#transfer-title",
             "1234567890-20260101-0123456789AB-CD, #{invoice.invoice_number}"
           )

    assert has_element?(view, "#transfer-title-note")

    # The Ministry of Finance does not say which number pays a corrected invoice.
    seed_correction!(admin, invoice, %{
      invoice_number: "KOR/1",
      ksef_number: "1234567890-20260102-0123456789AB-CD"
    })

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")

    assert view |> element("#transfer-title") |> render() =~ ~r/>\s*#{invoice.invoice_number}\s*</
    refute has_element?(view, "#transfer-title-note")
  end

  test "the documents of a corrected invoice unfold on the list, and each opens on its own", %{
    conn: conn
  } do
    admin = admin_fixture()
    invoice = sales_invoice_fixture!(admin)

    [first, second] =
      for {number, price} <- [{"KOR/1", "80"}, {"KOR/2", "90"}] do
        seed_correction!(admin, invoice, %{
          invoice_number: number,
          sales_invoice_items: [
            %{
              name: "Line",
              quantity: Decimal.new("1"),
              unit: "szt",
              unit_price: Decimal.new(price)
            }
          ]
        })
      end

    conn = log_in_user(conn, admin)
    {:ok, list, _html} = live(conn, ~p"/fakturowanie?filtr=faktury")
    render_async(list)

    refute has_element?(list, "[id='#{invoice.id}-document-#{invoice.id}']")
    list |> element("[id='#{invoice.id}-toggle']", "2 korekty") |> render_click()

    # Each document states what it adds: 100, then 80 instead of 100, then 90 instead of 80.
    assert has_element?(list, "[id='#{invoice.id}-document-#{invoice.id}']", "123,00")
    assert has_element?(list, "[id='#{invoice.id}-document-#{first.id}']", "-24,60")
    assert has_element?(list, "[id='#{invoice.id}-document-#{second.id}']", "+12,30")

    {:ok, page, _html} =
      list
      |> element("[id='#{invoice.id}-document-#{first.id}'] a")
      |> render_click()
      |> follow_redirect(conn)

    assert has_element?(page, "#invoice-details", "Korekta KOR/1")
    assert has_element?(page, "#invoice-details a[href*='#{first.id}']")
    refute has_element?(page, "#invoice-details a[href*='#{second.id}']")

    {:ok, page, _html} = live(conn, Navigation.invoice_document_path(invoice, invoice.id))

    assert has_element?(page, "#invoice-details", "Faktura #{invoice.invoice_number}")
    refute has_element?(page, "#invoice-details a[href*='#{first.id}']")

    # The correction's own address leads to the same place.
    assert {:error, {:redirect, %{to: to}}} = live(conn, ~p"/sprzedazowe/#{second.id}")
    assert to == Navigation.invoice_document_path(invoice, second.id)
  end

  test "a collective correction unfolds under each invoice with its share, and opens on its own page",
       %{
         conn: conn
       } do
    admin = admin_fixture()
    [shared, corrected, plain] = for _index <- 1..3, do: sales_invoice_fixture!(admin)

    earlier =
      seed_correction!(admin, corrected, %{
        invoice_number: "KOR/1",
        locked_at: ~U[2026-01-11 12:00:00Z]
      })

    collective =
      seed_correction!(admin, corrected, %{
        invoice_number: "KOR/2",
        corrected_invoice_id: nil,
        locked_at: ~U[2026-01-12 12:00:00Z],
        sales_invoice_items: [
          %{name: "Line", quantity: Decimal.new("1"), unit: "szt", unit_price: Decimal.new("-25")}
        ]
      })

    later =
      seed_correction!(admin, corrected, %{
        invoice_number: "KOR/3",
        locked_at: ~U[2026-01-13 12:00:00Z]
      })

    for {invoice, net, vat, gross} <- [
          {shared, "-10", "-2.30", "-12.30"},
          {corrected, "-15", "-3.45", "-18.45"}
        ] do
      Ash.Seed.seed!(SalesInvoiceCorrectionShare, %{
        correction_id: collective.id,
        sales_invoice_id: invoice.id,
        net: Decimal.new(net),
        vat: Decimal.new(vat),
        gross: Decimal.new(gross),
        organization_id: invoice.organization_id
      })
    end

    conn = log_in_user(conn, admin)
    {:ok, list, _html} = live(conn, ~p"/fakturowanie?filtr=faktury")
    render_async(list)

    refute has_element?(list, "[id='#{plain.id}-toggle']")
    list |> element("[id='#{shared.id}-toggle']", "1 korekta") |> render_click()
    list |> element("[id='#{corrected.id}-toggle']", "3 korekty") |> render_click()

    assert has_element?(list, "[id='#{shared.id}-document-#{collective.id}']", "-12,30")
    assert has_element?(list, "[id='#{corrected.id}-document-#{collective.id}']", "-18,45")
    # It leaves the invoice's payment term as it is, so it states none.
    assert has_element?(list, "[id='#{corrected.id}-document-#{earlier.id}']", "2026-01-24")
    refute has_element?(list, "[id='#{corrected.id}-document-#{collective.id}']", "2026-01-24")

    # It stands among the invoice's own corrections by when KSeF stored it, the newest first.
    documents =
      list
      |> render()
      |> LazyHTML.from_document()
      |> LazyHTML.query("tr[id^='#{corrected.id}-document-']")
      |> LazyHTML.attribute("id")

    assert documents ==
             for(
               document <- [later, collective, earlier, corrected],
               do: "#{corrected.id}-document-#{document.id}"
             )

    {:ok, page, _html} =
      list
      |> element("[id='#{shared.id}-document-#{collective.id}'] a")
      |> render_click()
      |> follow_redirect(conn)

    # The page divides it among its invoices, which are what the buyer pays.
    assert has_element?(page, "#invoice-status-badge", "Korekta zbiorcza")
    assert has_element?(page, "#invoice-details", shared.invoice_number)
    assert has_element?(page, "#invoice-details", "-18,45")
    refute has_element?(page, "#invoice-payment")
    refute has_element?(page, "#share-link-modal")

    # Nor does the server take the actions the page leaves out.
    render_click(page, "create_share_link")
    render_click(page, "toggle-invoicing")

    assert %{share_token: nil, skip_invoicing: false} =
             Invoicing.get_sales_invoice!(collective.id, scope: scope_for(admin))

    page |> element("#invoice-details button") |> render_click()

    assert has_element?(
             page,
             "#invoice-details a[href*='#{collective.id}']",
             "Faktura korygująca"
           )
  end

  test "invoicing role sees an invoice without a share link it cannot create", %{conn: conn} do
    admin = admin_fixture()
    invoicing_user = user_in_org_fixture(admin.member.organization_id, %{role: :invoicing})
    invoice = sales_invoice_fixture!(admin)
    conn = log_in_user(conn, invoicing_user)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")

    refute has_element?(view, "#share-invoice-button")

    shared_invoice = SalesInvoice.generate_share_token!(invoice, scope: scope_for(admin))
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")

    view |> element("#share-invoice-button") |> render_click()

    assert_push_event(view, "copy-to-clipboard", %{text: url})
    assert url =~ shared_invoice.share_token
  end

  test "skips an invoice and restores it, but says why it cannot skip one whose correction holds a transfer",
       %{conn: conn} do
    admin = admin_fixture()
    invoice = sales_invoice_fixture!(admin)
    transfer = matching_transaction_fixture!(admin, invoice)
    {:ok, view, _html} = live(log_in_user(conn, admin), ~p"/sprzedazowe/#{invoice.id}")

    for skipped? <- [true, false] do
      view |> element("[phx-click='toggle-invoicing']") |> render_click()
      assert has_element?(view, "#invoice-payment[data-state='skipped']") == skipped?
    end

    correction =
      seed_correction!(admin, invoice, %{
        invoice_number: "KOR/#{System.unique_integer([:positive])}"
      })

    Ash.Seed.seed!(SalesInvoiceTransaction, %{
      sales_invoice_id: correction.id,
      transaction_id: transfer.id,
      organization_id: invoice.organization_id
    })

    html = view |> element("[phx-click='toggle-invoicing']") |> render_click()

    assert html =~ "Ta faktura jest już dopasowana do płatności."
    refute has_element?(view, "#invoice-payment[data-state='skipped']")
    refute Invoicing.get_sales_invoice!(invoice.id, scope: scope_for(admin)).skip_invoicing
  end

  test "sales invoicing role sees neither the matching nor a correction of an issued invoice", %{
    conn: conn
  } do
    admin = admin_fixture()
    user = user_in_org_fixture(admin.member.organization_id, %{role: :sales_invoicing})
    invoice = admin |> sales_invoice_fixture!() |> Ash.Seed.update!(%{skip_invoicing: true})
    conn = log_in_user(conn, user)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")

    # The role reads `skip_invoicing` as a forbidden field, which the skipped view would take for true.
    refute has_element?(view, "[phx-click='toggle-invoicing']")
    refute has_element?(view, "#edit-invoice-link")
    refute has_element?(view, "#delete-invoice-modal")

    assert {:error, {:live_redirect, %{to: to}}} =
             live(conn, Navigation.sales_invoice_edit_path(invoice))

    assert to == Navigation.sales_invoice_show_path(invoice)
  end

  test "shows the KSeF submission result while the invoice is open", %{conn: conn} do
    admin = admin_fixture()
    invoice = sales_invoice_fixture!(admin)
    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")

    send(view.pid, {:ksef_invoice_status, %{invoice_id: invoice.id, status: :submitted}})

    assert render(view) =~ "Faktura została wysłana do KSeF"
    assert has_element?(view, "#inv-id", invoice.invoice_number)
  end

  test "shows recommendation, links transaction, and allows unlinking", %{conn: conn} do
    admin = admin_fixture()
    invoice = sales_invoice_fixture!(admin)
    transaction = matching_transaction_fixture!(admin, invoice)
    conn = log_in_user(conn, admin)

    {:ok, view, html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")

    assert html =~ ~s(id="potential-transaction-)
    assert html =~ "Payment January"
    refute html =~ ~s(data-state="matched")

    connect_html =
      view
      |> element("button[phx-click='connect']")
      |> render_click()

    assert connect_html =~ ~s(data-state="matched")

    linked_invoice =
      Invoicing.get_sales_invoice!(invoice.id,
        load: [:transactions],
        scope: scope_for(admin)
      )

    assert Enum.map(linked_invoice.transactions, & &1.id) == [transaction.id]

    view
    |> element("#invoice-show button[phx-click='disconnect']")
    |> render_click()

    html_after_disconnect = render(view)

    assert html_after_disconnect =~ ~s(id="potential-transaction-)
    assert html_after_disconnect =~ "Payment January"
    refute html_after_disconnect =~ ~s(data-state="matched")

    unlinked_invoice =
      Invoicing.get_sales_invoice!(invoice.id,
        load: [:transactions],
        scope: scope_for(admin)
      )

    assert unlinked_invoice.transactions == []
  end

  test "shows flash when transaction connect fails", %{conn: conn} do
    admin = admin_fixture()
    invoice = sales_invoice_fixture!(admin)
    transaction = matching_transaction_fixture!(admin, invoice)
    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")

    failed_html =
      view
      |> element("button[phx-click='connect']")
      |> render_click(%{"transaction_id" => Ash.UUID.generate()})

    assert failed_html =~ "Nie udało się połączyć transakcji"

    reloaded_invoice =
      Invoicing.get_sales_invoice!(invoice.id,
        load: [:transactions],
        scope: scope_for(admin)
      )

    assert reloaded_invoice.transactions == []
    assert transaction.id
  end

  test "allows skipping invoice from details", %{conn: conn} do
    admin = admin_fixture()
    bank_account_fixture!(admin, %{gocardless_id: "account"})
    invoice = sales_invoice_fixture!(admin)
    conn = log_in_user(conn, admin)

    {:ok, view, html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")

    assert html =~ "Pomiń"

    skipped_html =
      view
      |> element("button", "Pomiń")
      |> render_click()

    assert skipped_html =~ ~s(data-state="skipped")
    assert has_element?(view, "#invoice-status-badge", "Pominięta")

    skipped_invoice =
      Invoicing.get_sales_invoice!(invoice.id, scope: scope_for(admin))

    assert skipped_invoice.skip_invoicing
  end

  test "a partly paid invoice shows what is left and gives a payment back", %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)

    invoice =
      admin |> sales_invoice_fixture!() |> Ash.load!([:effective_amount_due], scope: scope)

    due = invoice.effective_amount_due
    transfer = matching_transaction_fixture!(admin, invoice)

    transfer =
      Ash.Seed.update!(transfer, %{amount: Money.sub!(due, Money.new!(due.currency, 10))})

    Invoicing.connect_sales_invoice_transactions!(invoice, [transfer.id], scope: scope)

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")

    assert has_element?(view, "#invoice-status-badge", "Częściowo")
    assert has_element?(view, "#invoice-paid-share", ~r/zostało 10,00\s/u)

    {:ok, list, _html} = live(conn, ~p"/fakturowanie?filtr=faktury")
    render_async(list)
    assert has_element?(list, "#status-#{invoice.id}", ~r/Zostało 10\s/u)

    view |> element("#matched-transaction-#{transfer.id} button") |> render_click()

    refute has_element?(view, "#invoice-paid-share")

    assert Invoicing.get_sales_invoice!(invoice.id, load: [:transactions], scope: scope).transactions ==
             []
  end

  test "without a bank the invoice is marked as paid, and the mark can be undone", %{conn: conn} do
    admin = admin_fixture()
    # Typed in by hand, so no transfers come from it.
    bank_account_fixture!(admin)
    invoice = sales_invoice_fixture!(admin)
    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")
    refute has_element?(view, "#invoice-payment button", "Pomiń")

    view |> element("#invoice-payment button", "Oznacz jako opłaconą") |> render_click()
    assert has_element?(view, "#invoice-status-badge", "Opłacona poza bankiem")
    assert Invoicing.get_sales_invoice!(invoice.id, scope: scope_for(admin)).skip_invoicing

    {:ok, list, _html} = live(conn, ~p"/fakturowanie?filtr=faktury")
    render_async(list)
    assert has_element?(list, "##{invoice.id}-label", "Opłacona")

    view |> element("#invoice-unskip-button") |> render_click()
    refute has_element?(view, "#invoice-status-badge", "Opłacona poza bankiem")
    refute Invoicing.get_sales_invoice!(invoice.id, scope: scope_for(admin)).skip_invoicing
  end

  test "preserves transaction return context for back and edit navigation", %{conn: conn} do
    admin = admin_fixture()

    invoice =
      admin
      |> sales_invoice_fixture!()
      |> Ash.Seed.update!(%{ksef_number: "KSEF-ACCEPTED", ksef_invoice_checksum: "accepted-hash"})

    conn = log_in_user(conn, admin)

    origin_return_to =
      Navigation.return_to_path("/fakturowanie?miesiac=2026-01-15&filtr=faktury")

    transaction_return_to = Navigation.transaction_show_path("tx-123", origin_return_to)

    {:ok, _view, html} =
      live(conn, Navigation.sales_invoice_show_path(invoice, transaction_return_to))

    assert html =~ ~s(href="#{transaction_return_to}")

    assert html =~
             ~s(href="#{Navigation.sales_invoice_edit_path(invoice, transaction_return_to)}")
  end

  test "does not expose an active edit control while KSeF submission is in progress", %{
    conn: conn
  } do
    admin = admin_fixture()
    invoice = sales_invoice_fixture!(admin)

    {:ok, _job} =
      %{
        "action" => "submit",
        "organization_id" => admin.member.organization_id,
        "sales_invoice_id" => invoice.id
      }
      |> SubmissionWorker.new(scheduled_at: DateTime.shift(DateTime.utc_now(), hour: 1))
      |> Repo.insert(prefix: "oban")

    conn = log_in_user(conn, admin)

    {:ok, _view, html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")

    assert html =~ ~s(id="edit-invoice-button")
    assert html =~ ~s(disabled)
    refute html =~ ~s(id="edit-invoice-link")
    refute html =~ ~s(href="/sprzedazowe/#{invoice.id}/edytuj")
  end

  test "does not expose an active edit control for a locked invoice without a KSeF number", %{
    conn: conn
  } do
    admin = admin_fixture()
    invoice = sales_invoice_fixture!(admin)
    Ash.Seed.update!(invoice, %{locked_at: DateTime.utc_now()})

    conn = log_in_user(conn, admin)

    {:ok, _view, html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")

    assert html =~ ~s(id="edit-invoice-button")
    assert html =~ ~s(disabled)
    refute html =~ ~s(id="edit-invoice-link")
    refute html =~ ~s(href="/sprzedazowe/#{invoice.id}/edytuj")
  end

  test "copy link targets the effective snapshot and copied draft matches latest correction", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = scope_for(admin)

    {:ok, default_eur_account} =
      Finances.create_manual_bank_account(
        %{
          iban: "DE99120300000000909090909090",
          name: "EUR default",
          currency: "EUR",
          is_default: true
        },
        scope: scope
      )

    original_invoice = sales_invoice_fixture!(admin)

    correction =
      Ash.Seed.seed!(SalesInvoice, %{
        invoice_number: "KOR/#{System.unique_integer([:positive])}",
        issue_date: ~D[2026-01-12],
        sale_date: ~D[2026-01-12],
        due_date: ~D[2026-01-20],
        payment_method: :card,
        invoice_type: :foreign,
        currency: "EUR",
        seller_nip: original_invoice.seller_nip,
        seller_display_name: original_invoice.seller_display_name,
        seller_address: original_invoice.seller_address,
        seller_account_number: "DE00111111111111111111",
        buyer_type: :company,
        buyer_id: "DE987654321",
        buyer_full_name: "Corrected Buyer GmbH",
        buyer_display_name: "Corrected Buyer Display",
        buyer_address: "Corrected Buyer address",
        buyer_country: "DE",
        buyer_email: "corrected@example.com",
        buyer_phone: "+49 999 999 999",
        buyer_description: "Corrected description",
        invoice_note: "Corrected invoice note",
        internal_note: "Corrected internal note",
        corrected_invoice_id: original_invoice.id,
        organization_id: admin.member.organization_id,
        is_reverse_charge: false,
        ksef_invoice_kind: :kor,
        currency_rate_source: :nbp
      })

    Ash.Seed.seed!(SalesInvoiceItem, %{
      organization_id: admin.member.organization_id,
      sales_invoice_id: correction.id,
      index: 0,
      name: "Corrected line",
      quantity: Decimal.new("4"),
      unit: "szt.",
      unit_price: Decimal.new("50.00"),
      vat_rate: "23",
      currency_rate: Decimal.new("4.0")
    })

    correction = Ash.load!(correction, [:sales_invoice_items], scope: scope)

    conn = log_in_user(conn, admin)

    {:ok, _show_view, html} = live(conn, ~p"/sprzedazowe/#{original_invoice.id}")

    copy_path = Navigation.sales_invoice_creator_path(%{skopiuj: correction.id})
    assert html =~ ~s(href="#{copy_path}")

    {:ok, _copy_view, _copy_html} = live(conn, copy_path)

    copied_draft =
      scope
      |> then(&Invoicing.list_wizard_states!(scope: &1))
      |> List.first()
      |> Ash.load!([:items], scope: scope)

    assert InvoicingCopyAssertions.assert_preserved_fields!(correction, copied_draft)
    assert InvoicingCopyAssertions.assert_cleared_dates!(copied_draft)

    assert InvoicingCopyAssertions.assert_derived_seller_account!(
             copied_draft,
             default_eur_account.iban
           )

    assert InvoicingCopyAssertions.assert_line_items_match!(
             correction.sales_invoice_items,
             copied_draft.items
           )
  end

  describe "revoking the invoice link" do
    test "the old address and its PDF downloads answer like an unknown link", %{conn: conn} do
      admin = admin_fixture()
      invoice = shared_invoice_fixture!(admin)
      token = invoice.share_token

      correction =
        admin
        |> sales_invoice_fixture!()
        |> Ash.Seed.update!(%{ksef_invoice_kind: :kor, corrected_invoice_id: invoice.id})

      assert build_conn() |> get(~p"/faktura/#{token}") |> html_response(200)

      {:ok, view, _html} = live(log_in_user(conn, admin), ~p"/sprzedazowe/#{invoice.id}")
      view |> element("#revoke-share-link-confirm") |> render_click()

      refute has_element?(view, "#share-link-turn-off")
      assert has_element?(view, "#share-invoice-button", "Utwórz link")

      # The same page as for a link that never existed, so nothing tells a revoked link apart.
      unknown_link_page = build_conn() |> get(~p"/faktura/never-shared") |> html_response(404)

      for path <- [
            ~p"/faktura/#{token}",
            ~p"/faktura/#{token}/pdf",
            ~p"/faktura/#{token <> "." <> correction.id}/pdf"
          ] do
        assert build_conn() |> get(path) |> html_response(404) == unknown_link_page
      end
    end

    test "sharing the invoice again copies a new link that works", %{conn: conn} do
      admin = admin_fixture()
      invoice = shared_invoice_fixture!(admin)

      {:ok, view, _html} = live(log_in_user(conn, admin), ~p"/sprzedazowe/#{invoice.id}")
      view |> element("#revoke-share-link-confirm") |> render_click()
      view |> element("#share-invoice-button") |> render_click()

      assert_push_event(view, "copy-to-clipboard", %{text: url})
      refute url =~ invoice.share_token
      assert build_conn() |> get(URI.parse(url).path) |> html_response(200)
      assert has_element?(view, "#share-link-turn-off")
    end

    test "a member without invoicing write permission cannot revoke it", %{conn: conn} do
      admin = admin_fixture()
      reader = user_in_org_fixture(admin.member.organization_id, %{role: :invoicing})
      invoice = shared_invoice_fixture!(admin)

      {:ok, view, _html} = live(log_in_user(conn, reader), ~p"/sprzedazowe/#{invoice.id}")
      refute has_element?(view, "#share-link-turn-off")
      assert has_element?(view, "#share-link-url")

      assert {:error, %Ash.Error.Forbidden{}} =
               SalesInvoiceSharing.revoke_share_url_for_sales_invoice(invoice, scope_for(reader))

      assert build_conn() |> get(~p"/faktura/#{invoice.share_token}") |> html_response(200)
    end
  end

  describe "cancellation" do
    setup do
      original_ksef_config = Application.fetch_env!(:firmowid, :ksef)

      Application.put_env(
        :firmowid,
        :ksef,
        Keyword.merge(original_ksef_config,
          base_url: "https://ksef.example",
          request_options: [plug: {Req.Test, :ksef_api}]
        )
      )

      on_exit(fn ->
        Application.put_env(:firmowid, :ksef, original_ksef_config)
        Cachex.clear(:ksef)
      end)

      Req.Test.stub(:ksef_api, fn conn ->
        case {conn.method, conn.request_path} do
          {"POST", "/sessions/online"} ->
            Req.Test.json(Plug.Conn.put_status(conn, 201), %{"referenceNumber" => "SESSION-REF-1"})

          {"POST", "/sessions/online/SESSION-REF-1/invoices"} ->
            Req.Test.json(Plug.Conn.put_status(conn, 202), %{"referenceNumber" => "INVOICE-REF-1"})

          {"POST", "/sessions/online/SESSION-REF-1/close"} ->
            Plug.Conn.send_resp(conn, 204, "")

          {"GET", "/sessions/SESSION-REF-1/invoices/INVOICE-REF-1"} ->
            Req.Test.json(conn, %{
              "status" => %{"code" => 200},
              "ksefNumber" => "KSEF-CANCELLATION",
              "acquisitionDate" => "2026-01-10T12:00:00Z",
              "invoiceHash" => "cancellation-hash"
            })

          _ ->
            Plug.Conn.send_resp(
              conn,
              404,
              "unexpected request: #{conn.method} #{conn.request_path}"
            )
        end
      end)

      :ok
    end

    test "submits the cancellation correction and navigates to its summary", %{conn: conn} do
      admin = admin_fixture()
      seed_ksef_submission_state!(admin.member.organization_id)
      invoice = sales_invoice_fixture!(admin)

      Ash.Seed.update!(invoice, %{
        ksef_number: "KSEF-ORIGINAL",
        ksef_invoice_checksum: "original-hash",
        locked_at: DateTime.utc_now()
      })

      conn = log_in_user(conn, admin)
      {:ok, view, html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")
      assert html =~ "Anuluj fakturę"

      view
      |> form("#cancel-invoice-form", %{correction_reason: "Błędny nabywca"})
      |> render_submit()

      cancelled_invoice =
        Invoicing.get_sales_invoice!(invoice.id,
          load: [:corrections],
          scope: scope_for(admin)
        )

      correction = List.first(cancelled_invoice.corrections)
      assert correction.correction_reason == "Błędny nabywca"
      assert correction.ksef_number == "KSEF-CANCELLATION"
      assert correction.ksef_invoice_checksum == "cancellation-hash"
      assert_redirect(view, Navigation.sales_invoice_summary_path(correction))
    end

    test "cancels the invoice and opens a new one with a copy of it", %{conn: conn} do
      admin = admin_fixture()
      seed_ksef_submission_state!(admin.member.organization_id)
      invoice = sales_invoice_fixture!(admin)

      Ash.Seed.update!(invoice, %{
        ksef_number: "KSEF-ORIGINAL",
        ksef_invoice_checksum: "original-hash",
        locked_at: DateTime.utc_now()
      })

      {:ok, view, _html} = live(log_in_user(conn, admin), ~p"/sprzedazowe/#{invoice.id}")

      view
      |> element("#cancel-invoice-button")
      |> render_click()

      # Cancelling alone is the default choice; the other one is picked in the same modal.
      assert has_element?(view, "#cancel-invoice-form input[name=mode][value=cancel][checked]")

      view |> element("#cancel-mode-cancel_and_new") |> render_click()

      assert has_element?(
               view,
               "#cancel-invoice-form input[name=mode][value=cancel_and_new][checked]"
             )

      assert has_element?(
               view,
               "#cancel-invoice-form button[type=submit]",
               "Anuluj i wystaw nową"
             )

      view
      |> form("#cancel-invoice-form", %{correction_reason: "Błędny nabywca"})
      |> render_submit()

      cancelled_invoice =
        Invoicing.get_sales_invoice!(invoice.id, load: [:corrections], scope: scope_for(admin))

      assert [%{ksef_invoice_kind: :kor}] = cancelled_invoice.corrections
      assert_redirect(view, Navigation.sales_invoice_creator_path(%{skopiuj: invoice.id}))
    end
  end

  describe "a correction on its way to KSeF" do
    test "keeps the invoice from another correction until KSeF numbers it", %{conn: conn} do
      admin = admin_fixture()
      invoice = sales_invoice_fixture!(admin)

      Ash.Seed.update!(invoice, %{
        ksef_number: "KSEF-ORIGINAL",
        locked_at: ~U[2026-01-10 10:00:00Z]
      })

      correction =
        seed_correction!(admin, invoice, %{
          invoice_number: "FK/1",
          locked_at: ~U[2026-01-11 10:00:00Z]
        })

      # Another program's correction KSeF stored later does not lift the wait for the first one.
      seed_correction!(admin, invoice, %{
        invoice_number: "FK/2",
        ksef_number: "KSEF-OTHER-PROGRAM",
        locked_at: ~U[2026-01-11 10:05:00Z]
      })

      {:ok, view, _html} = live(log_in_user(conn, admin), ~p"/sprzedazowe/#{invoice.id}")
      assert has_element?(view, "#edit-invoice-button[disabled]")
      refute has_element?(view, "#edit-invoice-link")

      Ash.Seed.update!(correction, %{ksef_number: "KSEF-CORRECTION"})
      send(view.pid, {:ksef_invoice_status, %{invoice_id: correction.id, status: :submitted}})

      assert has_element?(view, "#edit-invoice-link")
    end
  end

  defp seed_correction!(admin, invoice, attrs) do
    invoice
    |> Map.take([
      :invoice_type,
      :currency,
      :payment_method,
      :seller_nip,
      :seller_display_name,
      :seller_address,
      :seller_account_number,
      :buyer_type,
      :buyer_id,
      :buyer_full_name,
      :buyer_display_name,
      :buyer_address,
      :buyer_country,
      :issue_date,
      :sale_date,
      :due_date
    ])
    |> Map.merge(%{
      ksef_invoice_kind: :kor,
      corrected_invoice_id: invoice.id,
      sales_invoice_items: [
        %{name: "Line", quantity: Decimal.new("1"), unit: "szt", unit_price: Decimal.new("80")}
      ]
    })
    |> Map.merge(attrs)
    |> InvoicingFixtures.seed_sales_invoice!(tenant: invoice.organization_id, actor: admin)
  end

  defp sales_invoice_fixture!(admin) do
    {:ok, invoice} =
      InvoicingFixtures.seed_sales_invoice(
        %{
          invoice_number: "FV/SHOW/#{System.unique_integer([:positive])}",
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
          buyer_full_name: "Acme Corp",
          buyer_display_name: "Acme Corp",
          buyer_address: "Buyer address",
          buyer_country: "PL",
          sales_invoice_items: [
            %{
              index: 0,
              name: "Line",
              quantity: Decimal.new("1"),
              unit: "szt",
              unit_price: Decimal.new("100"),
              vat_rate: "23"
            }
          ]
        },
        tenant: admin.member.organization_id,
        actor: admin
      )

    Invoicing.get_sales_invoice!(invoice.id,
      load: [:gross_value, :buyer_display_name_label],
      scope: scope_for(admin)
    )
  end

  defp shared_invoice_fixture!(admin) do
    admin
    |> sales_invoice_fixture!()
    |> Ash.Seed.update!(%{share_token: "shared-#{System.unique_integer([:positive])}"})
  end

  defp matching_transaction_fixture!(admin, invoice) do
    Ash.Seed.seed!(Transaction, %{
      transaction_id: "TX-SHOW-#{System.unique_integer([:positive])}",
      internal_transaction_id: "INT-TX-SHOW-#{System.unique_integer([:positive])}",
      creditor_name: "Bytecraft",
      creditor_account: "PL02114020040000300201355387",
      debtor_name: "Acme",
      debtor_account: "PL61109010140000071219812874",
      amount: Money.new!(invoice.currency, invoice.gross_value),
      booking_date: invoice.issue_date,
      value_date: invoice.issue_date,
      remittance_information_unstructured: "Payment January",
      bank_account_id: bank_account_fixture!(admin).id,
      organization_id: admin.member.organization_id
    })
  end

  defp scope_for(user) do
    %Scope{actor: user, tenant: user.member.organization_id}
  end

  defp seed_ksef_submission_state!(organization_id) do
    Ash.Seed.seed!(Credential, %{
      organization_id: organization_id,
      status: :working,
      auth_type: :token,
      credentials: "token-#{System.unique_integer([:positive])}"
    })

    Cachex.put(:ksef, {:access_token, organization_id}, KsefTestHelpers.jwt(300), expire: to_timeout(minute: 5))

    private_key = X509.PrivateKey.new_rsa(2048)
    certificate = X509.Certificate.self_signed(private_key, "/CN=KSeF Test")

    Cachex.put(:ksef, {:public_key, "SymmetricKeyEncryption"}, certificate)
  end
end
