defmodule Firmowid.Invoicing.OutsideKsefTest do
  @moduledoc false
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Ash.Error.Changes.InvalidAttribute
  alias Ash.Error.Invalid
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.MonthDownloadEntries
  alias Firmowid.Invoicing.Workers.SalesInvoiceEmailWorker
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Workers.SubmissionWorker
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  # Manual mode keeps the queued jobs from running.
  setup do
    user = invoicing_admin_fixture()
    %{scope: %Scope{actor: user, tenant: user.member.organization_id}}
  end

  describe "issuing outside KSeF" do
    test "an invoice to a private person is final at once, without a KSeF connection", %{
      scope: scope
    } do
      input = consumer(%{buyer_email: "anna@example.com", should_send_emails: true})
      assert {:ok, invoice} = manual(fn -> issue(input, scope) end)

      assert %{ksef_exemption: :consumer, ksef_number: nil, locked_at: %DateTime{}} =
               reload(invoice, scope)

      assert invoice.issue_date == LocalDate.today()

      refute_enqueued(worker: SubmissionWorker)
      assert_enqueued(worker: SalesInvoiceEmailWorker)

      # KSeF never gets it later, and its data no longer change.
      InvoicingFixtures.connect_ksef!(scope.tenant)
      assert {:error, _locked} = Ksef.submit_sales_invoice(invoice.id, scope)

      # Not even by a retried job of an earlier attempt.
      assert {:cancel, :invoice_already_submitted} =
               perform_job(
                 SubmissionWorker,
                 %{action: "submit", organization_id: scope.tenant, sales_invoice_id: invoice.id},
                 attempt: 2
               )

      assert {:error, %Invalid{}} =
               Invoicing.revise_sales_invoice_draft(invoice, %{buyer_surname: "Nowak"}, scope: scope)

      assert {:error, %Invalid{}} = Ash.destroy(invoice, scope: scope)

      # Internal data stay editable.
      assert {:ok, %{internal_note: "Paid in cash"}} =
               SalesInvoice.update_internal_note(invoice, "Paid in cash", scope: scope)
    end

    test "a private person abroad may stay outside KSeF, with their own personal number", %{
      scope: scope
    } do
      input =
        consumer(%{
          invoice_type: :foreign,
          currency: "EUR",
          buyer_country: "DE",
          buyer_id: "12345678901"
        })

      assert {:ok, %{ksef_exemption: :consumer}} = issue(input, scope)
    end

    test "nothing but a private buyer exempts an invoice", %{scope: scope} do
      abroad = %{
        invoice_type: :foreign,
        currency: "EUR",
        buyer_country: "US",
        buyer_id: "123456789"
      }

      acme = %{
        type: :company,
        full_name: "Acme Sp. z o.o.",
        tax_id: "5261040828",
        address: "ul. Polna 1, 00-001 Warszawa",
        country: "PL"
      }

      for input <- [
            company(),
            company(abroad),
            consumer(%{buyer_id: "5261040828"}),
            consumer(%{third_parties: [Map.put(acme, :role, :co_buyer)]}),
            # A branch of the buyer.
            consumer(%{third_parties: [Map.put(acme, :role, :recipient)]})
          ] do
        assert {:error, %Invalid{errors: errors}} = issue(input, scope)

        assert Enum.any?(errors, &match?(%InvalidAttribute{field: :outside_ksef}, &1)),
               inspect(errors)
      end

      assert [] = Invoicing.list_sales_invoices!(scope: scope)
    end

    test "a missing KSeF connection issues nothing unless the invoice is issued outside KSeF", %{
      scope: scope
    } do
      assert {:error, %Invalid{}} = issue(consumer(), scope, false)
      assert [] = Invoicing.list_sales_invoices!(scope: scope)
    end

    test "a repeated confirmation issues one invoice", %{scope: scope} do
      attrs = %{
        input: numbered(consumer()),
        outside_ksef: true,
        confirmation_id: Ash.UUIDv7.generate()
      }

      assert {:ok, _invoice} = Invoicing.issue_sales_invoice(attrs, scope: scope)
      assert {:error, _repeated} = Invoicing.issue_sales_invoice(attrs, scope: scope)
      assert [_one] = Invoicing.list_sales_invoices!(scope: scope)
    end

    test "a draft is finalized outside KSeF only for a private person", %{scope: scope} do
      finalize = fn input ->
        %{input: input}
        |> Invoicing.draft_sales_invoice!(scope: scope)
        |> Invoicing.finalize_sales_invoice_draft(%{invoice_number: number(), outside_ksef: true},
          scope: scope
        )
      end

      assert {:ok, %{ksef_exemption: :consumer, locked_at: %DateTime{}}} = finalize.(consumer())
      assert {:error, %Invalid{}} = finalize.(company())
    end

    test "a draft KSeF rejected before keeps no trace of the attempt", %{scope: scope} do
      draft = Invoicing.draft_sales_invoice!(%{input: consumer()}, scope: scope)
      draft = Ash.Seed.update!(draft, %{ksef_session_reference_number: "20260110-SO-REJECTED"})
      attrs = %{invoice_number: number(), outside_ksef: true}

      {:ok, invoice} = Invoicing.finalize_sales_invoice_draft(draft, attrs, scope: scope)

      assert %{ksef_submission_status: :not_submitted, invoice_source: "document"} =
               invoice
               |> reload(scope)
               |> Ash.load!([:ksef_submission_status, :invoice_source], scope: scope)
    end

    test "a transfer settles it and the monthly export has it", %{scope: scope} do
      {:ok, invoice} = issue(consumer(), scope)

      transaction =
        Ash.Seed.seed!(Transaction, %{
          bank_account_id: bank_account_fixture!(scope.actor).id,
          organization_id: scope.tenant,
          amount: Money.new!(:PLN, 123),
          booking_date: LocalDate.today(),
          value_date: LocalDate.today()
        })

      Invoicing.connect_sales_invoice_transactions!(invoice, [transaction.id], scope: scope)

      assert %{reconciliation_status: :matched} =
               Ash.load!(invoice, :reconciliation_status, scope: scope)

      only_sales = %{
        include_digital: false,
        include_ksef: false,
        include_photos: false,
        include_sales: true
      }

      assert [%{source: {:generated_pdf, :sales, id}}] =
               MonthDownloadEntries.build(LocalDate.today(), only_sales, scope)

      assert id == invoice.id
    end

    test "the API issues in KSeF unless told otherwise, by the same rule", %{scope: scope} do
      order = fn buyer ->
        Map.merge(buyer, %{
          external_id: "order-#{System.unique_integer([:positive])}",
          buyer_address: "ul. Polna 1, 00-001 Warszawa",
          items: [
            %{name: "Mug", quantity: "1", unit: "szt.", unit_price: "49.00", vat_rate: "23"}
          ],
          paid_on: LocalDate.today(),
          payment_method: :card
        })
      end

      anna = %{buyer_type: :individual, buyer_given_name: "Anna", buyer_surname: "Nowak"}
      acme = %{buyer_type: :company, buyer_full_name: "Acme Sp. z o.o.", buyer_id: "5261040828"}

      assert {:ok, %{ksef_exemption: :consumer}} =
               anna
               |> order.()
               |> Map.put(:outside_ksef, true)
               |> Invoicing.issue_sales_invoice_from_api(scope: scope)

      # No KSeF connection, which such an invoice needs.
      assert {:error, _not_connected} =
               anna |> order.() |> Invoicing.issue_sales_invoice_from_api(scope: scope)

      assert {:error, _required} =
               acme
               |> order.()
               |> Map.put(:outside_ksef, true)
               |> Invoicing.issue_sales_invoice_from_api(scope: scope)
    end
  end

  describe "corrections" do
    setup %{scope: scope} do
      InvoicingFixtures.connect_ksef!(scope.tenant)
      :ok
    end

    test "an invoice issued outside KSeF is corrected and cancelled outside it", %{scope: scope} do
      {:ok, invoice} = issue(consumer(), scope)

      assert {:ok, %{ksef_exemption: :consumer}} = correct(invoice, "50", scope, true)
      assert %{amount: amount} = Ash.load!(effective(invoice, scope), :amount, scope: scope)
      assert Money.equal?(amount, Money.new!("61.50", :PLN))

      # The next one follows at once: it waits for no KSeF number.
      assert {:ok, %{ksef_exemption: :consumer}} =
               SalesInvoice.cancel(invoice.id, %{}, scope: scope)

      assert %{is_cancelled: true} =
               Ash.load!(reload(invoice, scope), :is_cancelled, scope: scope)

      refute_enqueued(worker: SubmissionWorker)
    end

    test "an invoice KSeF has is corrected only in KSeF, also for a private person", %{
      scope: scope
    } do
      {:ok, invoice} = manual(fn -> issue(consumer(), scope, false) end)
      Ash.Seed.update!(invoice, %{ksef_number: "5261040828-20260110-ABCDEF123456-AB"})

      assert {:error, %Invalid{}} = correct(invoice, "50", scope, true)

      assert {:ok, %{ksef_exemption: nil} = correction} =
               manual(fn -> correct(invoice, "50", scope, false) end)

      assert_enqueued(worker: SubmissionWorker, args: %{"sales_invoice_id" => correction.id})
    end

    test "a correction waiting for KSeF does not change the invoice yet", %{scope: scope} do
      {:ok, invoice} = issue(consumer(), scope)
      assert {:ok, _correction} = manual(fn -> correct(invoice, "50", scope, false) end)

      assert %{latest_correction: nil} =
               invoice |> reload(scope) |> Ash.load!(:latest_correction, scope: scope)
    end

    test "once a correction went to KSeF, the next ones follow it there", %{scope: scope} do
      {:ok, invoice} = issue(consumer(), scope)
      {:ok, correction} = manual(fn -> correct(invoice, "50", scope, false) end)

      # The next one waits for its number.
      assert {:error, %Invalid{}} = correct(invoice, "40", scope, true)

      Ash.Seed.update!(correction, %{
        ksef_number: "5261040828-20260111-ABCDEF123457-AB",
        locked_at: DateTime.utc_now(:second)
      })

      assert {:error, %Invalid{errors: errors}} = correct(invoice, "40", scope, true)
      assert Enum.any?(errors, &match?(%InvalidAttribute{field: :outside_ksef}, &1))
      assert {:ok, _correction} = manual(fn -> correct(invoice, "40", scope, false) end)
    end

    test "a company's invoice from before KSeF was mandatory is corrected in KSeF", %{
      scope: scope
    } do
      invoice =
        company()
        |> Map.merge(%{
          invoice_number: "1/2025",
          issue_date: ~D[2025-10-01],
          sale_date: ~D[2025-10-01],
          seller_nip: "5261040828",
          seller_display_name: "Seller Sp. z o.o.",
          seller_address: "ul. Testowa 1, 00-001 Warszawa",
          ksef_invoice_kind: :vat
        })
        |> InvoicingFixtures.seed_sales_invoice!(scope: scope)

      assert %{is_editable: true} = Ash.load!(invoice, :is_editable, scope: scope)
      assert {:error, %Invalid{}} = correct(invoice, "50", scope, true)
      assert {:ok, correction} = manual(fn -> correct(invoice, "50", scope, false) end)

      assert_enqueued(worker: SubmissionWorker, args: %{"sales_invoice_id" => correction.id})

      assert Firmowid.Ksef.Services.InvoiceRenderer.render_fa3(correction, scope: scope) =~
               "<NrKSeFN>1</NrKSeFN>"
    end
  end

  defp invoicing_admin_fixture do
    user = admin_fixture()

    user.member.organization_id
    |> Firmowid.Core.get_organization!(actor: user, tenant: user.member.organization_id)
    |> Ash.Seed.update!(%{address: "ul. Testowa 1, 00-001 Warszawa"})

    user
  end

  defp issue(input, scope, outside_ksef? \\ true),
    do: Invoicing.issue_sales_invoice(%{input: numbered(input), outside_ksef: outside_ksef?}, scope: scope)

  defp correct(invoice, price, scope, outside_ksef?) do
    SalesInvoice.correct(
      %{
        original_invoice_id: invoice.id,
        invoice_number: "FK/#{System.unique_integer([:positive])}",
        sales_invoice_items: [item(price)],
        outside_ksef: outside_ksef?
      },
      scope: scope
    )
  end

  defp manual(fun), do: Oban.Testing.with_testing_mode(:manual, fun)

  defp reload(invoice, scope), do: Invoicing.get_sales_invoice!(invoice.id, scope: scope)

  defp effective(invoice, scope),
    do: invoice |> reload(scope) |> Ash.load!(:effective_snapshot, scope: scope) |> Map.fetch!(:effective_snapshot)

  defp number, do: "FV/#{System.unique_integer([:positive])}"
  defp numbered(input), do: Map.put(input, :invoice_number, number())

  defp consumer(attrs \\ %{}) do
    Map.merge(
      sale(),
      Map.merge(
        %{buyer_type: :individual, buyer_given_name: "Anna", buyer_surname: "Kowalska"},
        attrs
      )
    )
  end

  defp company(attrs \\ %{}) do
    Map.merge(
      sale(),
      Map.merge(
        %{buyer_type: :company, buyer_full_name: "Acme Sp. z o.o.", buyer_id: "5261040828"},
        attrs
      )
    )
  end

  defp sale do
    %{
      invoice_type: :poland,
      sale_date: LocalDate.today(),
      due_date: Date.add(LocalDate.today(), 14),
      payment_method: :transfer,
      currency: "PLN",
      seller_account_number: "12345678901234567890123456",
      buyer_address: "ul. Polna 1, 00-001 Warszawa",
      buyer_country: "PL",
      sales_invoice_items: [item("100")]
    }
  end

  defp item(price) do
    %{
      index: 0,
      name: "Mug",
      quantity: Decimal.new("1"),
      unit: "szt.",
      unit_price: Decimal.new(price),
      vat_rate: "23"
    }
  end
end
