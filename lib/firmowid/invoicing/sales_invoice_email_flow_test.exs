defmodule Firmowid.Invoicing.SalesInvoiceEmailFlowTest do
  @moduledoc false
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.Test.Support.SalesInvoiceEmailTestHelpers
  import Swoosh.TestAssertions

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice.Dispatchers.Communication
  alias Firmowid.Invoicing.SalesInvoiceCorrectionShare
  alias Firmowid.Invoicing.Workers.SalesInvoiceEmailWorker
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  defmodule KeyAlreadyUsedAdapter do
    @moduledoc "Answers like Resend does when a key was already used with another payload."
    use Swoosh.Adapter

    @impl Swoosh.Adapter
    def deliver(_email, _config) do
      {:error, {409, %{"statusCode" => 409, "name" => "invalid_idempotent_request", "message" => "Key reused."}}}
    end
  end

  setup_all do
    configure_test_adapters()
  end

  describe "first invoice email flow" do
    test "KSeF-confirmed invoice flow sends a basic email to a valid counterparty" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        invoice =
          sales_invoice_fixture!(admin, %{
            counterparty_id: counterparty.id,
            should_send_emails: true
          })

        drain_swoosh_email_messages()

        confirmed_invoice = confirm_invoice_in_ksef!(invoice, processor_scope)

        assert {:ok, :dispatched} =
                 Communication.dispatch(confirmed_invoice, :ksef_confirmed, processor_scope)

        assert_enqueued_email_job(confirmed_invoice, :basic)

        assert :ok = perform_sales_invoice_email_job(confirmed_invoice, :basic)

        [delivery] = email_deliveries_for(confirmed_invoice, processor_scope)

        assert_sent_delivery(delivery, %{
          sales_invoice_id: confirmed_invoice.id,
          delivery_type: :basic,
          recipient_email: counterparty.email
        })

        assert_email_sent(to: [counterparty.email])
      end)
    end

    test "an invoice without a counterparty goes to the buyer address on the invoice" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)

        invoice =
          sales_invoice_fixture!(admin, %{
            buyer_email: " anna@example.com ",
            should_send_emails: true
          })

        drain_swoosh_email_messages()

        confirmed_invoice = confirm_invoice_in_ksef!(invoice, processor_scope)

        assert {:ok, :dispatched} =
                 Communication.dispatch(confirmed_invoice, :ksef_confirmed, processor_scope)

        assert :ok = perform_sales_invoice_email_job(confirmed_invoice, :basic)

        [delivery] = email_deliveries_for(confirmed_invoice, processor_scope)
        assert delivery.recipient_email == "anna@example.com"
        assert_email_sent(to: ["anna@example.com"])
      end)
    end

    test "an invoice whose counterparty has no address goes to the buyer address on the invoice" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin, %{email: nil})

        invoice =
          sales_invoice_fixture!(admin, %{
            counterparty_id: counterparty.id,
            buyer_email: "anna@example.com",
            should_send_emails: true
          })

        drain_swoosh_email_messages()

        confirmed_invoice = confirm_invoice_in_ksef!(invoice, processor_scope)

        {:ok, :dispatched} =
          Communication.dispatch(confirmed_invoice, :ksef_confirmed, processor_scope)

        assert :ok = perform_sales_invoice_email_job(confirmed_invoice, :basic)
        assert_email_sent(to: ["anna@example.com"])
      end)
    end

    test "KSeF-confirmed invoice flow does not send an email when sending is disabled" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        drain_swoosh_email_messages()

        invoice =
          sales_invoice_fixture!(admin, %{
            counterparty_id: counterparty.id,
            should_send_emails: false
          })

        confirmed_invoice = confirm_invoice_in_ksef!(invoice, processor_scope)

        assert {:ok, :skipped} =
                 Communication.dispatch(confirmed_invoice, :ksef_confirmed, processor_scope)

        refute_enqueued_email_job(confirmed_invoice, :basic)
        assert [] == email_deliveries_for(confirmed_invoice, processor_scope)
        assert_no_email_sent()
      end)
    end
  end

  describe "e-invoice file" do
    setup do
      admin = admin_fixture()

      item = base_item_attrs(%{unit: "godz.", vat_rate: "oo"})

      invoice =
        sales_invoice_fixture!(admin, %{
          buyer_id: "136695976",
          buyer_email: "anna@example.com",
          is_reverse_charge: true,
          sales_invoice_items: [item]
        })

      drain_swoosh_email_messages()
      %{invoice: invoice, processor_scope: processor_scope(admin.member.organization_id)}
    end

    test "goes with the PDF to a company in another EU country, not with a reminder", %{
      invoice: invoice
    } do
      assert :ok = perform_sales_invoice_email_job(invoice, :basic)
      assert_received {:email, email}

      assert [{pdf, "application/pdf"}, {xml, "application/xml"}] =
               Enum.map(email.attachments, &{&1.filename, &1.content_type})

      assert {pdf, xml} == {invoice.invoice_number <> ".pdf", invoice.invoice_number <> ".xml"}
      assert List.last(email.attachments).data =~ "<cbc:ID>#{invoice.invoice_number}</cbc:ID>"
      assert email.text_body =~ "The XML file is the same invoice"

      assert :ok = perform_sales_invoice_email_job(invoice, :reminder)
      assert_received {:email, reminder}
      assert [%{content_type: "application/pdf"}] = reminder.attachments
      refute reminder.text_body =~ "XML"
    end

    test "is left out when the invoice was paid, which the file would not say", %{
      invoice: invoice
    } do
      Ash.Seed.update!(invoice, %{paid_on: invoice.issue_date})

      assert :ok = perform_sales_invoice_email_job(invoice, :basic)
      assert_received {:email, email}
      assert [%{content_type: "application/pdf"}] = email.attachments
      refute email.text_body =~ "XML"
    end
  end

  describe "sending an invoice email once" do
    test "a retried job sends with the same idempotency key, another job with its own" do
      admin = admin_fixture()
      counterparty = valid_counterparty_fixture!(admin)

      invoice =
        sales_invoice_fixture!(admin, %{
          counterparty_id: counterparty.id,
          should_send_emails: true
        })

      drain_swoosh_email_messages()
      job = build_sales_invoice_email_job(invoice, :basic)

      assert :ok = perform_sales_invoice_email_job(job)
      assert_received {:email, %{provider_options: %{idempotency_key: first_key}}}

      # Resend sends one email per key, so a retry after a lost response is not delivered twice.
      assert :ok = perform_sales_invoice_email_job(%{job | attempt: 2})
      assert_received {:email, %{provider_options: %{idempotency_key: ^first_key}}}

      assert :ok = perform_sales_invoice_email_job(build_sales_invoice_email_job(invoice, :basic))
      assert_received {:email, %{provider_options: %{idempotency_key: other_key}}}
      assert other_key != first_key
    end

    test "a retry that Resend answers with an idempotency conflict is recorded as sent" do
      admin = admin_fixture()
      processor_scope = processor_scope(admin.member.organization_id)
      counterparty = valid_counterparty_fixture!(admin)

      invoice =
        sales_invoice_fixture!(admin, %{
          counterparty_id: counterparty.id,
          should_send_emails: true
        })

      mailer_config = Application.get_env(:firmowid, Firmowid.Mailer)
      Application.put_env(:firmowid, Firmowid.Mailer, adapter: __MODULE__.KeyAlreadyUsedAdapter)
      on_exit(fn -> Application.put_env(:firmowid, Firmowid.Mailer, mailer_config) end)

      job = build_sales_invoice_email_job(invoice, :basic)

      # On a first attempt no earlier one can have sent the email: an ordinary failure.
      assert {:error, _reason} = perform_sales_invoice_email_job(%{job | attempt: 1})
      assert [] == email_deliveries_for(invoice, processor_scope)

      assert :ok = perform_sales_invoice_email_job(%{job | attempt: 2})

      assert [%{status: :sent, error_message: nil}] =
               email_deliveries_for(invoice, processor_scope)
    end

    test "a repeated dispatch does not enqueue a second job while the first one waits" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        invoice =
          admin
          |> sales_invoice_fixture!(%{counterparty_id: counterparty.id, should_send_emails: true})
          |> confirm_invoice_in_ksef!(processor_scope)

        assert {:ok, :dispatched} =
                 Communication.dispatch(invoice, :ksef_confirmed, processor_scope)

        assert {:ok, :dispatched} =
                 Communication.dispatch(invoice, :ksef_confirmed, processor_scope)

        assert [_job] =
                 Oban.Testing.all_enqueued(
                   repo: Firmowid.Repo,
                   prefix: "oban",
                   worker: SalesInvoiceEmailWorker,
                   args: %{sales_invoice_id: invoice.id, delivery_type: "basic"}
                 )
      end)
    end
  end

  describe "invoice correction email flow" do
    test "email enabled initially and enabled on correction flow sends basic then correction emails" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        original =
          admin
          |> sales_invoice_fixture!(%{counterparty_id: counterparty.id, should_send_emails: true})
          |> confirm_invoice_in_ksef!(processor_scope)

        assert {:ok, :dispatched} =
                 Communication.dispatch(original, :ksef_confirmed, processor_scope)

        assert :ok = perform_sales_invoice_email_job(original, :basic)

        correction =
          admin
          |> sales_invoice_correction_fixture!(original, %{should_send_emails: true})
          |> confirm_invoice_in_ksef!(processor_scope)

        assert {:ok, :dispatched} =
                 Communication.dispatch(correction, :ksef_confirmed, processor_scope)

        assert :ok = perform_sales_invoice_email_job(correction, :invoice_correction)

        assert [:basic] == delivery_types_for(original, processor_scope)
        assert [:invoice_correction] == delivery_types_for(correction, processor_scope)

        [original_delivery] = email_deliveries_for(original, processor_scope)
        [correction_delivery] = email_deliveries_for(correction, processor_scope)

        assert_sent_delivery(original_delivery, %{
          sales_invoice_id: original.id,
          delivery_type: :basic,
          recipient_email: counterparty.email
        })

        assert_sent_delivery(correction_delivery, %{
          sales_invoice_id: correction.id,
          delivery_type: :invoice_correction,
          recipient_email: counterparty.email
        })
      end)
    end

    test "email enabled initially but disabled on correction flow sends only initial basic email" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        original =
          admin
          |> sales_invoice_fixture!(%{counterparty_id: counterparty.id, should_send_emails: true})
          |> confirm_invoice_in_ksef!(processor_scope)

        assert {:ok, :dispatched} =
                 Communication.dispatch(original, :ksef_confirmed, processor_scope)

        assert :ok = perform_sales_invoice_email_job(original, :basic)

        correction =
          admin
          |> sales_invoice_correction_fixture!(original, %{should_send_emails: false})
          |> confirm_invoice_in_ksef!(processor_scope)

        assert {:ok, :skipped} =
                 Communication.dispatch(correction, :ksef_confirmed, processor_scope)

        assert [:basic] == delivery_types_for(original, processor_scope)
        assert [] == delivery_types_for(correction, processor_scope)
      end)
    end

    test "email disabled initially but enabled on correction flow sends only correction email" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        original =
          admin
          |> sales_invoice_fixture!(%{
            counterparty_id: counterparty.id,
            should_send_emails: false
          })
          |> confirm_invoice_in_ksef!(processor_scope)

        assert {:ok, :skipped} =
                 Communication.dispatch(original, :ksef_confirmed, processor_scope)

        correction =
          admin
          |> sales_invoice_correction_fixture!(original, %{should_send_emails: true})
          |> confirm_invoice_in_ksef!(processor_scope)

        assert {:ok, :dispatched} =
                 Communication.dispatch(correction, :ksef_confirmed, processor_scope)

        assert :ok = perform_sales_invoice_email_job(correction, :invoice_correction)

        assert [] == delivery_types_for(original, processor_scope)
        assert [:invoice_correction] == delivery_types_for(correction, processor_scope)

        [correction_delivery] = email_deliveries_for(correction, processor_scope)

        assert_sent_delivery(correction_delivery, %{
          sales_invoice_id: correction.id,
          delivery_type: :invoice_correction,
          recipient_email: counterparty.email
        })
      end)
    end

    test "email disabled initially and disabled on correction flow sends no emails" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        original =
          admin
          |> sales_invoice_fixture!(%{
            counterparty_id: counterparty.id,
            should_send_emails: false
          })
          |> confirm_invoice_in_ksef!(processor_scope)

        assert {:ok, :skipped} =
                 Communication.dispatch(original, :ksef_confirmed, processor_scope)

        correction =
          admin
          |> sales_invoice_correction_fixture!(original, %{should_send_emails: false})
          |> confirm_invoice_in_ksef!(processor_scope)

        assert {:ok, :skipped} =
                 Communication.dispatch(correction, :ksef_confirmed, processor_scope)

        assert [] == delivery_types_for(original, processor_scope)
        assert [] == delivery_types_for(correction, processor_scope)
      end)
    end
  end

  # The public page does not open a collective correction, so a link to it would lead nowhere, and
  # its invoices settle it, so the client has nothing to pay.
  test "a collective correction goes with its PDF, no link and no request for payment" do
    admin = admin_fixture()
    original = sales_invoice_fixture!(admin, %{})

    correction =
      sales_invoice_fixture!(admin, %{
        ksef_invoice_kind: :kor,
        buyer_email: "anna@example.com",
        sales_invoice_items: [base_item_attrs(%{unit_price: Decimal.new("-20.00")})]
      })

    Ash.Seed.seed!(SalesInvoiceCorrectionShare, %{
      correction_id: correction.id,
      sales_invoice_id: original.id,
      net: Decimal.new("-20.00"),
      vat: Decimal.new("-4.60"),
      gross: Decimal.new("-24.60"),
      organization_id: original.organization_id
    })

    drain_swoosh_email_messages()

    assert :ok = perform_sales_invoice_email_job(correction, :invoice_correction)
    assert_received {:email, email}

    assert [%{content_type: "application/pdf"}] = email.attachments

    for body <- [email.text_body, email.html_body] do
      refute body =~ "/faktura/"
      refute body =~ "View invoice"
      refute body =~ "Due date"
      refute body =~ "Bank transfer details"
    end

    assert %{share_token: nil} =
             Invoicing.get_sales_invoice!(correction.id, scope: scope_for(admin))
  end

  test "a correction of an invoice issued outside KSeF asks for a payment only when it raises the amount" do
    admin = admin_fixture()

    for {price, asks?} <- [{"20.00", true}, {"-20.00", false}] do
      correction =
        sales_invoice_fixture!(admin, %{
          ksef_invoice_kind: :kor,
          corrected_invoice_number: "FV/POZA-KSEF/1",
          corrected_invoice_date: ~D[2025-12-20],
          buyer_email: "anna@example.com",
          sales_invoice_items: [base_item_attrs(%{unit_price: Decimal.new(price)})]
        })

      drain_swoosh_email_messages()

      assert :ok = perform_sales_invoice_email_job(correction, :invoice_correction)
      assert_received {:email, %{text_body: text}}

      assert text =~ "/faktura/"
      assert {price, text =~ "Due date"} == {price, asks?}
      assert {price, text =~ "Bank transfer details"} == {price, asks?}
    end
  end

  defp scope_for(user), do: %Scope{actor: user, tenant: user.member.organization_id}

  defp processor_scope(organization_id) do
    %Scope{
      actor: %SystemActor{org_id: organization_id, role: :sales_invoice_processor},
      tenant: organization_id
    }
  end

  defp sales_invoice_fixture!(user, attrs) do
    attrs = Map.merge(base_invoice_attrs(), attrs)
    invoice = InvoicingFixtures.seed_sales_invoice!(attrs, scope: scope_for(user))
    Ash.load!(invoice, [:sales_invoice_items], scope: scope_for(user))
  end

  defp sales_invoice_correction_fixture!(user, original, attrs) do
    attrs =
      Map.merge(
        %{
          original_invoice_id: original.id,
          invoice_number: "FK/#{System.unique_integer([:positive])}",
          issue_date: Date.utc_today(),
          sale_date: Date.utc_today(),
          due_date: Date.add(Date.utc_today(), 14),
          correction_reason: "Business flow test correction",
          sales_invoice_items: [base_item_attrs(%{name: "Corrected service"})]
        },
        attrs
      )

    InvoicingFixtures.connect_ksef!(user.member.organization_id)
    invoice = Invoicing.correct_sales_invoice!(attrs, scope: scope_for(user))
    Ash.load!(invoice, [:sales_invoice_items], scope: scope_for(user))
  end

  defp confirm_invoice_in_ksef!(invoice, scope) do
    invoice
    |> Invoicing.start_sales_invoice_ksef_submission!(scope: scope)
    |> Invoicing.confirm_sales_invoice_in_ksef!(
      %{
        ksef_number: "KSEF-#{System.unique_integer([:positive])}",
        ksef_invoice_checksum: "verified-hash-#{System.unique_integer([:positive])}"
      },
      scope: scope
    )
  end

  defp drain_swoosh_email_messages do
    receive do
      {:email, _} -> drain_swoosh_email_messages()
    after
      0 -> :ok
    end
  end
end
