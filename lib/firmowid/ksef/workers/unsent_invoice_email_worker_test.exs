defmodule Firmowid.Ksef.Workers.UnsentInvoiceEmailWorkerTest do
  @moduledoc false
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Swoosh.TestAssertions

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.Workers.SubmissionWorker
  alias Firmowid.Ksef.Workers.UnsentInvoiceEmailWorker
  alias Firmowid.Scope

  defmodule KeyUsedForOneAddressAdapter do
    @moduledoc "Answers for the `:taken` address like Resend does when it sent an e-mail with this key and another content."
    use Swoosh.Adapter

    @impl Swoosh.Adapter
    def deliver(%{to: [{_name, address}]} = email, config) do
      if address == config[:taken],
        do:
          {:error,
           {409,
            %{
              "statusCode" => 409,
              "name" => "invalid_idempotent_request",
              "message" => "Key reused."
            }}},
        else: Swoosh.Adapters.Test.deliver(email, config)
    end
  end

  @moduletag capture_log: true

  setup do
    on_exit(fn -> Cachex.clear(:ksef) end)
    Process.put(:oban_testing, :manual)
    Req.Test.stub(:ksef_announcements, &Req.Test.json(&1, []))

    admin = in_english(admin_fixture(%{plan: :przedsiebiorca}))
    organization_id = admin.member.organization_id
    issuer = in_english(user_in_org_fixture(organization_id, %{role: :sales_invoicing}))
    InvoicingFixtures.accept_ksef_submissions!(organization_id)
    forget_emails()

    %{admin: admin, issuer: issuer, organization_id: organization_id}
  end

  test "e-mails the issuer once, two hours after KSeF refused the invoice, also when it fails again",
       %{admin: admin, issuer: issuer} do
    invoice = sent_invoice!(admin)
    answer(%{"code" => 450, "description" => "Invalid", "details" => ["Invalid buyer NIP"]})
    verify!(invoice, admin.id)

    in_two_hours = DateTime.shift(DateTime.utc_now(), hour: 2)
    assert_enqueued(worker: UnsentInvoiceEmailWorker, scheduled_at: {in_two_hours, delta: 10})

    # Failing again before the check adds no other check, and concerns whoever issued it last.
    invoice |> send_again!("SECOND-SESSION") |> verify!(issuer.id)
    assert [check] = all_enqueued(worker: UnsentInvoiceEmailWorker)
    assert :ok = run(check)

    assert_received {:email, email}
    assert email.to == [{"", to_string(issuer.email)}]
    refute email.subject =~ invoice.invoice_number
    refute email.subject =~ "Buyer"
    assert email.text_body =~ "Correct the details KSeF points at."
    assert email.text_body =~ "Invalid buyer NIP"
    assert email.text_body =~ "FV/SECOND-SESSION"
    assert email.text_body =~ "In drafts, without a number."

    assert email.text_body =~
             "/organizacja/#{invoice.organization_id}/sprzedazowe/#{invoice.id}?asystent=ksef"

    refute email.text_body =~ "working on a fix"

    # After the e-mail, neither a long wait for KSeF nor another failure sends one.
    sent_again = send_again!(invoice, "THIRD-SESSION")
    answer(%{"code" => 150, "description" => "Processing"})
    assert {:snooze, 3600} = check_again!(sent_again, issuer.id, minute: -125)

    assert [check.id] == Enum.map(all_enqueued(worker: UnsentInvoiceEmailWorker), & &1.id)

    answer(%{"code" => 450, "description" => "Invalid"})
    verify!(sent_again, issuer.id)
    assert {:cancel, :already_emailed} = run(check)
    refute_email_sent()
  end

  test "sends nothing about an invoice accepted, on its way again or deleted before the two hours passed",
       %{admin: admin, issuer: issuer} do
    refused = refuse!(admin, issuer)
    on_its_way = refuse!(admin, issuer)
    deleted = refuse!(admin, issuer)

    refused_again = send_again!(refused, "SECOND-SESSION")
    answer(%{"code" => 200}, %{"ksefNumber" => "KSEF-1", "invoiceHash" => "hash"})
    verify!(refused_again, issuer.id)

    on_its_way
    |> send_again!("SECOND-SESSION")
    |> SubmissionWorker.new_submission(%{"organization_id" => on_its_way.organization_id})
    # The database would give it the time the test's transaction began, before the refusal.
    |> Ecto.Changeset.put_change(:inserted_at, DateTime.utc_now())
    |> Firmowid.Oban.insert!(skip_organization_id: true)

    deleted.id
    |> SalesInvoice.by_id!(scope: scope(admin))
    |> SalesInvoice.destroy!(scope: scope(admin))

    assert %{refused.id => :accepted, on_its_way.id => :sent_again, deleted.id => :deleted} ==
             Map.new(all_enqueued(worker: UnsentInvoiceEmailWorker), fn check ->
               {:cancel, reason} = run(check)
               {check.args["invoice_id"], reason}
             end)

    refute_email_sent()
  end

  test "a deleted correction leads to the invoice it corrected, unless it was issued again",
       %{admin: admin, issuer: issuer} do
    original = sent_invoice!(admin, %{ksef_number: "KSEF-ORIGINAL"})
    correction = %{ksef_invoice_kind: :kor, corrected_invoice_id: original.id}
    refused = refuse!(admin, issuer, correction)

    assert [check] = all_enqueued(worker: UnsentInvoiceEmailWorker)

    in_a_minute = DateTime.shift(DateTime.utc_now(:second), minute: 1)
    issued_again = sent_invoice!(admin, Map.put(correction, :inserted_at, in_a_minute))
    assert {:cancel, :issued_again} = run(check)

    refute_email_sent()

    Firmowid.Repo.delete!(issued_again)
    assert :ok = run(check)

    assert_received {:email, email}
    assert email.text_body =~ "Issue the correction again."
    assert email.text_body =~ "Correction: #{refused.invoice_number}"
    assert email.text_body =~ "Corrected invoice: #{original.invoice_number}"
    assert email.text_body =~ "/sprzedazowe/#{original.id}?asystent=ksef"
  end

  test "a correction issued offline after a deleted one is a case of its own when KSeF refuses it too",
       %{admin: admin, issuer: issuer} do
    original = sent_invoice!(admin, %{ksef_number: "KSEF-ORIGINAL"})
    correction = %{ksef_invoice_kind: :kor, corrected_invoice_id: original.id}
    refuse!(admin, issuer, correction)

    in_a_minute = DateTime.shift(DateTime.utc_now(:second), minute: 1)

    offline =
      sent_invoice!(
        admin,
        Map.merge(correction, %{ksef_offline_xml: "<xml/>", inserted_at: in_a_minute})
      )

    verify!(offline, issuer.id, %{}, inserted_at: DateTime.shift(in_a_minute, minute: 1))

    assert {:cancel, :issued_again} = original |> check_of() |> run()
    refute_email_sent()

    assert :ok = offline |> check_of() |> run()
    assert_received {:email, email}
    assert email.text_body =~ "Issued offline: it keeps its number and codes."
    assert email.text_body =~ "/sprzedazowe/#{offline.id}?asystent=ksef"
  end

  test "says that a fix is on its way only when neither the invoice, the permissions nor KSeF stopped it",
       %{admin: admin, issuer: issuer} do
    for {code, fix?} <- [{430, true}, {410, false}, {500, false}, {440, false}, {550, false}] do
      invoice = sent_invoice!(admin)
      answer(%{"code" => code, "description" => "Refused"})
      verify!(invoice, issuer.id, %{"resends" => 3})
      assert :ok = invoice |> check_of() |> run()

      assert_received {:email, email}
      assert email.text_body =~ invoice.invoice_number
      assert email.text_body =~ "working on a fix" == fix?
      assert email.text_body =~ "The invoice is not issued in KSeF yet."
    end
  end

  test "blames KSeF when it does not give the key an invoice is encrypted with, and holds the e-mail during an outage",
       %{admin: admin, issuer: issuer} do
    invoice =
      sent_invoice!(admin, %{
        locked_at: nil,
        ksef_session_reference_number: nil,
        ksef_invoice_checksum: nil
      })

    Cachex.del(:ksef, {:public_key, "SymmetricKeyEncryption"})

    Req.Test.stub(:ksef_api, fn %{request_path: "/v2/security/public-key-certificates"} = conn ->
      # Repeated at once.
      conn |> Plug.Conn.put_resp_header("retry-after", "0") |> Plug.Conn.send_resp(503, "")
    end)

    args = %{
      "action" => "submit",
      "organization_id" => invoice.organization_id,
      "sales_invoice_id" => invoice.id,
      "issued_by" => issuer.id
    }

    assert {:cancel, _reason} = perform_job(SubmissionWorker, args, attempt: 3, max_attempts: 3)

    announce_outage()
    assert {:snooze, 3600} = invoice |> check_of() |> run()
    refute_email_sent()

    announce_nothing()
    assert :ok = invoice |> check_of() |> run()
    assert_received {:email, email}
    assert email.text_body =~ "KSeF did not finish processing the invoice."
    refute email.text_body =~ "working on a fix"
  end

  test "names the buyer the invoice was sent to, not the one the draft has since",
       %{admin: admin, issuer: issuer} do
    invoice = refuse!(admin, issuer, %{buyer_display_name: "Alias"})

    invoice.id
    |> SalesInvoice.by_id!(scope: scope(admin))
    |> Ash.Seed.update!(%{buyer_full_name: "Another company"})

    assert :ok = invoice |> check_of() |> run()
    assert_received {:email, email}
    assert email.text_body =~ "Buyer: Buyer"
    refute email.text_body =~ "Another company"
  end

  test "an admin who already got the e-mail does not keep it from the others",
       %{admin: admin, organization_id: organization_id} do
    other_admin = in_english(user_in_org_fixture(organization_id, %{role: :admin}))
    forget_emails()

    config = Application.fetch_env!(:firmowid, Firmowid.Mailer)
    on_exit(fn -> Application.put_env(:firmowid, Firmowid.Mailer, config) end)

    # Whichever of them comes first.
    for {reached, other} <- [{admin, other_admin}, {other_admin, admin}] do
      Application.put_env(:firmowid, Firmowid.Mailer,
        adapter: KeyUsedForOneAddressAdapter,
        taken: to_string(reached.email)
      )

      invoice = sent_invoice!(admin)
      answer(%{"code" => 450, "description" => "Invalid"})
      verify!(invoice, nil)
      assert :ok = invoice |> check_of() |> run()

      assert_received {:email, email}
      assert email.to == [{"", to_string(other.email)}]
      # Resend refuses a key longer than 256 characters, and an address alone may have 254.
      refute email.provider_options.idempotency_key =~ to_string(other.email)
      refute_received {:email, _email}
    end
  end

  test "the admins get the e-mail about an invoice no person issued, or whose issuer lost access to invoices",
       %{admin: admin, organization_id: organization_id} do
    former_issuer = user_in_org_fixture(organization_id, %{role: :employee})
    forget_emails()

    for issued_by <- [nil, former_issuer.id] do
      invoice = sent_invoice!(admin)
      answer(%{"code" => 450, "description" => "Invalid"})
      verify!(invoice, issued_by)
      assert :ok = invoice |> check_of() |> run()
      assert_email_sent(to: to_string(admin.email))
    end
  end

  test "tells once that an invoice still waits for KSeF after two hours, and holds it during an announced outage",
       %{admin: admin, issuer: issuer} do
    invoice = sent_invoice!(admin)
    answer(%{"code" => 150, "description" => "Processing"})

    assert {:snooze, 3600} = check_again!(invoice, issuer.id, minute: -100)
    assert [] == all_enqueued(worker: UnsentInvoiceEmailWorker)

    assert {:snooze, 3600} = check_again!(invoice, issuer.id, minute: -125)
    assert {:snooze, 3600} = check_again!(invoice, issuer.id, minute: -185)
    assert [waiting] = all_enqueued(worker: UnsentInvoiceEmailWorker)

    announce_outage()
    assert {:snooze, 3600} = run(waiting)
    refute_email_sent()

    announce_nothing()
    sent_again = send_again!(invoice, "SECOND-SESSION")
    assert {:cancel, :answered} = run(waiting)
    refute_email_sent()

    Ash.Seed.update!(sent_again, %{ksef_session_reference_number: "SESSION-REF"})
    assert :ok = run(waiting)

    assert_received {:email, email}
    assert email.to == [{"", to_string(issuer.email)}]
    assert email.text_body =~ "You do not have to do anything."
    assert email.text_body =~ "/sprzedazowe/#{invoice.id}"
    refute email.text_body =~ "asystent=ksef"
  end

  test "asks to connect the company again when an invoice waits because KSeF was disconnected",
       %{admin: admin, issuer: issuer, organization_id: organization_id} do
    invoice = sent_invoice!(admin)
    scope = scope(:ksef_session, organization_id)
    [scope: scope] |> Credential.get_internal!() |> Credential.destroy!(scope: scope)

    assert {:snooze, 3600} = check_again!(invoice, issuer.id, minute: -125)
    assert [waiting] = all_enqueued(worker: UnsentInvoiceEmailWorker)
    assert :ok = run(waiting)

    assert_received {:email, email}
    assert email.text_body =~ "Connect the company to KSeF again"
    refute email.text_body =~ "You do not have to do anything."

    # Connected again, the invoice still waits, and the company knows that it does.
    InvoicingFixtures.accept_ksef_submissions!(organization_id)
    answer(%{"code" => 150, "description" => "Processing"})
    assert {:snooze, 3600} = check_again!(invoice, issuer.id, minute: -185)
    assert [_sent] = all_enqueued(worker: UnsentInvoiceEmailWorker)
  end

  test "asks once to connect the company again also after the e-mail that the invoice waits",
       %{admin: admin, issuer: issuer, organization_id: organization_id} do
    invoice = sent_invoice!(admin)
    answer(%{"code" => 150, "description" => "Processing"})
    assert {:snooze, 3600} = check_again!(invoice, issuer.id, minute: -125)
    assert [waiting] = all_enqueued(worker: UnsentInvoiceEmailWorker)
    assert :ok = run(waiting)
    assert_received {:email, %{provider_options: %{idempotency_key: waiting_key}}}

    scope = scope(:ksef_session, organization_id)
    [scope: scope] |> Credential.get_internal!() |> Credential.destroy!(scope: scope)

    assert {:snooze, 3600} = check_again!(invoice, issuer.id, minute: -185)
    assert {:snooze, 3600} = check_again!(invoice, issuer.id, minute: -245)

    assert [disconnected] =
             Enum.reject(all_enqueued(worker: UnsentInvoiceEmailWorker), &(&1.id == waiting.id))

    # The job about waiting leaves it to the one about the connection.
    assert {:cancel, :connection_changed} = run(waiting)
    refute_email_sent()

    assert :ok = run(disconnected)
    assert_received {:email, email}
    assert email.text_body =~ "Connect the company to KSeF again"
    assert email.provider_options.idempotency_key != waiting_key
  end

  defp refuse!(admin, issuer, attrs \\ %{}) do
    invoice = sent_invoice!(admin, attrs)
    answer(%{"code" => 450, "description" => "Invalid"})
    verify!(invoice, issuer.id)
    invoice
  end

  defp check_of(invoice) do
    Enum.find(
      all_enqueued(worker: UnsentInvoiceEmailWorker),
      &(&1.args["invoice_id"] == invoice.id)
    )
  end

  defp run(%Oban.Job{args: args}), do: perform_job(UnsentInvoiceEmailWorker, args)

  defp verify!(invoice, issued_by, args \\ %{}, opts \\ []) do
    perform_job(
      SubmissionWorker,
      Map.merge(
        %{
          "action" => "verify",
          "organization_id" => invoice.organization_id,
          "sales_invoice_id" => invoice.id,
          "session_reference" => invoice.ksef_session_reference_number,
          "invoice_reference" => "INVOICE-REF",
          "issued_by" => issued_by
        },
        args
      ),
      opts
    )
  end

  # A later, hourly check of an invoice sent the given time ago.
  defp check_again!(invoice, issued_by, sent) do
    verify!(invoice, issued_by, %{},
      meta: %{"snoozed" => 360},
      inserted_at: DateTime.shift(DateTime.utc_now(), sent)
    )
  end

  defp answer(status, body \\ %{}) do
    Req.Test.stub(:ksef_api, &Req.Test.json(&1, Map.put(body, "status", status)))
  end

  defp announce_nothing do
    Cachex.del(:ksef, :announcements)
    Req.Test.stub(:ksef_announcements, &Req.Test.json(&1, []))
  end

  defp announce_outage do
    Cachex.del(:ksef, :announcements)
    started = DateTime.utc_now() |> DateTime.shift(hour: -3) |> DateTime.to_iso8601()

    Req.Test.stub(:ksef_announcements, fn conn ->
      Req.Test.json(conn, [
        %{
          "eventId" => 1,
          "category" => "FAILURE",
          "title" => "Awaria",
          "text" => "Awaria KSeF",
          "start" => started,
          "end" => nil,
          "published" => started,
          "version" => 1
        }
      ])
    end)
  end

  defp send_again!(invoice, session) do
    invoice.id
    |> SalesInvoice.by_id!(scope: scope(:sales_invoice_processor, invoice.organization_id))
    |> Ash.Seed.update!(%{
      invoice_number: "FV/#{session}/#{System.unique_integer([:positive])}",
      locked_at: DateTime.utc_now(:second),
      ksef_session_reference_number: session,
      ksef_invoice_checksum: "pending_ref:INVOICE-REF"
    })
  end

  defp sent_invoice!(admin, attrs \\ %{}) do
    %{
      ksef_invoice_kind: :vat,
      invoice_number: "FV/#{System.unique_integer([:positive])}",
      issue_date: Date.utc_today(),
      sale_date: Date.utc_today(),
      due_date: Date.add(Date.utc_today(), 14),
      payment_method: :cash,
      currency: "PLN",
      seller_nip: "6161525811",
      seller_display_name: "Seller",
      seller_address: "Seller address",
      buyer_type: :company,
      buyer_id: "1111111111",
      buyer_full_name: "Buyer",
      buyer_address: "Buyer address",
      buyer_country: "PL",
      locked_at: DateTime.utc_now(:second),
      ksef_session_reference_number: "SESSION-REF",
      ksef_invoice_checksum: "pending_ref:INVOICE-REF",
      sales_invoice_items: [
        %{name: "Service", quantity: Decimal.new(1), unit: "szt", unit_price: Decimal.new(100)}
      ]
    }
    |> Map.merge(attrs)
    |> InvoicingFixtures.seed_sales_invoice!(scope: scope(admin))
  end

  # Creating an account e-mails its address.
  defp forget_emails do
    receive do
      {:email, _email} -> forget_emails()
    after
      0 -> :ok
    end
  end

  defp in_english(user), do: Ash.Seed.update!(user, %{locale: :en})

  defp scope(user), do: %Scope{actor: user, tenant: user.member.organization_id}

  defp scope(role, organization_id),
    do: %Scope{actor: %Firmowid.SystemActor{org_id: organization_id, role: role}, tenant: organization_id}
end
