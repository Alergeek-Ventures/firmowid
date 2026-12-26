defmodule FirmowidWeb.Api.Controllers.ToolsTest do
  use FirmowidWeb.ConnCase, async: true
  use Oban.Testing, repo: Firmowid.Repo, prefix: "oban"

  import Firmowid.AccountsFixtures

  alias Firmowid.AiTools
  alias Firmowid.Core
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.FinancesFixtures
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.NumberFormat
  alias Firmowid.Invoicing.StripePayment
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Ksef.Workers.SubmissionWorker
  alias Firmowid.LocalDate

  require Ash.Query

  setup %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id

    organization_id
    |> Core.get_organization!(actor: admin, tenant: organization_id)
    |> Ash.Seed.update!(%{address: "ul. Testowa 1, 00-001 Warszawa"})

    InvoicingFixtures.connect_ksef!(organization_id)

    %{conn: with_key(conn, admin, :accountant), admin: admin, organization_id: organization_id}
  end

  defp with_key(conn, admin, role) do
    key =
      Core.create_company_api_key!(%{name: "Sklep", role: role},
        actor: admin,
        tenant: admin.member.organization_id
      )

    conn
    |> put_req_header("authorization", "Bearer " <> key.__metadata__.plaintext_api_key)
    |> put_req_header("content-type", "application/json")
  end

  defp call(conn, tool, arguments), do: post(conn, "/api/v1/#{tool}", Jason.encode!(arguments))

  # Issuance queues the KSeF submission; it stays queued instead of reaching KSeF.
  defp issue(conn, attributes) do
    Oban.Testing.with_testing_mode(:manual, fn ->
      call(conn, :issue_sales_invoice_from_api, %{input: attributes})
    end)
  end

  defp paid_order(overrides \\ %{}) do
    Map.merge(
      %{
        external_id: "order-#{System.unique_integer([:positive])}",
        buyer_type: "individual",
        buyer_given_name: "Anna",
        buyer_surname: "Nowak",
        buyer_address: "ul. Polna 1, 00-001 Warszawa",
        buyer_email: "anna@example.com",
        items: [
          %{name: "Kubek", quantity: "2", unit: "szt.", unit_price: "49.00", vat_rate: "23"}
        ],
        paid_on: Date.to_iso8601(LocalDate.today()),
        payment_method: "card"
      },
      overrides
    )
  end

  defp invoice(%{"id" => id}, admin) do
    Invoicing.get_sales_invoice!(id, actor: admin, tenant: admin.member.organization_id)
  end

  describe "issue_sales_invoice_from_api" do
    test "issues a paid invoice for an individual buyer", %{conn: conn, admin: admin} do
      today = LocalDate.today()
      response = conn |> issue(paid_order(%{external_id: "order-1"})) |> json_response(200)

      assert %{
               "external_id" => "order-1",
               "paid_on" => paid_on,
               "amount" => %{"amount" => "120.54", "currency" => "PLN"},
               "ksef_submission_status" => "submitting"
             } = response

      assert paid_on == Date.to_iso8601(today)

      invoice = invoice(response, admin)

      assert invoice.invoice_number ==
               NumberFormat.number(NumberFormat.standard(:monthly), 1, today)

      assert invoice.buyer_type == :individual
      assert invoice.paid_on == today
      assert invoice.sale_date == today
      assert is_nil(invoice.due_date)
      refute invoice.should_send_emails

      # Paid on issue, the invoice expects its payment, dated `paid_on`, and counts as matched.
      scope = Firmowid.Scope.new!(admin, admin.member.organization_id)
      assert [%{date: ^today}] = Firmowid.Finances.list_expected_transactions!(scope: scope)

      assert %{reconciliation_status: :matched} =
               Ash.load!(invoice, [:reconciliation_status], scope: scope)
    end

    test "issues an invoice a company still has to pay", %{conn: conn, admin: admin} do
      due_date = Date.shift(LocalDate.today(), day: 14)

      response =
        conn
        |> issue(
          paid_order(%{
            buyer_type: "company",
            buyer_full_name: "Acme Sp. z o.o.",
            buyer_id: "1111111111",
            paid_on: nil,
            due_date: Date.to_iso8601(due_date),
            payment_method: "transfer",
            seller_account_number: "61109010140000071219812874",
            should_send_emails: true
          })
        )
        |> json_response(200)

      invoice = invoice(response, admin)
      assert invoice.buyer_type == :company
      assert invoice.due_date == due_date
      assert is_nil(invoice.paid_on)
      assert invoice.should_send_emails
    end

    test "issues a company abroad a reverse-charge invoice, unless the order states another rate",
         %{
           conn: conn,
           admin: admin
         } do
      for {country, tax_id, stated_rate, rate, reverse_charge?} <- [
            {"DE", "123456789", nil, "np II", true},
            {"de", "123456789", "np II", "np II", true},
            {"CH", "CHE123456789", nil, "np I", true},
            {"DE", "123456789", "23", "23", false}
          ] do
        item = %{name: "Hosting", quantity: "1", unit: "szt.", unit_price: "100.00"}

        response =
          conn
          |> issue(
            paid_order(%{
              buyer_type: "company",
              buyer_full_name: "Acme GmbH",
              buyer_id: tax_id,
              buyer_country: country,
              items: [if(stated_rate, do: Map.put(item, :vat_rate, stated_rate), else: item)]
            })
          )
          |> json_response(200)

        invoice =
          response
          |> invoice(admin)
          |> Ash.load!(:sales_invoice_items, actor: admin, tenant: admin.member.organization_id)

        assert [%{vat_rate: ^rate}] = invoice.sales_invoice_items
        assert invoice.is_reverse_charge == reverse_charge?
      end
    end

    test "returns the order's invoice instead of issuing a second one", %{
      conn: conn,
      admin: admin,
      organization_id: organization_id
    } do
      order = paid_order()

      first = conn |> issue(order) |> json_response(200)
      second = conn |> issue(order) |> json_response(200)

      assert second["id"] == first["id"]
      assert second["ksef_submission_status"] == "submitting"

      assert [_one] =
               SalesInvoice
               |> Ash.Query.filter(external_id == ^order.external_id)
               |> Ash.read!(actor: admin, tenant: organization_id)

      assert [_one] = all_enqueued(worker: SubmissionWorker)
    end

    test "numbers invoices one after another in the requested sequence", %{conn: conn} do
      year = LocalDate.today().year
      order = paid_order(%{numbering_format: "yearly", numbering_series: "SKLEP"})

      numbers =
        for _order <- 1..2 do
          response =
            issue(conn, %{order | external_id: "order-#{System.unique_integer([:positive])}"})

          json_response(response, 200)["invoice_number"]
        end

      assert numbers == ["SKLEP/1/#{year}", "SKLEP/2/#{year}"]
    end

    test "treats a lowercase country and a null numbering format like the defaults", %{
      conn: conn,
      admin: admin
    } do
      response =
        conn
        |> issue(paid_order(%{buyer_country: "pl", numbering_format: nil}))
        |> json_response(200)

      invoice = invoice(response, admin)
      assert invoice.buyer_country == "PL"
      assert invoice.invoice_type == :poland

      assert invoice.invoice_number ==
               NumberFormat.number(NumberFormat.standard(:monthly), 1, LocalDate.today())
    end

    test "rejects an incomplete invoice with the field at fault", %{conn: conn} do
      response = conn |> issue(Map.delete(paid_order(), :buyer_address)) |> json_response(422)

      assert %{"error" => "operation_failed", "message" => "buyer_address: is required"} =
               response
    end
  end

  test "reads only the key's company's invoices", %{conn: conn} do
    %{"id" => id} = conn |> issue(paid_order()) |> json_response(200)
    assert %{"id" => ^id} = conn |> call(:get_sales_invoice, %{id: id}) |> json_response(200)

    other_admin = admin_fixture()

    other_invoice =
      InvoicingFixtures.seed_sales_invoice!(%{},
        scope: %Firmowid.Scope{actor: other_admin, tenant: other_admin.member.organization_id}
      )

    assert conn |> call(:get_sales_invoice, %{id: other_invoice.id}) |> json_response(422)
  end

  test "reads a cost invoice with its lines and correction, never to an employee or another company",
       %{
         conn: conn,
         admin: admin,
         organization_id: organization_id
       } do
    cost = %{
      organization_id: organization_id,
      seller: "Acme Sp. z o.o.",
      issue_date: ~D[2026-01-05]
    }

    invoice =
      Ash.Seed.seed!(
        CostInvoice,
        Map.merge(cost, %{
          ksef_number: "KSEF-1",
          amount: Money.new!(:PLN, -123),
          vat_amount: 23,
          account_number: "PL11",
          items_list: [%{"name" => "Papier", "quantity" => 10, "price" => 10}]
        })
      )

    Ash.Seed.seed!(
      CostInvoice,
      Map.merge(cost, %{
        invoice_type: :kor,
        invoice_identifier: "KOR/1",
        original_invoice_ksef_number: "KSEF-1",
        ksef_permanent_storage_date: ~N[2026-01-10 12:00:00],
        amount: Money.new!(:PLN, 23),
        account_number: "PL22"
      })
    )

    assert %{
             "items_list" => [%{"name" => "Papier"}],
             "vat_amount" => "23",
             "effective_amount" => %{"amount" => "-100"},
             "effective_account_number" => "PL22",
             "reconciliation_status" => "pending",
             "correction_invoices" => [%{"invoice_identifier" => "KOR/1"}]
           } = conn |> call(:get_cost_invoice, %{id: invoice.id}) |> json_response(200)

    employee = with_key(build_conn(), admin, :employee)
    assert employee |> call(:get_cost_invoice, %{id: invoice.id}) |> json_response(403)

    other_company = with_key(build_conn(), admin_fixture(), :accountant)
    assert other_company |> call(:get_cost_invoice, %{id: invoice.id}) |> json_response(422)
  end

  test "a company key lists the missing invoices", %{conn: conn, organization_id: organization_id} do
    account = FinancesFixtures.bank_account_fixture_for_organization!(organization_id)
    paid_on = Date.shift(LocalDate.today(), month: -3)

    Ash.Seed.seed!(Transaction, %{
      organization_id: organization_id,
      bank_account_id: account.id,
      amount: Money.new!(:PLN, "-100.00"),
      creditor_name: "Drukarnia Wzór",
      booking_date: paid_on,
      value_date: paid_on
    })

    assert %{"count" => 1, "payees" => [%{"payee" => "Drukarnia Wzór"}]} =
             conn |> call(:list_missing_invoices, %{}) |> json_response(200)
  end

  test "a company key lists the payments to confirm", %{
    conn: conn,
    organization_id: organization_id
  } do
    account = FinancesFixtures.bank_account_fixture_for_organization!(organization_id)
    day = Date.shift(LocalDate.today(), month: -2)
    shared = %{organization_id: organization_id, amount: Money.new!(:PLN, "-1230.00")}

    Ash.Seed.seed!(
      CostInvoice,
      Map.merge(shared, %{
        invoice_identifier: "FV/7/2026",
        issue_date: day,
        due_date: day,
        seller: "Drukarnia Wzór",
        seller_display_name: "Drukarnia Wzór"
      })
    )

    Ash.Seed.seed!(
      Transaction,
      Map.merge(shared, %{
        bank_account_id: account.id,
        creditor_name: "Drukarnia Wzór",
        remittance_information_unstructured: "FV/7/2026",
        booking_date: day,
        value_date: day
      })
    )

    assert %{"count" => 1, "proposals" => [%{"invoice_number" => "FV/7/2026"}]} =
             conn |> call(:list_payment_proposals, %{}) |> json_response(200)
  end

  test "a company key matches transfers to invoices and expected payments", %{
    conn: conn,
    admin: admin,
    organization_id: organization_id
  } do
    account = FinancesFixtures.bank_account_fixture_for_organization!(organization_id)
    day = LocalDate.today()

    transfer = fn amount, attributes ->
      Ash.Seed.seed!(
        Transaction,
        Map.merge(attributes, %{
          organization_id: organization_id,
          bank_account_id: account.id,
          amount: Money.new!(:PLN, amount),
          booking_date: day,
          value_date: day
        })
      ).id
    end

    cost =
      Ash.Seed.seed!(CostInvoice, %{
        organization_id: organization_id,
        amount: Money.new!(:PLN, "-1230.00"),
        invoice_identifier: "FV/7/2026",
        issue_date: day,
        due_date: day,
        seller: "Drukarnia Wzór",
        seller_display_name: "Drukarnia Wzór"
      }).id

    unpaid_order =
      paid_order(%{
        paid_on: nil,
        due_date: Date.to_iso8601(LocalDate.today()),
        seller_account_number: "61109010140000071219812874"
      })

    %{"id" => sale} = conn |> issue(unpaid_order) |> json_response(200)

    expected =
      Ash.Seed.seed!(ExpectedTransaction, %{
        organization_id: organization_id,
        amount: Money.new!(:PLN, "-500.00"),
        date: day,
        description: "Czynsz"
      }).id

    paid_cost =
      transfer.("-1230.00", %{
        creditor_name: "Drukarnia Wzór",
        remittance_information_unstructured: "FV/7/2026"
      })

    paid_sale = transfer.("120.54", %{debtor_name: "Anna Nowak"})
    rent = transfer.("-500.00", %{creditor_name: "Zarządca Wzór"})

    # The invoicing role reads the suggestions, but connects nothing.
    view_only = with_key(build_conn(), admin, :invoicing)

    for key <- [conn, view_only] do
      assert [%{"invoice_id" => ^cost}] =
               key
               |> call(:suggest_transaction_invoices, %{input: %{transaction_id: paid_cost}})
               |> json_response(200)

      assert [%{"transaction_id" => ^paid_cost, "connected" => false}] =
               key
               |> call(:suggest_cost_invoice_transactions, %{input: %{invoice_id: cost}})
               |> json_response(200)

      assert [%{"transaction_id" => ^paid_sale}] =
               key
               |> call(:suggest_sales_invoice_transactions, %{input: %{invoice_id: sale}})
               |> json_response(200)
    end

    for {connect, disconnect, id, transaction_id} <- [
          {:connect_cost_invoice_transactions, :disconnect_cost_invoice_transactions, cost, paid_cost},
          {:connect_sales_invoice_transactions, :disconnect_sales_invoice_transactions, sale, paid_sale},
          {:connect_expected_transaction_transactions, :disconnect_expected_transaction_transactions, expected, rent}
        ] do
      arguments = %{id: id, input: %{transaction_ids: [transaction_id]}}

      assert view_only |> call(connect, arguments) |> json_response(403)

      assert %{"transactions" => [%{"id" => ^transaction_id}]} =
               conn |> call(connect, arguments) |> json_response(200)

      assert %{"transactions" => []} = conn |> call(disconnect, arguments) |> json_response(200)
    end
  end

  test "a company key is refused the tools that read salary rates, whatever its role", %{
    admin: admin
  } do
    admin_key = with_key(build_conn(), admin, :admin)

    for tool <- [
          :list_monthly_salaries,
          :suggest_transaction_salaries,
          :connect_transaction_salary
        ] do
      assert %{"error" => "forbidden"} = admin_key |> call(tool, %{}) |> json_response(403)
    end
  end

  test "a company key has its role's permissions", %{conn: conn, admin: admin} do
    %{"id" => id} = conn |> issue(paid_order()) |> json_response(200)

    # The invoicing role only views invoices.
    view_only = with_key(build_conn(), admin, :invoicing)

    assert %{"id" => ^id} = view_only |> call(:get_sales_invoice, %{id: id}) |> json_response(200)
    assert %{"error" => "forbidden"} = view_only |> issue(paid_order()) |> json_response(403)
  end

  describe "get_stripe_payment" do
    test "tells an admin key what became of its company's payment, never of another company's", %{
      conn: conn,
      admin: admin,
      organization_id: organization_id
    } do
      %{"id" => invoice_id, "invoice_number" => number} =
        conn |> issue(paid_order()) |> json_response(200)

      # A Stripe payment's invoice takes the payment's id.
      stripe_payment!(organization_id, "pi_invoiced", status: :invoiced, id: invoice_id)

      stripe_payment!(organization_id, "pi_failed",
        status: :failed,
        error: "the invoice adds up to 1.00, Stripe took 2.00"
      )

      # The same payment intent can be recorded by two companies connected to one Stripe account.
      other_organization_id = admin_fixture().member.organization_id
      stripe_payment!(other_organization_id, "pi_invoiced", status: :skipped)
      stripe_payment!(other_organization_id, "pi_other", status: :invoiced)

      admin_key = with_key(build_conn(), admin, :admin)

      assert %{
               "payment_intent_id" => "pi_invoiced",
               "status" => "invoiced",
               "sales_invoice" => %{
                 "id" => ^invoice_id,
                 "invoice_number" => ^number,
                 "ksef_submission_status" => "submitting"
               }
             } =
               admin_key
               |> call(:get_stripe_payment, %{payment_intent_id: "pi_invoiced"})
               |> json_response(200)

      assert %{"status" => "failed", "error" => "the invoice adds up to 1.00, Stripe took 2.00"} =
               admin_key
               |> call(:get_stripe_payment, %{payment_intent_id: "pi_failed"})
               |> json_response(200)

      assert admin_key
             |> call(:get_stripe_payment, %{payment_intent_id: "pi_other"})
             |> json_response(422)
    end

    test "is not answered for a key without the admin role", %{
      conn: conn,
      admin: admin,
      organization_id: organization_id
    } do
      stripe_payment!(organization_id, "pi_failed",
        status: :failed,
        error: "Stripe did not answer"
      )

      assert %{"status" => "failed"} =
               build_conn()
               |> with_key(admin, :admin)
               |> call(:get_stripe_payment, %{payment_intent_id: "pi_failed"})
               |> json_response(200)

      assert %{"error" => "operation_failed"} =
               conn
               |> call(:get_stripe_payment, %{payment_intent_id: "pi_failed"})
               |> json_response(422)
    end
  end

  defp stripe_payment!(organization_id, payment_intent_id, attributes) do
    Ash.Seed.seed!(
      StripePayment,
      Map.merge(
        %{
          organization_id: organization_id,
          payment_intent_id: payment_intent_id,
          paid_at: DateTime.utc_now(),
          amount: Decimal.new("120.54"),
          currency: "PLN"
        },
        Map.new(attributes)
      ),
      tenant: organization_id
    )
  end

  test "describes every operation of the API in OpenAPI", %{conn: conn} do
    %{"paths" => paths} = build_conn() |> get("/api/v1/openapi.json") |> json_response(200)

    assert paths |> Map.keys() |> Enum.sort() == Enum.sort(Enum.map(AiTools.api(), &"/#{&1}"))
    assert %{"post" => %{"requestBody" => _body}} = paths["/issue_sales_invoice_from_api"]
    assert conn |> call(:no_such_tool, %{}) |> json_response(404)
  end
end
