defmodule FirmowidWeb.Invoicing.Views.IndexTest do
  @moduledoc """
  Tests for the Invoicing Index LiveView PubSub notifications.

  Uses Ash integration test approach - creates actual requisitions,
  performs state transitions, and lets Ash.Notifier.PubSub broadcast
  naturally to the LiveView.
  """
  use FirmowidWeb.ConnCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.Test.Support.OpenAIEnrichmentTestHelpers
  import Phoenix.LiveViewTest

  alias Firmowid.Blobs
  alias Firmowid.Blobs.Blob
  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Finances.Requisition
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias FirmowidWeb.Core.Endpoint
  alias Phoenix.Socket.Broadcast

  test "payment and skipping a corrected cost invoice use only the original", %{conn: conn} do
    user = admin_fixture()
    scope = scope_for(user)
    conn = log_in_user(conn, user)
    invoice = corrected_cost_invoice_fixture!(user)

    {:ok, purchases, _html} = live(conn, ~p"/fakturowanie?filtr=faktury&podfiltr=zakupowe")
    render_async(purchases)

    # The correction has no row of its own.
    assert has_element?(purchases, "#invoicing-entries tr[id='#{invoice.id}-row']")

    refute has_element?(
             purchases,
             "#invoicing-entries tr[id$='-row']:not([id='#{invoice.id}-row'])"
           )

    # It unfolds under the original, and opens on the original's page.
    purchases |> element("[id='#{invoice.id}-toggle']", "1 korekta") |> render_click()

    {:ok, correction, _html} =
      purchases
      |> element("#invoicing-entries a", "KOR-PAYMENT-METHOD")
      |> render_click()
      |> follow_redirect(conn)

    assert has_element?(correction, "#invoice-details", "Korekta KOR-PAYMENT-METHOD")

    first_payment =
      transaction_fixture!(user, invoice.seller, invoice.issue_date, "FIRST-INSTALLMENT")

    second_payment =
      transaction_fixture!(user, invoice.seller, invoice.issue_date, "SECOND-INSTALLMENT")

    Invoicing.connect_cost_invoice_transactions!(invoice, [first_payment.id, second_payment.id], scope: scope)

    paid = Invoicing.get_cost_invoice!(invoice.id, load: [:transactions], scope: scope)

    assert MapSet.new(paid.transactions, & &1.id) ==
             MapSet.new([first_payment.id, second_payment.id])

    {:ok, details, _html} = live(conn, ~p"/kosztowe/#{invoice.id}")

    # Each transfer is undone from its own card.
    for payment <- [first_payment, second_payment],
        do: details |> element("#matched-transaction-#{payment.id} button") |> render_click()

    details |> element("button", "Oznacz jako opłaconą") |> render_click()
    assert has_element?(details, "#invoice-payment[data-state=skipped]")

    assert Invoicing.get_cost_invoice!(invoice.id, scope: scope).skip_invoicing
  end

  test "without a bank a refund is confirmed on the list, not marked as paid", %{conn: conn} do
    user = admin_fixture()

    correction =
      Ash.Seed.seed!(CostInvoice, %{
        seller: "Acme Sp. z o.o.",
        invoice_type: :kor,
        issue_date: ~D[2026-01-10],
        amount: Money.new!("PLN", "200.00"),
        organization_id: user.member.organization_id
      })

    {:ok, view, _html} =
      conn |> log_in_user(user) |> live(~p"/fakturowanie?filtr=faktury&podfiltr=zakupowe")

    render_async(view)
    row = "[id='#{correction.id}-row']"

    view |> element("#{row} button", "Potwierdź zwrot") |> render_click()
    assert has_element?(view, row, "Zwrócono")
    refute has_element?(view, row, "Opłacona")

    view |> element("#{row} button[aria-label='Cofnij rozliczenie zwrotu']") |> render_click()
    assert has_element?(view, "#{row} button", "Potwierdź zwrot")
  end

  test "the unmatched filter shows only with something on both sides to match", %{conn: conn} do
    user = admin_fixture()
    conn = log_in_user(conn, user)
    invoice = corrected_cost_invoice_fixture!(user)

    # An unmatched invoice alone has nothing to be matched with.
    {:ok, invoices, _html} = live(conn, ~p"/fakturowanie?filtr=faktury")
    render_async(invoices)
    refute has_element?(invoices, "#side-filter a", "Niedopasowane")

    transaction_fixture!(user, invoice.seller, invoice.issue_date, "FREE")

    {:ok, invoices, _html} = live(conn, ~p"/fakturowanie?filtr=faktury")
    render_async(invoices)
    assert has_element?(invoices, "#side-filter a", ~r/Niedopasowane\s*1/)

    {:ok, transactions, _html} = live(conn, ~p"/fakturowanie?filtr=transakcje")
    render_async(transactions)
    assert has_element?(transactions, "#side-filter a", ~r/Niedopasowane\s*1/)

    # Scrolled to a month without unmatched invoices, the filter goes; back, it returns.
    month = Date.beginning_of_month(invoice.issue_date)

    render_hook(invoices, "visible-month", %{
      "month" => month |> Date.shift(month: -1) |> Date.to_iso8601()
    })

    refute has_element?(invoices, "#side-filter a", "Niedopasowane")
    render_hook(invoices, "visible-month", %{"month" => Date.to_iso8601(month)})
    assert has_element?(invoices, "#side-filter a", ~r/Niedopasowane\s*1/)

    # Marking the invoice and taking it back change the count at once.
    invoices |> element("##{invoice.id}-button") |> render_click()
    render_async(invoices)
    refute has_element?(invoices, "#side-filter a", "Niedopasowane")
    invoices |> element("##{invoice.id}-button") |> render_click()
    render_async(invoices)
    assert has_element?(invoices, "#side-filter a", ~r/Niedopasowane\s*1/)

    {:ok, unmatched, _html} = live(conn, ~p"/fakturowanie?filtr=faktury&podfiltr=niedopasowane")
    render_async(unmatched)
    assert has_element?(unmatched, "#invoicing-entries tr[id='#{invoice.id}-row']")
  end

  test "opens when the month param is not a single value", %{conn: conn} do
    conn = log_in_user(conn, admin_fixture())

    assert {:ok, _view, _html} = live(conn, "/fakturowanie?miesiac[]=2026-01-01&filtr=faktury")
  end

  test "opens with a sales draft that has no currency", %{conn: conn} do
    user = admin_fixture()

    draft =
      InvoicingFixtures.seed_sales_invoice!(
        %{
          issue_date: Date.utc_today(),
          sale_date: Date.utc_today(),
          due_date: Date.utc_today(),
          buyer_full_name: "Klient bez waluty",
          sales_invoice_items: [
            %{
              name: "Usługa",
              quantity: Decimal.new(1),
              unit: "szt.",
              unit_price: Decimal.new("100.00")
            }
          ]
        },
        scope: scope_for(user)
      )

    issued = sales_invoice_fixture!(user, "FV-LIST-CURRENCY")

    {:ok, view, _html} = conn |> log_in_user(user) |> live(~p"/fakturowanie?filtr=faktury")
    render_async(view)

    assert has_element?(view, "[id='#{draft.id}-row']", "Szkic")
    assert has_element?(view, "[id='#{issued.id}-row']", "€")
  end

  test "keeps the list open when a file unrelated to cost invoices is added and removed", %{
    conn: conn
  } do
    user = admin_fixture()
    scope = scope_for(user)

    {:ok, view, _html} =
      conn |> log_in_user(user) |> live(~p"/fakturowanie?filtr=faktury")

    render_async(view)

    {:ok, path} = Briefly.create()
    File.write!(path, "attachment")
    {:ok, blob} = Blobs.create_blob(path, "text/plain", "attachment.txt", scope: scope)
    :ok = Ash.destroy(blob, scope: scope)

    assert has_element?(view, "#upload-form")
  end

  describe "invoicing access" do
    test "redirects employees to time tracking", %{conn: conn} do
      user = user_fixture(%{role: :employee})

      assert {:error, {:redirect, %{to: "/czasosledz"}}} =
               conn |> log_in_user(user) |> live(~p"/fakturowanie")
    end

    for role <- [:invoicing, :accountant, :admin] do
      @role role

      test "#{role} can view only their organization's invoices", %{conn: conn} do
        user = user_fixture(%{role: @role})
        other_user = admin_fixture()
        invoice = sales_invoice_fixture!(user, "SYNTHETIC-OWN")
        other_invoice = sales_invoice_fixture!(other_user, "SYNTHETIC-OTHER")

        {:ok, view, _html} =
          conn
          |> log_in_user(user)
          |> live(~p"/fakturowanie?miesiac=2026-01-01&filtr=faktury")

        render_async(view)

        assert has_element?(
                 view,
                 "#invoicing-entries tr[id='#{invoice.id}-row']",
                 "Buyer Company"
               )

        refute has_element?(view, "#invoicing-entries tr[id='#{other_invoice.id}-row']")

        if @role == :invoicing do
          refute has_element?(view, "#upload-form")
          refute has_element?(view, "#sales-invoice-link")
        else
          assert has_element?(view, "#upload-form")
          assert has_element?(view, "#sales-invoice-link")
        end
      end
    end
  end

  describe "requisition status PubSub notifications" do
    setup do
      user = admin_fixture()

      # Stub GoCardless API calls
      Req.Test.stub(:bank_data_requisition, fn conn ->
        Req.Test.json(conn, %{
          "id" => "test-req-id",
          "status" => "LN",
          "accounts" => ["account-123"]
        })
      end)

      Req.Test.stub(:bank_data_account, fn conn ->
        Req.Test.json(conn, %{
          "id" => "account-123",
          "iban" => "GL123456789",
          "name" => "Test Account",
          "currency" => "EUR",
          "ownerName" => "Test Owner"
        })
      end)

      Req.Test.stub(:bank_data_institution, fn conn ->
        Req.Test.json(conn, %{
          "id" => "test-institution",
          "name" => "Test Bank",
          "bic" => "TESTBIC"
        })
      end)

      Req.Test.stub(:bank_data_transactions, fn conn ->
        Req.Test.json(conn, %{
          "transactions" => %{"booked" => []}
        })
      end)

      %{user: user}
    end

    test "handles accept notification without crashing", %{conn: conn, user: user} do
      requisition_id = Ecto.UUID.generate()

      {:ok, requisition} = create_requisition(user, requisition_id)

      # Mount the LiveView (subscribes to PubSub topics)
      {:ok, view, _html} =
        conn |> log_in_user(user) |> live(~p"/fakturowanie?filtr=faktury")

      render_async(view)

      # Accept the requisition - triggers Ash.Notifier.PubSub broadcast
      # This will call GoCardless API (stubbed above) and broadcast :linked.
      # Manual mode queues the account sync jobs, as in production, instead of
      # running them inside the accept transaction.
      {:ok, _accepted} =
        Oban.Testing.with_testing_mode(:manual, fn ->
          requisition
          |> Ash.Changeset.for_update(:accept, %{}, bank_sync_opts(user))
          |> Ash.update(bank_sync_opts(user))
        end)

      # Give PubSub a moment to deliver
      Process.sleep(50)

      # Verify LiveView is still alive and responsive
      assert has_element?(view, "#sales-invoice-link")
    end

    test "handles reject notification without crashing", %{conn: conn, user: user} do
      requisition_id = Ecto.UUID.generate()

      {:ok, requisition} = create_requisition(user, requisition_id)

      # Mount the LiveView
      {:ok, view, _html} =
        conn |> log_in_user(user) |> live(~p"/fakturowanie?filtr=faktury")

      render_async(view)

      # Reject the requisition - triggers Ash.Notifier.PubSub broadcast
      {:ok, _rejected} =
        requisition
        |> Ash.Changeset.for_update(:reject, %{}, bank_sync_opts(user))
        |> Ash.update(bank_sync_opts(user))

      # Give PubSub a moment to deliver
      Process.sleep(50)

      # Verify LiveView is still alive and responsive
      assert has_element?(view, "#sales-invoice-link")
    end
  end

  test "a matched transaction tells its invoice and why, and can be unlinked and linked back", %{
    conn: conn
  } do
    user = admin_fixture()
    scope = scope_for(user)

    invoice =
      Ash.Seed.seed!(CostInvoice, %{
        seller: "Acme Sp. z o.o.",
        seller_display_name: "Acme",
        invoice_identifier: "FV 12/01/2026",
        sale_date: ~D[2026-01-10],
        issue_date: ~D[2026-01-10],
        due_date: ~D[2026-01-24],
        amount: Money.new!("EUR", "-50.00"),
        organization_id: user.member.organization_id
      })

    transaction = transaction_fixture!(user, "ACME SP. Z O.O.", ~D[2026-01-10], "FV 12/1/2026")

    {:ok, _invoices} =
      Invoicing.connect_transaction_to_invoices(transaction.id, [{:cost, invoice.id}], scope, %{
        confidence_score: 0.9999,
        source: :auto_match
      })

    {:ok, view, _html} = conn |> log_in_user(user) |> live(~p"/fakturowanie?filtr=transakcje")
    render_async(view)

    cell = "#match-#{transaction.id}"
    refute has_element?(view, "#{cell}-popover")
    view |> element("#{cell}-trigger") |> render_click()
    assert has_element?(view, "#{cell}-popover", "Firmowid połączył sam z fakturą")
    assert has_element?(view, "#{cell}-popover a", "FV 12/01/2026")
    assert has_element?(view, "#{cell}-popover", "numer w tytule, kontrahent, kwota")

    linked = fn ->
      Enum.map(
        Finances.get_transaction!(transaction.id, load: [:cost_invoices], scope: scope).cost_invoices,
        & &1.id
      )
    end

    view |> element("#{cell}-popover button", "To nie ta faktura") |> render_click()
    render_async(view)
    assert linked.() == []
    refute has_element?(view, cell)

    # The second click comes when the transaction is linked again, and changes nothing.
    for _click <- 1..2 do
      render_click(view, "relink-match", %{"id" => transaction.id})

      render_async(view)
    end

    assert linked.() == [invoice.id]
    assert has_element?(view, cell)
  end

  describe "skip invoicing from list" do
    test "updates a transaction status immediately when skipping and restoring", %{conn: conn} do
      user = admin_fixture()
      transaction = transaction_fixture!(user, "Single Party", ~D[2026-01-10], "SINGLE")

      {:ok, view, _html} =
        conn
        |> log_in_user(user)
        |> live(~p"/fakturowanie?filtr=transakcje")

      render_async(view)

      assert has_element?(view, "##{transaction.id}-button", "Pomiń")

      view |> element("##{transaction.id}-button", "Pomiń") |> render_click()

      refute has_element?(view, "##{transaction.id}-button", "Pomiń")
      assert has_element?(view, "##{transaction.id}-button .hero-arrow-uturn-left-micro")
      assert Finances.get_transaction!(transaction.id, scope: scope_for(user)).skip_invoicing

      view |> element("##{transaction.id}-button") |> render_click()

      assert has_element?(view, "##{transaction.id}-button", "Pomiń")
      refute Finances.get_transaction!(transaction.id, scope: scope_for(user)).skip_invoicing
    end

    test "skips a single invoice from the list of invoices", %{conn: conn} do
      user = admin_fixture()
      invoice = sales_invoice_fixture!(user, "FV-LIST-SINGLE")

      {:ok, view, _html} =
        conn
        |> log_in_user(user)
        |> live(~p"/fakturowanie?filtr=faktury")

      render_async(view)

      updated_html =
        view
        |> element("##{invoice.id}-button")
        |> render_click()

      refute updated_html =~ "Pomiń"

      skipped_invoice = Invoicing.get_sales_invoice!(invoice.id, scope: scope_for(user))
      assert skipped_invoice.skip_invoicing
    end

    test "skips a group of transactions from the list of transactions", %{conn: conn} do
      user = admin_fixture()
      tx1 = transaction_fixture!(user, "Grouped Party", ~D[2026-01-10], "PAYMENT-A")
      tx2 = transaction_fixture!(user, "Grouped Party", ~D[2026-01-10], "PAYMENT-B")

      {:ok, view, _html} =
        conn
        |> log_in_user(user)
        |> live(~p"/fakturowanie?filtr=transakcje")

      render_async(view)

      html = render(view)

      [group_button_id] =
        Regex.run(
          ~r/id="([^"]+-button)"[^>]*phx-click="[^"]*toggle-skip-invoicing-group/s,
          html,
          capture: :all_but_first
        )

      assert html =~ "Grouped Party"
      assert html =~ "2 transakcje"

      _updated_html =
        view
        |> element("##{group_button_id}")
        |> render_click()

      updated_html = render(view)

      # Skipping the group splits it at once: each transaction shows as its own row.
      assert updated_html =~ "Grouped Party"
      refute updated_html =~ "2 transakcje"
      refute updated_html =~ ~s(#{group_button_id}">Pomiń)

      skipped_tx1 = Finances.get_transaction!(tx1.id, scope: scope_for(user))
      skipped_tx2 = Finances.get_transaction!(tx2.id, scope: scope_for(user))

      assert skipped_tx1.skip_invoicing
      assert skipped_tx2.skip_invoicing

      for transaction <- [tx1, tx2] do
        refute has_element?(view, "##{transaction.id}-button", "Pomiń")
        assert has_element?(view, "##{transaction.id}-button .hero-arrow-uturn-left-micro")
      end

      # Exercise the refresh without waiting for the animation delay. Timer
      # scheduling and cancellation are covered by PubSubDebounceTest.
      send(view.pid, {:debounced_refetch, :invoicing_entries})

      render_async(view)

      for transaction <- [tx1, tx2] do
        assert has_element?(view, "##{transaction.id}-button .hero-arrow-uturn-left-micro")
      end
    end

    test "renders distinct income and cost group ids for the same party", %{conn: conn} do
      user = admin_fixture()

      transaction_fixture!(user, "Shared Party", ~D[2026-05-10], "COST-A")
      transaction_fixture!(user, "Shared Party", ~D[2026-05-10], "COST-B")
      income_transaction_fixture!(user, "Shared Party", ~D[2026-05-10], "INCOME-A")
      income_transaction_fixture!(user, "Shared Party", ~D[2026-05-10], "INCOME-B")

      {:ok, view, _html} =
        conn
        |> log_in_user(user)
        |> live(~p"/fakturowanie?filtr=transakcje")

      render_async(view)

      html = render(view)

      group_row_ids =
        ~r/<tr id="(group-[^"]+)-row" class="cursor-pointer/
        |> Regex.scan(html,
          capture: :all_but_first
        )
        |> List.flatten()

      assert length(group_row_ids) == 2
      assert Enum.uniq(group_row_ids) == group_row_ids
      assert Enum.any?(group_row_ids, &String.starts_with?(&1, "group-cost-"))
      assert Enum.any?(group_row_ids, &String.starts_with?(&1, "group-income-"))
    end
  end

  describe "cost invoice upload with mocked OpenAI" do
    setup do
      stub_openai_document_extraction({:ok, cost_invoice_document()})

      user = admin_fixture()

      %{user: user}
    end

    test "uploads a cost invoice and shows it in the list", %{conn: conn, user: user} do
      put_document_result({:ok, cost_invoice_document()})

      {:ok, view, _html} =
        conn
        |> log_in_user(user)
        |> live(~p"/fakturowanie?miesiac=2026-04-01&filtr=faktury")

      assert render_async(view) =~ "Brak transakcji i dokumentów dla wybranej daty"
      subscribe_to_upload_notifications(user)

      upload_invoice(view, "upload-success.png")
      assert_cost_invoice_created(user)

      rendered = await_rendered(view, "Zakup testowy")

      assert rendered =~ "Faktura załadowana"
      assert rendered =~ "Upload Supplier Sp. z o.o."
      assert rendered =~ "Zakup testowy"

      [invoice] =
        CostInvoice.list!(
          %{date_from: ~D[2026-04-01], date_to: ~D[2026-04-30], date_field: :issue_date},
          scope: scope_for(user)
        )

      assert rendered =~ ~s(href="/kosztowe/#{invoice.id}")
      assert invoice.invoice_identifier == "FV/UPLOAD/001"
      assert invoice.seller == "Upload Supplier Sp. z o.o."
    end

    test "reads a misread account again and drops the buyer's NIP read as the seller's", %{
      conn: conn,
      user: user
    } do
      own_nip = Core.get_organization!(user.member.organization_id, authorize?: false).nip

      # One digit changed in the valid IBAN of cost_invoice_document/0.
      first_reading =
        Map.merge(cost_invoice_document(), %{
          "account_number" => "PL61109010140000071219812875",
          "seller_nip" => own_nip
        })

      put_document_result(fn request ->
        case get_in(request, ["text", "format", "schema", "properties"]) do
          %{"document_type" => _} ->
            {:ok, first_reading}

          properties ->
            assert Map.keys(properties) == ["account_number", "seller_nip"]

            {:ok, %{"account_number" => "PL61 1090 1014 0000 0712 1981 2874", "seller_nip" => own_nip}}
        end
      end)

      {:ok, view, _html} =
        conn
        |> log_in_user(user)
        |> live(~p"/fakturowanie?miesiac=2026-04-01&filtr=faktury")

      render_async(view)
      subscribe_to_upload_notifications(user)

      upload_invoice(view, "upload-misread.png")
      assert_cost_invoice_created(user)

      [invoice] = cost_invoices_for_upload_month(user)
      assert invoice.account_number == "PL61 1090 1014 0000 0712 1981 2874"
      assert invoice.seller_nip == nil
    end

    test "shows an invalid document toast when OpenAI rejects the upload", %{
      conn: conn,
      user: user
    } do
      put_document_result({:ok, %{"document_type" => "invalid"}})

      {:ok, view, _html} =
        conn
        |> log_in_user(user)
        |> live(~p"/fakturowanie?miesiac=2026-04-01&filtr=faktury")

      render_async(view)

      subscribe_to_upload_notifications(user)
      upload_invoice(view, "upload-invalid.png")
      assert_cost_invoice_blob_failed(user)

      rendered = render(view)

      assert rendered =~ "Nieprawidłowy dokument"
      assert rendered =~ "Plik nie zawiera danych wymaganych dla faktury kosztowej."

      assert [] ==
               CostInvoice.list!(
                 %{date_from: ~D[2026-04-01], date_to: ~D[2026-04-30], date_field: :issue_date},
                 scope: scope_for(user)
               )
    end

    test "shows an invalid document toast when OpenAI omits required invoice data", %{
      conn: conn,
      user: user
    } do
      put_document_result({:ok, Map.delete(cost_invoice_document(), "total_amount")})

      {:ok, view, _html} =
        conn
        |> log_in_user(user)
        |> live(~p"/fakturowanie?miesiac=2026-04-01&filtr=faktury")

      render_async(view)

      subscribe_to_upload_notifications(user)
      upload_invoice(view, "upload-missing-data.png")
      assert_cost_invoice_blob_failed(user)

      rendered = render(view)

      assert rendered =~ "Nieprawidłowy dokument"
      assert rendered =~ "Nie udało się odczytać z pliku: kwota."
      assert cost_invoices_for_upload_month(user) == []
    end

    test "shows an invalid document toast when OpenAI cannot process the file", %{
      conn: conn,
      user: user
    } do
      put_document_result(
        {:http_error, 400,
         %{
           "error" => %{
             "message" => "The file you uploaded is badly formatted or corrupted. Please fix the file and try again.",
             "type" => "invalid_request_error",
             "param" => "input",
             "code" => "invalid_file"
           }
         }}
      )

      {:ok, view, _html} =
        conn
        |> log_in_user(user)
        |> live(~p"/fakturowanie?miesiac=2026-04-01&filtr=faktury")

      render_async(view)

      subscribe_to_upload_notifications(user)
      upload_invoice(view, "upload-corrupt.svg")
      assert_cost_invoice_blob_failed(user)

      rendered = render(view)

      assert rendered =~ "Nieprawidłowy dokument"
      assert rendered =~ "Plik nie zawiera danych wymaganych dla faktury kosztowej."
      refute rendered =~ "Wystąpił problem po naszej stronie"
    end

    test "shows a processing error toast when OpenAI fails unexpectedly", %{
      conn: conn,
      user: user
    } do
      put_document_result(
        {:http_error, 401,
         %{
           "error" => %{
             "message" => "Incorrect API key provided.",
             "type" => "invalid_request_error",
             "param" => nil,
             "code" => "invalid_api_key"
           }
         }}
      )

      {:ok, view, _html} =
        conn
        |> log_in_user(user)
        |> live(~p"/fakturowanie?miesiac=2026-04-01&filtr=faktury")

      render_async(view)

      subscribe_to_upload_notifications(user)
      upload_invoice(view, "upload-openai-error.png")
      assert_cost_invoice_blob_failed(user)

      rendered = render(view)
      assert rendered =~ "Nie udało się wgrać pliku"
      assert rendered =~ "Nie udało się przetworzyć pliku."
      refute rendered =~ "Nieprawidłowy dokument"
      assert cost_invoices_for_upload_month(user) == []
    end

    test "shows a duplicate toast when uploading the same cost invoice twice", %{
      conn: conn,
      user: user
    } do
      put_document_result({:ok, cost_invoice_document()})

      {:ok, view, _html} =
        conn
        |> log_in_user(user)
        |> live(~p"/fakturowanie?miesiac=2026-04-01&filtr=faktury")

      render_async(view)

      subscribe_to_upload_notifications(user)
      upload_invoice(view, "upload-success.png")
      assert_cost_invoice_created(user)

      first_invoice = cost_invoices_for_upload_month(user)

      assert length(first_invoice) == 1

      upload_invoice(view, "upload-success-duplicate.png")

      rendered = render(view)

      assert rendered =~ "Ta faktura jest już w systemie"
      assert rendered =~ "Wyświetl"

      invoices =
        CostInvoice.list!(
          %{date_from: ~D[2026-04-01], date_to: ~D[2026-04-30], date_field: :issue_date},
          scope: scope_for(user)
        )

      assert length(invoices) == 1
    end
  end

  # Requisition transitions and synced accounts run as the bank sync system actor.
  defp bank_sync_opts(user) do
    organization_id = user.member.organization_id
    [actor: %SystemActor{org_id: organization_id, role: :bank_sync}, tenant: organization_id]
  end

  defp create_requisition(user, requisition_id) do
    %{id: requisition_id}
    |> Requisition.changeset_to_persist(
      tenant: user.member.organization_id,
      actor: user,
      authorize?: false
    )
    |> Ash.create(tenant: user.member.organization_id, actor: user, authorize?: false)
  end

  defp sales_invoice_fixture!(user, invoice_number) do
    {:ok, invoice} =
      InvoicingFixtures.seed_sales_invoice(
        %{
          invoice_number: invoice_number,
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
          buyer_display_name: "Buyer Company",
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
        tenant: user.member.organization_id,
        actor: user
      )

    invoice
  end

  defp transaction_fixture!(user, creditor_name, booking_date, suffix) do
    Ash.Seed.seed!(Transaction, %{
      transaction_id: "TX-#{suffix}",
      internal_transaction_id: "INT-#{suffix}",
      creditor_name: creditor_name,
      creditor_account: "PL02114020040000300201355387",
      debtor_name: "Bytecraft",
      debtor_account: "PL61109010140000071219812874",
      amount: Money.new!("EUR", Decimal.new("-50.00")),
      booking_date: booking_date,
      value_date: booking_date,
      remittance_information_unstructured: "#{suffix}",
      bank_account_id: bank_account_fixture!(user).id,
      organization_id: user.member.organization_id,
      skip_invoicing: false
    })
  end

  defp corrected_cost_invoice_fixture!(user) do
    blob =
      Ash.Seed.seed!(Blob, %{
        blob_path: "correction-regression/original.pdf",
        blob_checksum: String.duplicate("a", 64),
        original_filename: "original.pdf",
        organization_id: user.member.organization_id
      })

    attributes = %{
      seller: "Corrected Supplier",
      seller_display_name: "Corrected Supplier",
      sale_date: ~D[2026-01-10],
      issue_date: ~D[2026-01-10],
      due_date: ~D[2026-01-24],
      amount: Money.new!("EUR", "-100.00"),
      description: "Payment method correction",
      payment_method: :bank_transfer,
      organization_id: user.member.organization_id
    }

    invoice =
      Ash.Seed.seed!(
        CostInvoice,
        Map.merge(attributes, %{
          invoice_identifier: "ROOT-PAYMENT-METHOD",
          blob_id: blob.id,
          ksef_number: "KSEF-ROOT-PAYMENT-METHOD"
        })
      )

    Ash.Seed.seed!(
      CostInvoice,
      Map.merge(attributes, %{
        invoice_identifier: "KOR-PAYMENT-METHOD",
        invoice_type: :kor,
        ksef_number: "KSEF-KOR-PAYMENT-METHOD",
        original_invoice_ksef_number: invoice.ksef_number,
        ksef_permanent_storage_date: ~N[2026-01-11 12:00:00],
        amount: Money.new!("EUR", "0"),
        payment_method: :cash
      })
    )

    invoice
  end

  defp income_transaction_fixture!(user, debtor_name, booking_date, suffix) do
    Ash.Seed.seed!(Transaction, %{
      transaction_id: "TX-#{suffix}",
      internal_transaction_id: "INT-#{suffix}",
      creditor_name: "Bytecraft",
      creditor_account: "PL02114020040000300201355387",
      debtor_name: debtor_name,
      debtor_account: "PL61109010140000071219812874",
      amount: Money.new!("EUR", Decimal.new("50.00")),
      booking_date: booking_date,
      value_date: booking_date,
      remittance_information_unstructured: "#{suffix}",
      bank_account_id: bank_account_fixture!(user).id,
      organization_id: user.member.organization_id,
      skip_invoicing: false
    })
  end

  defp scope_for(user) do
    %Scope{actor: user, tenant: user.member.organization_id}
  end

  defp upload_invoice(view, filename) do
    upload_fixture = Path.expand("../../../test/fixtures/receipt.png", __DIR__)

    view
    |> file_input("#upload-form", :file, [
      %{name: filename, content: File.read!(upload_fixture), type: "image/png"}
    ])
    |> render_upload(filename)
  end

  defp put_document_result(result) do
    Application.put_env(:firmowid, :openai_document_result, result)
  end

  defp cost_invoices_for_upload_month(user) do
    CostInvoice.list!(
      %{date_from: ~D[2026-04-01], date_to: ~D[2026-04-30], date_field: :issue_date},
      scope: scope_for(user)
    )
  end

  # The page reloads on its own timer, shortly after the first event of an upload.
  defp await_rendered(view, text, attempts \\ 60)

  defp await_rendered(_view, text, 0), do: flunk("the page never showed #{inspect(text)}")

  defp await_rendered(view, text, attempts) do
    rendered = render(view)

    if rendered =~ text do
      rendered
    else
      Process.sleep(50)
      await_rendered(view, text, attempts - 1)
    end
  end

  defp subscribe_to_upload_notifications(user) do
    Endpoint.subscribe("blob:updated:#{user.member.organization_id}")
    Endpoint.subscribe("cost_invoice:created:#{user.member.organization_id}")
  end

  defp assert_cost_invoice_created(user) do
    assert_receive %Broadcast{
                     topic: "cost_invoice:created:" <> organization_id,
                     payload: %{resource: CostInvoice}
                   },
                   5_000

    assert organization_id == user.member.organization_id
  end

  defp assert_cost_invoice_blob_failed(user) do
    assert_receive %Broadcast{
                     topic: "blob:updated:" <> organization_id,
                     payload: %{resource: Blob, data: %{processing_state: :failed}}
                   },
                   5_000

    assert organization_id == user.member.organization_id
  end

  defp cost_invoice_document do
    %{
      "document_type" => "cost_invoice",
      "sale_date" => "2026-04-10",
      "issue_date" => "2026-04-10",
      "due_date" => "2026-04-24",
      "seller" => "Upload Supplier Sp. z o.o.",
      "seller_nip" => "1234563218",
      "seller_address" => "Testowa 1, Kraków",
      "total_amount" => 123.45,
      "currency" => "EUR",
      "invoice_identifier" => "FV/UPLOAD/001",
      "account_number" => "PL61109010140000071219812874",
      "items_list" => [
        %{"name" => "Usługa testowa", "quantity" => 1, "price" => 123.45}
      ]
    }
  end
end
