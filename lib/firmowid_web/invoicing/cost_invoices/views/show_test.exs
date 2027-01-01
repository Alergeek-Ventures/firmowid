# credo:disable-for-this-file ExDNA.Credo
defmodule FirmowidWeb.Invoicing.CostInvoices.Views.ShowTest do
  @moduledoc false
  use FirmowidWeb.ConnCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.InvoicingFixtures, only: [seed_sales_invoice!: 2]
  import Phoenix.LiveViewTest

  alias Firmowid.Blobs.Blob
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  test "shows recommendation, links transaction, and allows unlinking", %{conn: conn} do
    admin = admin_fixture()
    invoice = cost_invoice_fixture!(admin)
    transaction = matching_transaction_fixture!(admin, invoice)
    conn = log_in_user(conn, admin)

    {:ok, view, html} = live(conn, ~p"/kosztowe/#{invoice.id}")

    assert html =~ ~s(id="potential-transaction-)
    assert html =~ "Supplier payment January"
    refute html =~ ~s(data-state="matched")

    connect_html =
      view
      |> element("button[phx-click='connect']")
      |> render_click()

    assert connect_html =~ ~s(data-state="matched")

    linked_invoice =
      Invoicing.get_cost_invoice!(invoice.id,
        load: [:transactions],
        scope: scope_for(admin)
      )

    assert Enum.map(linked_invoice.transactions, & &1.id) == [transaction.id]

    view
    |> element("#invoice-show button[phx-click='disconnect']")
    |> render_click()

    html_after_disconnect = render(view)

    assert html_after_disconnect =~ ~s(id="potential-transaction-)
    assert html_after_disconnect =~ "Supplier payment January"
    refute html_after_disconnect =~ ~s(data-state="matched")

    unlinked_invoice =
      Invoicing.get_cost_invoice!(invoice.id,
        load: [:transactions],
        scope: scope_for(admin)
      )

    assert unlinked_invoice.transactions == []
  end

  test "a transfer above the invoice does not get the primary button, the exact amount does", %{
    conn: conn
  } do
    admin = admin_fixture()
    invoice = cost_invoice_fixture!(admin)

    above =
      admin
      |> matching_transaction_fixture!(invoice)
      |> Ash.Seed.update!(%{
        amount: Money.new!("PLN", "-111.00"),
        booking_date: invoice.due_date,
        remittance_information_unstructured: invoice.invoice_identifier
      })

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/kosztowe/#{invoice.id}")
    assert has_element?(view, "#potential-transaction-#{above.id} button[data-variant=outline]")

    exact = matching_transaction_fixture!(admin, invoice)
    {:ok, view, html} = conn |> log_in_user(admin) |> live(~p"/kosztowe/#{invoice.id}")

    # The one above scores higher, so it stays first in the list.
    assert html =~ ~r/potential-transaction-#{above.id}.*potential-transaction-#{exact.id}/s
    assert has_element?(view, "#potential-transaction-#{above.id} button[data-variant=outline]")
    assert has_element?(view, "#potential-transaction-#{exact.id} button[data-variant=primary]")
  end

  test "a partly paid invoice shows what is left here, on the list and on the transfer", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = scope_for(admin)
    invoice = cost_invoice_fixture!(admin)
    whole = Money.abs(invoice.amount)
    part = Money.sub!(whole, Money.new!(whole.currency, 10))

    transfer =
      admin
      |> matching_transaction_fixture!(invoice)
      |> Ash.Seed.update!(%{amount: Money.negate!(part)})

    Invoicing.connect_cost_invoice_transactions!(invoice, [transfer.id], scope: scope)
    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/kosztowe/#{invoice.id}")

    assert has_element?(view, "#invoice-payment[data-state=partly_paid]")
    assert has_element?(view, "#invoice-status-badge", "Częściowo")
    assert has_element?(view, "#invoice-paid-share", ~r/zostało 10,00\s/u)

    {:ok, list, _html} = live(conn, ~p"/fakturowanie?filtr=faktury")
    render_async(list)
    assert has_element?(list, "#status-#{invoice.id}", ~r/Zostało 10\s/u)

    {:ok, page, _html} = live(conn, ~p"/transakcje/#{transfer.id}")
    assert has_element?(page, "#paid-invoice-status-#{invoice.id}", ~r/10\s/u)

    # Skipped, so the rest was settled elsewhere.
    skipped = Invoicing.skip_cost_invoice!(invoice, scope: scope)
    {:ok, page, _html} = live(conn, ~p"/kosztowe/#{invoice.id}")
    refute render(page) =~ "Do zapłaty"
    {:ok, page, _html} = live(conn, ~p"/transakcje/#{transfer.id}")
    refute render(page) =~ ~r/Zostało 10\s/u
    Invoicing.restore_cost_invoice!(skipped, scope: scope)

    view |> element("#matched-transaction-#{transfer.id} button") |> render_click()
    refute has_element?(view, "#invoice-paid-share")

    assert Invoicing.get_cost_invoice!(invoice.id, load: [:transactions], scope: scope).transactions ==
             []
  end

  test "asks only for what the seller does not say was paid before the issue", %{conn: conn} do
    admin = admin_fixture()
    conn = log_in_user(conn, admin)
    part = cost_invoice_fixture!(admin, %{paid_before_issue: Decimal.new("40.00")})
    whole = cost_invoice_fixture!(admin, %{paid_before_issue: Decimal.new("100.00")})

    {:ok, view, _html} = live(conn, ~p"/kosztowe/#{part.id}")
    assert has_element?(view, "#invoice-status-badge", "Częściowo")
    assert has_element?(view, "#invoice-paid-share", ~r/zostało 60,00\s/u)
    assert has_element?(view, "#transfer-amount", "60,00")

    {:ok, view, _html} = live(conn, ~p"/kosztowe/#{whole.id}")
    assert has_element?(view, "#invoice-status-badge", "Zapłacono")
    refute has_element?(view, "#show-transfer-details-button")
    refute has_element?(view, "#invoice-skip-button")
    # The payment itself is still to be matched.
    assert has_element?(view, "#invoice-payment[data-state=open]")

    {:ok, list, _html} = live(conn, ~p"/fakturowanie?filtr=faktury")
    render_async(list)
    assert has_element?(list, "#status-#{part.id}", ~r/Zostało 60\s/u)
    # Without a bank there is no transfer to match, so nobody marks it as paid by hand.
    assert has_element?(list, "#status-#{whole.id}", "Komplet")
  end

  test "shows flash when transaction connect fails", %{conn: conn} do
    admin = admin_fixture()
    invoice = cost_invoice_fixture!(admin)
    transaction = matching_transaction_fixture!(admin, invoice)
    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/kosztowe/#{invoice.id}")

    failed_html =
      view
      |> element("button[phx-click='connect']")
      |> render_click(%{"transaction_id" => Ash.UUID.generate()})

    assert failed_html =~ "Nie udało się połączyć transakcji"

    reloaded_invoice =
      Invoicing.get_cost_invoice!(invoice.id,
        load: [:transactions],
        scope: scope_for(admin)
      )

    assert reloaded_invoice.transactions == []
    assert transaction.id
  end

  test "allows skipping invoice from details", %{conn: conn} do
    admin = admin_fixture()
    bank_account_fixture!(admin, %{gocardless_id: "account"})
    invoice = cost_invoice_fixture!(admin)
    conn = log_in_user(conn, admin)

    {:ok, view, html} = live(conn, ~p"/kosztowe/#{invoice.id}")

    assert html =~ "Pomiń"

    skipped_html =
      view
      |> element("button", "Pomiń")
      |> render_click()

    assert skipped_html =~ ~s(data-state="skipped")

    skipped_invoice =
      Invoicing.get_cost_invoice!(invoice.id, scope: scope_for(admin))

    assert skipped_invoice.skip_invoicing
  end

  test "proposes the transfer that refunds a correction and links it", %{conn: conn} do
    admin = admin_fixture()

    correction =
      cost_invoice_fixture!(admin, %{
        invoice_type: :kor,
        amount: Money.new!("PLN", "200.00")
      })

    # From the seller to the company.
    transfer =
      admin
      |> matching_transaction_fixture!(correction)
      |> Ash.Seed.update!(%{debtor_name: "Supplier Sp. z o.o.", creditor_name: "Our Company"})

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/kosztowe/#{correction.id}")

    assert has_element?(
             view,
             "#invoice-payment",
             Gettext.ngettext(
               Firmowid.Gettext,
               "This incoming transfer may be the refund of %{amount}. Match it and Firmowid will settle the invoice with it.",
               "One of these incoming transfers may be the refund of %{amount}. Choose the right one and Firmowid will settle the invoice with it.",
               1,
               amount: Money.new!("PLN", "200.00")
             )
           )

    assert has_element?(view, "#potential-transaction-#{transfer.id}", "Supplier Sp. z o.o.")

    view |> element("#potential-transaction-#{transfer.id} button") |> render_click()

    assert %{transactions: [%{id: linked_id}]} =
             Invoicing.get_cost_invoice!(correction.id,
               load: [:transactions],
               scope: scope_for(admin)
             )

    assert linked_id == transfer.id
  end

  test "does not link a transfer as a refund once a sale took it", %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)

    correction =
      cost_invoice_fixture!(admin, %{invoice_type: :kor, amount: Money.new!("PLN", "123.00")})

    transfer =
      admin
      |> matching_transaction_fixture!(correction)
      |> Ash.Seed.update!(%{debtor_name: "Supplier Sp. z o.o.", creditor_name: "Our Company"})

    sale =
      seed_sales_invoice!(
        %{
          invoice_number: "SI/SHOW/1",
          issue_date: ~D[2026-01-10],
          sale_date: ~D[2026-01-10],
          due_date: ~D[2026-01-24],
          currency: "PLN",
          buyer_full_name: "Supplier Sp. z o.o.",
          sales_invoice_items: [
            %{
              name: "Service",
              quantity: Decimal.new(1),
              unit: "szt.",
              unit_price: Decimal.new(100)
            }
          ]
        },
        scope: scope
      )

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/kosztowe/#{correction.id}")
    row = "#potential-transaction-#{transfer.id}"
    assert has_element?(view, row)

    Invoicing.connect_sales_invoice_transactions!(sale, [transfer.id], scope: scope)

    view |> element("#{row} button") |> render_click()

    assert render(view) =~
             gettext_text("This proposal is no longer current. The list has been refreshed.")

    refute has_element?(view, row)

    assert %{transactions: []} =
             Invoicing.get_cost_invoice!(correction.id, load: [:transactions], scope: scope)

    # A refund someone unlinked can be linked again.
    Invoicing.disconnect_sales_invoice_transactions!(sale, [transfer.id], scope: scope)
    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/kosztowe/#{correction.id}")
    view |> element("#{row} button") |> render_click()
    view |> element("#matched-transaction-#{transfer.id} button") |> render_click()
    view |> element("#{row} button") |> render_click()
    assert has_element?(view, "#matched-transaction-#{transfer.id}")
  end

  test "tells what a paid invoice is still owed after a correction and what refunded it", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = scope_for(admin)
    bank_account_fixture!(admin, %{gocardless_id: "account"})

    invoice =
      cost_invoice_fixture!(admin, %{
        ksef_number: "KSEF-PAID",
        blob_id: stored_document!(admin).id,
        amount: Money.new!("PLN", "-1000.00")
      })

    payment = matching_transaction_fixture!(admin, invoice)
    Invoicing.connect_cost_invoice_transactions!(invoice, [payment.id], scope: scope)

    correction =
      cost_invoice_fixture!(admin, %{
        invoice_type: :kor,
        original_invoice_ksef_number: "KSEF-PAID",
        issue_date: LocalDate.today(),
        due_date: nil,
        amount: Money.new!("PLN", "200.00")
      })

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/kosztowe/#{invoice.id}")

    assert has_element?(
             view,
             "#invoice-payment",
             Gettext.gettext(
               Firmowid.Gettext,
               "After corrections, the seller still owes you %{amount}. When the refund comes in, you can match it on the page of that transfer.",
               amount: Money.new!("PLN", "200.00")
             )
           )

    assert has_element?(view, "#total-amount", to_string(Money.new!("PLN", "200.00")))
    assert has_element?(view, "#invoice-show", gettext_text("Expected refund"))

    refund =
      admin
      |> matching_transaction_fixture!(correction)
      |> Ash.Seed.update!(%{debtor_name: "Supplier Sp. z o.o.", creditor_name: "Our Company"})

    Invoicing.connect_cost_invoice_transactions!(invoice, [refund.id], scope: scope)
    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/kosztowe/#{invoice.id}")

    assert has_element?(
             view,
             "#invoice-payment",
             Gettext.ngettext(
               Firmowid.Gettext,
               "This invoice is settled. The incoming transfer below is the seller's refund.",
               "This invoice is settled. The incoming transfers below are the seller's refund.",
               1
             )
           )

    assert has_element?(view, "#matched-transaction-#{refund.id}", "Supplier Sp. z o.o.")

    # Each arrow undoes its own transfer.
    view |> element("#matched-transaction-#{refund.id} button") |> render_click()
    refute has_element?(view, "#matched-transaction-#{refund.id}")
    assert has_element?(view, "#matched-transaction-#{payment.id}")
    assert has_element?(view, "#total-amount", to_string(Money.new!("PLN", "200.00")))

    # Without the payment the refund alone settles nothing, and the payment can be matched again.
    Invoicing.connect_cost_invoice_transactions!(invoice, [refund.id], scope: scope)
    view |> element("#matched-transaction-#{payment.id} button") |> render_click()
    assert has_element?(view, "#matched-transaction-#{refund.id}")

    assert has_element?(
             view,
             "#invoice-payment",
             gettext_text("Only the seller's refund is matched with this invoice. Its payment is still missing.")
           )

    assert has_element?(view, "#invoice-show", gettext_text("Awaiting payment"))
    assert has_element?(view, "#total-amount", to_string(Money.new!("PLN", "-1000.00")))

    view
    |> element("#potential-transaction-#{payment.id} button[data-variant=primary]")
    |> render_click()

    assert has_element?(view, "#matched-transaction-#{payment.id}")

    assert has_element?(
             view,
             "#invoice-show",
             Gettext.pgettext(Firmowid.Gettext, "invoice status", "Paid")
           )
  end

  test "shows what is left of a correction refunded in part, then that it is refunded", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = scope_for(admin)
    bank_account_fixture!(admin, %{gocardless_id: "account"})

    correction =
      cost_invoice_fixture!(admin, %{
        invoice_type: :kor,
        issue_date: LocalDate.today(),
        amount: Money.new!("PLN", "200.00")
      })

    link = fn amount ->
      transfer =
        admin
        |> matching_transaction_fixture!(correction)
        |> Ash.Seed.update!(%{amount: Money.new!("PLN", amount)})

      Invoicing.connect_cost_invoice_transactions!(correction, [transfer.id], scope: scope)
      {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/kosztowe/#{correction.id}")
      view
    end

    left = Money.new!("PLN", "80.00")
    refunded = Gettext.pgettext(Firmowid.Gettext, "invoice amount", "Refunded")
    view = link.("120.00")
    assert has_element?(view, "#total-amount", to_string(left))

    assert has_element?(
             view,
             "#invoice-show",
             gettext_text("Total to refund")
           )

    assert has_element?(
             view,
             "#invoice-show",
             gettext_text("Expected refund")
           )

    refute has_element?(view, "#invoice-show", refunded)

    assert has_element?(
             view,
             "#invoice-payment",
             Gettext.gettext(
               Firmowid.Gettext,
               "After corrections, the seller still owes you %{amount}. When the refund comes in, you can match it on the page of that transfer.",
               amount: left
             )
           )

    view = link.("80.00")
    assert has_element?(view, "#total-amount", to_string(Money.new!("PLN", "200.00")))
    assert has_element?(view, "#invoice-show", refunded)
  end

  test "tells that the refund of a correction is looked for", %{conn: conn} do
    admin = admin_fixture(%{plan: :przedsiebiorca})
    bank_account_fixture!(admin, %{gocardless_id: "account"})

    invoice =
      cost_invoice_fixture!(admin, %{
        ksef_number: "KSEF-REFUNDED",
        blob_id: stored_document!(admin).id
      })

    cost_invoice_fixture!(admin, %{
      invoice_type: :kor,
      original_invoice_ksef_number: "KSEF-REFUNDED",
      issue_date: LocalDate.today(),
      amount: Money.new!("PLN", "150.00")
    })

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/kosztowe/#{invoice.id}")

    assert has_element?(view, "#invoice-assistant")

    assert has_element?(
             view,
             "#invoice-payment",
             Gettext.gettext(
               Firmowid.Gettext,
               "After corrections, the seller owes you %{amount}. Firmowid looks for the refund among the incoming transfers.",
               amount: Money.new!("PLN", "50.00")
             )
           )
  end

  test "without a bank a refund is confirmed, not marked as paid", %{conn: conn} do
    admin = admin_fixture()

    correction =
      cost_invoice_fixture!(admin, %{invoice_type: :kor, amount: Money.new!("PLN", "200.00")})

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/kosztowe/#{correction.id}")

    view
    |> element("#invoice-payment button", gettext_text("Confirm the refund"))
    |> render_click()

    assert has_element?(
             view,
             "#invoice-payment[data-state=skipped]",
             gettext_text("Refund settled")
           )

    refute has_element?(view, "#invoice-show", gettext_text("Paid outside the bank"))
    refute has_element?(view, "#invoice-show", gettext_text("Mark as paid"))
  end

  test "offers deletion only to a member who may delete the invoice", %{conn: conn} do
    admin = admin_fixture()
    invoice = cost_invoice_fixture!(admin)
    accountant = user_in_org_fixture(admin.member.organization_id, %{role: :accountant})
    delete_button = "button[phx-click*='delete-invoice-modal']"

    {:ok, admin_view, _html} = conn |> log_in_user(admin) |> live(~p"/kosztowe/#{invoice.id}")
    assert has_element?(admin_view, delete_button)

    {:ok, accountant_view, _html} =
      build_conn() |> log_in_user(accountant) |> live(~p"/kosztowe/#{invoice.id}")

    assert has_element?(accountant_view, "button", "Oznacz jako opłaconą")
    refute has_element?(accountant_view, delete_button)
  end

  test "preserves transaction return context for back navigation", %{conn: conn} do
    admin = admin_fixture()
    invoice = cost_invoice_fixture!(admin)
    conn = log_in_user(conn, admin)

    origin_return_to =
      Navigation.return_to_path("/fakturowanie?miesiac=2026-01-15&filtr=faktury")

    transaction_return_to = Navigation.transaction_show_path("tx-123", origin_return_to)

    {:ok, _view, html} =
      live(conn, Navigation.cost_invoice_show_path(invoice, transaction_return_to))

    assert html =~ ~s(href="#{transaction_return_to}")
  end

  test "a settled cost offers the next older unmatched one and keeps the way back to the list", %{
    conn: conn
  } do
    admin = admin_fixture()
    _newest = cost_invoice_fixture!(admin, %{issue_date: ~D[2026-01-20]})
    middle = cost_invoice_fixture!(admin, %{issue_date: ~D[2026-01-15]})
    _skipped = cost_invoice_fixture!(admin, %{issue_date: ~D[2026-01-12], skip_invoicing: true})
    oldest = cost_invoice_fixture!(admin, %{issue_date: ~D[2026-01-10]})
    matching_transaction_fixture!(admin, middle)
    conn = log_in_user(conn, admin)
    return_to = Navigation.return_to_path("/fakturowanie?miesiac=2026-01-15&filtr=faktury")

    {:ok, view, _html} = live(conn, Navigation.cost_invoice_show_path(middle, return_to))

    refute has_element?(view, "#toast-group a")

    view |> element("button[phx-click='connect']") |> render_click()

    {:ok, oldest_view, _html} =
      view
      |> element("#toast-group a")
      |> render_click()
      |> follow_redirect(conn, Navigation.cost_invoice_show_path(oldest, return_to))

    oldest_view |> element("button[phx-click='toggle-invoicing']") |> render_click()

    assert has_element?(oldest_view, "[data-state='skipped']")
    refute has_element?(oldest_view, "#toast-group a")
  end

  test "renders an editable internal note and saves changes", %{conn: conn} do
    admin = admin_fixture()
    invoice = cost_invoice_fixture!(admin)
    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/kosztowe/#{invoice.id}")

    assert has_element?(view, "#internal-note-input:not([readonly])")

    view
    |> form("#internal-note-form", %{"internal_note" => "Notatka zespołu"})
    |> render_change()

    updated_invoice = Invoicing.get_cost_invoice!(invoice.id, scope: scope_for(admin))
    assert updated_invoice.internal_note == "Notatka zespołu"
  end

  describe "a new account of a known seller" do
    @known_account "61109010140000071219812874"
    @other_account "27114020040000300201355387"

    test "is announced with the account and date of the previous invoice, also where it is copied",
         %{conn: conn} do
      admin = admin_fixture()
      seller_invoice!(admin, ~D[2025-11-10], "PL27 1140 2004 0000 3002 0135 5387")
      seller_invoice!(admin, ~D[2025-12-10], @known_account, seller_nip: "PL 123-456-32-18")
      invoice = seller_invoice!(admin, ~D[2026-01-10], "50102013300000210201234567")

      {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/kosztowe/#{invoice.id}")

      for id <- ~w(new-seller-account bank-transfer-account-warning) do
        notice =
          view |> element("##{id}") |> render() |> LazyHTML.from_fragment() |> LazyHTML.text()

        notice = String.replace(notice, ~r/\s/, "")

        assert notice =~ "50102013300000210201234567"
        assert notice =~ "61109010140000071219812874"
        assert notice =~ "10.12.2025"
      end
    end

    test "comes back with its badge when a skipped invoice waits for payment again", %{conn: conn} do
      admin = admin_fixture()
      seller_invoice!(admin, ~D[2025-12-10], @known_account)
      invoice = seller_invoice!(admin, ~D[2026-01-10], @other_account)
      {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/kosztowe/#{invoice.id}")

      for shown? <- [true, false, true] do
        assert has_element?(view, "#new-seller-account") == shown?
        assert has_element?(view, "#invoice-account-badge") == shown?
        render_click(view, "toggle-invoicing")
      end
    end

    test "says nothing when there is nothing to compare or nothing new", %{conn: conn} do
      admin = admin_fixture()
      foreign_admin = admin_fixture()
      conn = log_in_user(conn, admin)

      seller_invoice!(foreign_admin, ~D[2025-10-10], @other_account)
      first = seller_invoice!(admin, ~D[2025-11-10], @known_account)
      same = seller_invoice!(admin, ~D[2025-12-10], "PL61 1090 1014 0000 0712 1981 2874")
      seller_invoice!(admin, ~D[2025-12-15], @other_account)
      returning = seller_invoice!(admin, ~D[2026-01-05], @known_account)

      settled =
        seller_invoice!(admin, ~D[2026-01-15], "50102013300000210201234567", skip_invoicing: true)

      by_card =
        seller_invoice!(admin, ~D[2026-01-16], "37114020040000000012345678", payment_method: :card)

      for invoice <- [first, same, returning, settled, by_card] do
        {:ok, view, _html} = live(conn, ~p"/kosztowe/#{invoice.id}")
        refute has_element?(view, "#new-seller-account")
      end
    end

    defp seller_invoice!(admin, issue_date, account_number, overrides \\ []) do
      cost_invoice_fixture!(
        admin,
        Enum.into(overrides, %{
          seller_nip: "1234563218",
          issue_date: issue_date,
          account_number: account_number
        })
      )
    end
  end

  defp cost_invoice_fixture!(admin, overrides \\ %{}) do
    Ash.Seed.seed!(
      CostInvoice,
      Map.merge(
        %{
          seller: "Supplier Sp. z o.o.",
          seller_display_name: "Supplier Sp. z o.o.",
          invoice_identifier: "CI/SHOW/#{System.unique_integer([:positive])}",
          description: "Cost invoice show test",
          sale_date: ~D[2026-01-10],
          issue_date: ~D[2026-01-10],
          due_date: ~D[2026-01-24],
          amount: Money.new!("PLN", Decimal.new("-100.00")),
          skip_invoicing: false,
          organization_id: admin.member.organization_id
        },
        overrides
      )
    )
  end

  defp gettext_text(msgid), do: Gettext.gettext(Firmowid.Gettext, msgid)

  # With its document stored, the page does not ask KSeF for it.
  defp stored_document!(admin) do
    Ash.Seed.seed!(Blob, %{
      organization_id: admin.member.organization_id,
      blob_path: "#{admin.member.organization_id}/invoice.pdf",
      blob_checksum: String.duplicate("0", 64),
      original_filename: "invoice.pdf"
    })
  end

  defp matching_transaction_fixture!(admin, invoice) do
    Ash.Seed.seed!(Transaction, %{
      transaction_id: "TX-COST-SHOW-#{System.unique_integer([:positive])}",
      internal_transaction_id: "INT-TX-COST-SHOW-#{System.unique_integer([:positive])}",
      creditor_name: invoice.seller_display_name,
      creditor_account: "PL02114020040000300201355387",
      debtor_name: "Our Company",
      debtor_account: "PL61109010140000071219812874",
      amount: invoice.amount,
      booking_date: invoice.issue_date,
      value_date: invoice.issue_date,
      remittance_information_unstructured: "Supplier payment January",
      bank_account_id: bank_account_fixture!(admin).id,
      organization_id: admin.member.organization_id
    })
  end

  defp scope_for(user) do
    %Scope{actor: user, tenant: user.member.organization_id}
  end
end
