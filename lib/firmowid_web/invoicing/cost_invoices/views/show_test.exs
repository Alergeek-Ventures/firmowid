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

  test "a part that names the invoice does not get the primary button, the exact amount does", %{
    conn: conn
  } do
    admin = admin_fixture()
    invoice = cost_invoice_fixture!(admin)

    part =
      admin
      |> matching_transaction_fixture!(invoice)
      |> Ash.Seed.update!(%{
        amount: Money.new!("PLN", "-89.00"),
        booking_date: invoice.due_date,
        remittance_information_unstructured: invoice.invoice_identifier
      })

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/kosztowe/#{invoice.id}")
    assert has_element?(view, "#potential-transaction-#{part.id} button[data-variant=outline]")

    exact = matching_transaction_fixture!(admin, invoice)
    {:ok, view, html} = conn |> log_in_user(admin) |> live(~p"/kosztowe/#{invoice.id}")

    # The part scores higher, so it stays first in the list.
    assert html =~ ~r/potential-transaction-#{part.id}.*potential-transaction-#{exact.id}/s
    assert has_element?(view, "#potential-transaction-#{part.id} button[data-variant=outline]")
    assert has_element?(view, "#potential-transaction-#{exact.id} button[data-variant=primary]")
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
             Gettext.gettext(Firmowid.Gettext, "This proposal is no longer current. The list has been refreshed.")

    refute has_element?(view, row)

    assert %{transactions: []} =
             Invoicing.get_cost_invoice!(correction.id, load: [:transactions], scope: scope)
  end

  test "tells that the refund of a correction is looked for", %{conn: conn} do
    admin = admin_fixture(%{plan: :przedsiebiorca})
    bank_account_fixture!(admin, %{gocardless_id: "account"})

    # With its document stored, the page does not ask KSeF for it.
    blob =
      Ash.Seed.seed!(Blob, %{
        organization_id: admin.member.organization_id,
        blob_path: "#{admin.member.organization_id}/refunded.pdf",
        blob_checksum: String.duplicate("0", 64),
        original_filename: "refunded.pdf"
      })

    invoice = cost_invoice_fixture!(admin, %{ksef_number: "KSEF-REFUNDED", blob_id: blob.id})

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
               "The seller owes you %{amount} back. Firmowid looks for the refund among the incoming transfers.",
               amount: Money.new!("PLN", "50.00")
             )
           )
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
