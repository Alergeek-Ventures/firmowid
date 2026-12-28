defmodule FirmowidWeb.Invoicing.ProFormas.ProFormasTest do
  @moduledoc false
  use FirmowidWeb.ConnCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.Test.Support.SalesInvoiceEmailTestHelpers
  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions

  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.WizardState
  alias Firmowid.Invoicing.Workers.ProFormaEmailWorker
  alias Firmowid.InvoicingFixtures
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  setup_all do
    configure_test_adapters()
  end

  # Gotenberg is not available in CI, so rendering is stubbed with a fixed PDF body.
  setup do
    config = Application.fetch_env!(:firmowid, :gotenberg)
    Application.put_env(:firmowid, :gotenberg, Keyword.put(config, :plug, {Req.Test, :gotenberg}))
    on_exit(fn -> Application.put_env(:firmowid, :gotenberg, config) end)

    Req.Test.stub(:gotenberg, &Plug.Conn.send_resp(&1, 200, "%PDF-1.4"))
  end

  test "a pro forma is issued, emailed as a PDF, and turned into one VAT invoice", %{
    conn: conn
  } do
    Oban.Testing.with_testing_mode(:manual, fn ->
      admin = admin_fixture()
      scope = scope_for(admin)
      counterparty = valid_counterparty_fixture!(admin)
      draft = pro_forma_draft!(admin, counterparty)
      conn = log_in_user(conn, admin)
      due_date = Date.add(LocalDate.today(), 7)

      {:ok, view, _html} = live(conn, ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=3")
      refute has_element?(view, "#invoice-payment-form [name='form[sale_date]']")

      view
      |> form("#invoice-payment-form", %{
        "form" => %{"due_date" => Date.to_iso8601(due_date), "payment_method" => "cash"}
      })
      |> render_submit()

      view |> element("#pro-forma-email-form") |> render_change(%{"should_send_emails" => "true"})
      view |> element("#issue-pro-forma-button") |> render_click()

      assert [pro_forma] = Invoicing.list_pro_formas!(scope: scope)
      assert_redirect(view, ~p"/pro-forma/#{pro_forma.id}")
      assert pro_forma.number == "PF/1/#{LocalDate.today().year}"
      assert Money.equal?(pro_forma.amount, Money.new(:PLN, "1230.00"))

      # It is no sale, so nothing reaches the invoices, and KSeF takes only those.
      assert [] = Invoicing.list_sales_invoices!(scope: scope)

      # The accounts' own e-mails.
      drain_emails()
      assert :ok = perform_email_job(pro_forma)

      assert_email_sent(fn email ->
        assert [{_name, recipient}] = email.to
        assert recipient == counterparty.email
        assert [%{content_type: "application/pdf"}] = email.attachments
      end)

      {:ok, page, _html} = live(conn, ~p"/pro-forma/#{pro_forma.id}")
      assert has_element?(page, "#pro-forma-email-status", counterparty.email)

      page |> element("#create-invoice-from-pro-forma") |> render_click()
      {wizard_path, _flash} = assert_redirect(page)
      {:ok, second_wizard} = WizardState.create_from_pro_forma(pro_forma.id, scope: scope)

      # The invoice exists only once it is issued.
      assert [] = Invoicing.list_sales_invoices!(scope: scope)

      InvoicingFixtures.connect_ksef!(scope.tenant)
      {:ok, wizard, _html} = live(conn, wizard_path)
      assert has_element?(wizard, "#show-pro-forma", pro_forma.number)
      assert has_element?(wizard, "#confirm-invoice-button:not([disabled])")
      issue_wizard!(wizard_path, "FV/1/2026", scope)

      assert [invoice] =
               Invoicing.list_sales_invoices!(
                 scope: scope,
                 load: [:amount_due, :sales_invoice_items]
               )

      assert invoice.ksef_invoice_kind == :vat
      assert invoice.invoice_number == "FV/1/2026"
      assert invoice.sale_date == LocalDate.today()
      assert invoice.due_date == due_date
      assert [%{name: "Wynajem sprzętu"}] = invoice.sales_invoice_items
      assert Money.equal?(invoice.amount_due, pro_forma.amount)

      # A second wizard, opened before the invoice was issued, issues nothing.
      assert {:error, _already_created} =
               WizardState.issue(second_wizard.id, %{invoice_number: "FV/99/2026"}, scope: scope)

      assert {:error, _already_created} =
               WizardState.create_from_pro_forma(pro_forma.id, scope: scope)

      assert [_only_one] = Invoicing.list_sales_invoices!(scope: scope)

      assert :ok = Invoicing.destroy_pro_forma(pro_forma, scope: scope)
      assert [_kept] = Invoicing.list_sales_invoices!(scope: scope)
    end)
  end

  test "a pro forma stands on the invoice list, and its invoice takes the date of the transfer that paid it",
       %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)
    {:ok, pro_forma} = issue(admin, "PF/1/2026")
    paid_on = Date.add(LocalDate.today(), -3)

    transaction =
      Ash.Seed.seed!(Transaction, %{
        bank_account_id: bank_account_fixture!(admin).id,
        organization_id: scope.tenant,
        amount: Money.new!(:PLN, "1230.00"),
        booking_date: paid_on,
        value_date: paid_on,
        debtor_name: "Jan Kowalski",
        remittance_information_unstructured: "PF/1/2026"
      })

    conn = log_in_user(conn, admin)
    {:ok, list, _html} = live(conn, ~p"/fakturowanie?filtr=faktury")
    render_async(list)
    assert has_element?(list, "#status-#{pro_forma.id}")

    {:ok, page, _html} = live(conn, ~p"/pro-forma/#{pro_forma.id}")
    page |> element("#potential-transaction-#{transaction.id} button") |> render_click()
    {wizard_path, _flash} = assert_redirect(page)

    # Leaving the wizard leaves both the pro forma and the transfer free.
    assert [_pending] = Finances.list_transactions!(%{reconciliation: :pending}, scope: scope)

    InvoicingFixtures.connect_ksef!(scope.tenant)

    # Manual mode keeps the queued KSeF job from running against the API. It covers only this
    # process, so the invoice is issued here instead of with the wizard's button.
    Oban.Testing.with_testing_mode(:manual, fn ->
      issue_wizard!(wizard_path, "FV/1/2026", scope)
    end)

    assert [invoice] =
             Invoicing.list_sales_invoices!(
               scope: scope,
               load: [:transactions, :reconciliation_status]
             )

    assert invoice.sale_date == paid_on
    assert invoice.reconciliation_status == :matched
    assert [%{id: linked_id}] = invoice.transactions
    assert linked_id == transaction.id

    {:ok, invoice_page, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")
    assert has_element?(invoice_page, "#show-pro-forma")

    # The invoice's row carries the pro forma from now on.
    {:ok, list, _html} = live(conn, ~p"/fakturowanie?filtr=faktury")
    render_async(list)
    refute has_element?(list, "#status-#{pro_forma.id}")
    list |> element("##{invoice.id}-toggle") |> render_click()
    assert has_element?(list, "#status-#{pro_forma.id}")
  end

  test "a transfer matched while the wizard was open does not pay the pro forma's invoice as well",
       %{conn: conn} do
    admin = admin_fixture()
    scope = scope_for(admin)
    {:ok, pro_forma} = issue(admin, "PF/1/2026")
    today = LocalDate.today()

    transaction =
      Ash.Seed.seed!(Transaction, %{
        bank_account_id: bank_account_fixture!(admin).id,
        organization_id: scope.tenant,
        amount: Money.new!(:PLN, "1230.00"),
        booking_date: today,
        value_date: today,
        debtor_name: "Jan Kowalski",
        remittance_information_unstructured: "PF/1/2026"
      })

    {:ok, page, _html} = conn |> log_in_user(admin) |> live(~p"/pro-forma/#{pro_forma.id}")
    page |> element("#potential-transaction-#{transaction.id} button") |> render_click()
    {wizard_path, _flash} = assert_redirect(page)

    other =
      InvoicingFixtures.seed_sales_invoice!(
        %{
          invoice_number: "FV/7/2026",
          issue_date: today,
          sale_date: today,
          due_date: today,
          currency: "PLN",
          buyer_full_name: "Jan Kowalski"
        },
        scope: scope
      )

    Invoicing.connect_sales_invoice_transactions!(other, [transaction.id], scope: scope)
    InvoicingFixtures.connect_ksef!(scope.tenant)

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert {:error, %Ash.Error.Invalid{errors: [%{field: :transaction_id, message: message}]}} =
               WizardState.issue(wizard_id(wizard_path), %{invoice_number: "FV/1/2026"}, scope: scope)

      assert message =~ "has been matched or skipped in the meantime"
    end)

    assert [%{id: only_id}] = Invoicing.list_sales_invoices!(scope: scope)
    assert only_id == other.id
  end

  test "a number is used once in a company, and the next one follows it", %{conn: _conn} do
    admin = admin_fixture()
    other_admin = admin_fixture()

    assert {:ok, _pro_forma} = issue(admin, "PF/7/2026")
    assert {:error, _taken} = issue(admin, "PF/7/2026")
    assert {:ok, _pro_forma} = issue(other_admin, "PF/7/2026")

    assert Invoicing.next_pro_forma_number(~D[2026-12-22], scope: scope_for(admin)) == "PF/8/2026"
  end

  test "suggested numbers name the pro forma and continue the sequences in use", %{conn: _conn} do
    admin = admin_fixture()
    scope = scope_for(admin)

    admin.member.organization_id
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{name: "Acme Consulting sp. z o.o."})

    {:ok, _pro_forma} = issue(admin, "PF/AC/1/2026")
    {:ok, _pro_forma} = issue(admin, "04/12/2026/B")

    assert Invoicing.get_next_pro_forma_numbers_for_series(~D[2026-12-22], scope: scope) == [
             "05/12/2026/B",
             "PF/AC/2/2026",
             "PF/1/2026",
             "PROFORMA/1/2026",
             "01/12/2026/PF"
           ]
  end

  test "other companies and employees do not see a pro forma, and the invoicing role only reads it",
       %{conn: conn} do
    admin = admin_fixture()
    {:ok, pro_forma} = issue(admin, "PF/1/2026")
    organization_id = admin.member.organization_id
    stranger = admin_fixture()
    employee = user_in_org_fixture(organization_id, %{role: :employee})
    reader = user_in_org_fixture(organization_id, %{role: :invoicing})

    for user <- [stranger, employee] do
      user_conn = log_in_user(conn, user)
      assert {:error, _not_found} = Invoicing.get_pro_forma(pro_forma.id, scope: scope_for(user))
      assert user_conn |> get(~p"/pro-forma/#{pro_forma.id}/pobierz") |> response(404)
    end

    {:ok, page, _html} = conn |> log_in_user(reader) |> live(~p"/pro-forma/#{pro_forma.id}")
    refute has_element?(page, "#create-invoice-from-pro-forma")
    refute has_element?(page, "#send-pro-forma")
    refute has_element?(page, "#delete-pro-forma")

    assert {:error, _forbidden} =
             WizardState.create_from_pro_forma(pro_forma.id, scope: scope_for(reader))

    assert {:error, _forbidden} = Invoicing.destroy_pro_forma(pro_forma, scope: scope_for(reader))
  end

  defp issue_wizard!(wizard_path, number, scope) do
    assert %SalesInvoice{invoice_number: ^number} =
             WizardState.issue!(wizard_id(wizard_path), %{invoice_number: number}, scope: scope)
  end

  defp wizard_id(wizard_path) do
    %{"szkic_kreatora" => wizard_id, "krok" => "4"} =
      wizard_path |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

    wizard_id
  end

  defp scope_for(user), do: %Scope{actor: user, tenant: user.member.organization_id}

  defp drain_emails do
    receive do
      {:email, _email} -> drain_emails()
    after
      0 -> :ok
    end
  end

  defp perform_email_job(pro_forma) do
    Oban.Testing.perform_job(
      ProFormaEmailWorker,
      %{"organization_id" => pro_forma.organization_id, "pro_forma_invoice_id" => pro_forma.id},
      repo: Firmowid.Repo,
      prefix: "oban"
    )
  end

  defp issue(admin, number) do
    scope = scope_for(admin)

    draft =
      admin
      |> pro_forma_draft!(valid_counterparty_fixture!(admin))
      |> WizardState.update_payment!(
        %{due_date: Date.add(LocalDate.today(), 7), payment_method: :cash},
        scope: scope
      )

    WizardState.issue_pro_forma(draft.id, number, %{}, scope: scope)
  end

  defp pro_forma_draft!(admin, counterparty) do
    scope = scope_for(admin)

    admin.member.organization_id
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{address: "ul. Organizacyjna 1, Warszawa"})

    %{organization_id: admin.member.organization_id, ksef_invoice_kind: :pro_forma}
    |> WizardState.create!(scope: scope)
    |> WizardState.update_counterparty!(
      %{
        counterparty_id: counterparty.id,
        buyer_type: :individual,
        buyer_given_name: "Jan",
        buyer_surname: "Kowalski",
        buyer_pesel: "44051401359",
        buyer_address: "ul. Testowa 1",
        buyer_country: "PL"
      },
      scope: scope
    )
    |> WizardState.update_items!(
      %{
        currency: "PLN",
        items: [
          %{
            index: 0,
            name: "Wynajem sprzętu",
            quantity: Decimal.new(1),
            unit: "szt.",
            unit_price: Decimal.new(1000),
            vat_rate: "23"
          }
        ]
      },
      scope: scope
    )
  end
end
