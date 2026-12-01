defmodule Firmowid.Ksef.OfflineInvoiceTest do
  @moduledoc false

  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures

  import Firmowid.Ksef.KsefTestHelpers,
    only: [company_seal: 1, certificate_credentials: 2, random_nip: 0]

  alias Ash.Error.Invalid
  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.Dispatchers.Communication
  alias Firmowid.Invoicing.Workers.SalesInvoiceEmailWorker
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.OfflineCertificate
  alias Firmowid.Ksef.Services.ApiClient
  alias Firmowid.Ksef.SubmissionInfo
  alias Firmowid.Ksef.Workers.CertificateEnrollmentWorker
  alias Firmowid.Ksef.Workers.SubmissionWorker
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @moduletag capture_log: true

  setup do
    admin = admin_fixture()
    scope = %Scope{actor: admin, tenant: admin.member.organization_id}

    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{address: "ul. Testowa 1, 00-001 Warszawa"})

    on_exit(fn -> Cachex.clear(:ksef) end)

    %{scope: scope}
  end

  test "issues an invoice in offline24 mode and sends KSeF the document frozen at issue", %{
    scope: scope
  } do
    InvoicingFixtures.accept_ksef_submissions!(scope.tenant)
    turn_on_offline_mode!(scope.tenant, Credential.get_internal!(scope: ksef_scope(scope.tenant)))
    test_process = self()

    capture_submissions!(test_process)

    assert {:ok, invoice} = Invoicing.issue_sales_invoice(%{input: issue_input()}, scope: scope)

    issued = SalesInvoice.by_id!(invoice.id, scope: scope)
    assert issued.ksef_offline_xml =~ "<P_2>#{issued.invoice_number}</P_2>"
    assert issued.ksef_number == "KSEF-OFFLINE"

    assert_received {:sent, %{"offlineMode" => true, "invoiceHash" => sent_hash}}
    assert sent_hash == :sha256 |> :crypto.hash(issued.ksef_offline_xml) |> Base.encode64()
  end

  test "keeps the number of an offline24 invoice KSeF rejects and corrects it technically", %{
    scope: scope
  } do
    InvoicingFixtures.accept_ksef_submissions!(scope.tenant)

    invoice =
      issue_input()
      |> Map.merge(%{
        issue_date: LocalDate.today(),
        seller_nip: "1234567890",
        seller_display_name: "Seller",
        seller_address: "Seller address",
        locked_at: DateTime.utc_now(:second),
        ksef_session_reference_number: "SESSION-REF",
        ksef_invoice_checksum: "pending_ref:INVOICE-REF",
        ksef_offline_xml: "<Faktura/>"
      })
      |> InvoicingFixtures.seed_sales_invoice!(scope: scope)

    Req.Test.stub(:ksef_api, fn conn ->
      Req.Test.json(conn, %{"status" => %{"code" => 450, "description" => "Invalid invoice"}})
    end)

    assert {:cancel, _rejected} =
             perform_job(SubmissionWorker, %{
               "action" => "verify",
               "organization_id" => scope.tenant,
               "sales_invoice_id" => invoice.id,
               "session_reference" => "SESSION-REF",
               "invoice_reference" => "INVOICE-REF"
             })

    kept = SalesInvoice.by_id!(invoice.id, scope: scope)
    assert kept.invoice_number == invoice.invoice_number
    assert kept.locked_at == nil
    assert kept.ksef_number == nil
    rejected_hash = :sha256 |> :crypto.hash("<Faktura/>") |> Base.encode64()
    assert kept.ksef_rejected_offline_hash == rejected_hash

    # A correction names the KSeF number of the invoice it corrects.
    assert {:error, %Invalid{errors: errors}} =
             Invoicing.correct_sales_invoice(
               %{original_invoice_id: invoice.id, invoice_number: "FK/1/2026"},
               scope: scope
             )

    assert Enum.any?(
             errors,
             &(&1.field == :original_invoice_id and
                 &1.message == SubmissionInfo.awaiting_ksef_message())
           )

    # Sent again, the document is rendered anew and names the rejected one.
    capture_submissions!(self())
    assert {:ok, _resent} = SalesInvoice.resend_to_ksef(kept, scope: scope)

    corrected = SalesInvoice.by_id!(invoice.id, scope: scope)
    assert corrected.ksef_offline_xml =~ "<P_2>#{invoice.invoice_number}</P_2>"

    assert_received {:sent,
                     %{
                       "offlineMode" => true,
                       "hashOfCorrectedInvoice" => ^rejected_hash,
                       "invoiceHash" => sent_hash
                     }}

    assert sent_hash == :sha256 |> :crypto.hash(corrected.ksef_offline_xml) |> Base.encode64()
  end

  test "issues a correction in offline24 mode once KSeF numbered the invoice it corrects", %{
    scope: scope
  } do
    InvoicingFixtures.accept_ksef_submissions!(scope.tenant)
    turn_on_offline_mode!(scope.tenant, Credential.get_internal!(scope: ksef_scope(scope.tenant)))
    test_process = self()

    original =
      issue_input()
      |> Map.merge(%{
        issue_date: LocalDate.today(),
        seller_nip: "1234567890",
        seller_display_name: "Seller",
        seller_address: "Seller address",
        ksef_number: "1234567890-20261201-ABCDEF123456-AB",
        ksef_invoice_checksum: "checksum"
      })
      |> InvoicingFixtures.seed_sales_invoice!(scope: scope)

    capture_submissions!(test_process)

    [item] = issue_input().sales_invoice_items

    assert {:ok, correction} =
             SalesInvoice.correct(
               %{
                 original_invoice_id: original.id,
                 invoice_number: "FK/#{System.unique_integer([:positive])}",
                 correction_reason: "Zmiana ceny",
                 sales_invoice_items: [%{item | unit_price: Decimal.new("50.00")}]
               },
               scope: scope
             )

    corrected = SalesInvoice.by_id!(correction.id, scope: scope)
    assert corrected.ksef_offline_xml =~ ~r|<RodzajFaktury>\s*KOR\s*</RodzajFaktury>|
    assert corrected.ksef_offline_xml =~ original.ksef_number
    assert_received {:sent, %{"offlineMode" => true, "invoiceHash" => sent_hash}}
    assert sent_hash == :sha256 |> :crypto.hash(corrected.ksef_offline_xml) |> Base.encode64()

    # While KSeF has not numbered an offline correction, the next one would build on it unseen,
    # also when an earlier accepted correction is the latest one KSeF knows.
    Ash.Seed.update!(corrected, %{ksef_number: nil, locked_at: nil})

    InvoicingFixtures.seed_sales_invoice!(
      Map.merge(
        Map.take(original, [
          :issue_date,
          :sale_date,
          :due_date,
          :payment_method,
          :currency,
          :seller_nip,
          :seller_display_name,
          :seller_address,
          :buyer_type,
          :buyer_id,
          :buyer_full_name,
          :buyer_address,
          :buyer_country
        ]),
        %{
          invoice_number: "FK/#{System.unique_integer([:positive])}",
          ksef_invoice_kind: :kor,
          corrected_invoice_id: original.id,
          ksef_number: "1234567890-20261201-ABCDEF654321-CD",
          locked_at: DateTime.utc_now(:second)
        }
      ),
      scope: scope
    )

    assert {:error, %Invalid{errors: errors}} =
             SalesInvoice.correct(
               %{
                 original_invoice_id: original.id,
                 invoice_number: "FK/#{System.unique_integer([:positive])}",
                 correction_reason: "Zmiana ceny",
                 sales_invoice_items: [%{item | unit_price: Decimal.new("40.00")}]
               },
               scope: scope
             )

    assert Enum.any?(
             errors,
             &(&1.field == :original_invoice_id and
                 &1.message == SubmissionInfo.awaiting_ksef_message())
           )
  end

  test "e-mails an offline24 invoice when it is issued, not again when KSeF accepts it", %{
    scope: scope
  } do
    InvoicingFixtures.connect_ksef!(scope.tenant)
    turn_on_offline_mode!(scope.tenant, Credential.get_internal!(scope: ksef_scope(scope.tenant)))

    Oban.Testing.with_testing_mode(:manual, fn ->
      input =
        Map.merge(issue_input(), %{should_send_emails: true, buyer_email: "anna@example.com"})

      assert {:ok, invoice} = Invoicing.issue_sales_invoice(%{input: input}, scope: scope)
      assert [_email] = all_enqueued(worker: SalesInvoiceEmailWorker)

      processor = %Scope{
        actor: %SystemActor{org_id: scope.tenant, role: :sales_invoice_processor},
        tenant: scope.tenant
      }

      confirmed = Ash.Seed.update!(invoice, %{ksef_number: "KSEF-OFFLINE"})
      assert {:ok, :skipped} = Communication.dispatch(confirmed, :ksef_confirmed, processor)
    end)
  end

  test "signs the issuer code of an offline24 invoice with the Offline certificate", %{
    scope: scope
  } do
    InvoicingFixtures.connect_ksef!(scope.tenant)
    private_key = X509.PrivateKey.new_ec(:secp256r1)

    certificate =
      private_key |> X509.Certificate.self_signed("/C=PL/CN=Offline") |> X509.Certificate.to_pem()

    turn_on_offline_mode!(
      scope.tenant,
      Credential.get_internal!(scope: ksef_scope(scope.tenant)),
      certificate_credentials(certificate, X509.PrivateKey.to_pem(private_key))
    )

    invoice = %SalesInvoice{
      organization_id: scope.tenant,
      seller_nip: "1234563218",
      issue_date: ~D[2026-12-01],
      ksef_offline_xml: "<Faktura/>"
    }

    hash = Ksef.compute_fa3_checksum("<Faktura/>")
    base_url = Application.fetch_env!(:firmowid, :ksef)[:qr_code_base_url]
    %{invoice: invoice_code, certificate: certificate_code} = Ksef.offline_codes(invoice)

    assert invoice_code == "#{base_url}/invoice/1234563218/01-12-2026/#{hash}"

    # KSeF verifies the signature over the link without its scheme.
    [signed, signature] =
      Regex.run(~r|^https://(.+)/([^/]+)$|, certificate_code, capture: :all_but_first)

    assert signed =~ ~r|/certificate/Nip/1234563218/1234563218/[0-9A-F]{16,}/#{hash}$|
    <<r::unsigned-big-256, s::unsigned-big-256>> = Base.url_decode64!(signature, padding: false)
    der = :public_key.der_encode(:"ECDSA-Sig-Value", {:"ECDSA-Sig-Value", r, s})
    assert :public_key.verify(signed, :sha256, der, X509.PublicKey.derive(private_key))
  end

  describe "against the KSeF test environment" do
    @describetag :external

    # KSeF test accepts a self-signed company seal for any valid NIP.
    @tag timeout: 240_000
    test "KSeF verifies the codes of an offline24 invoice and accepts its frozen document", %{
      scope: scope
    } do
      connect_to_ksef_test!(scope)

      invoice =
        Oban.Testing.with_testing_mode(:manual, fn ->
          OfflineCertificate.request!(scope: scope)
          [request] = all_enqueued(worker: CertificateEnrollmentWorker)
          assert :ok = perform_job(CertificateEnrollmentWorker, request.args)

          [poll] =
            all_enqueued(
              worker: CertificateEnrollmentWorker,
              args: %{action: "poll_offline_certificate"}
            )

          poll_until_done(CertificateEnrollmentWorker, poll.args, 30)

          {:ok, invoice} = Invoicing.issue_sales_invoice(%{input: issue_input()}, scope: scope)

          # KOD II is checked against the certificate before KSeF has the invoice.
          %{certificate: certificate_code} = Ksef.offline_codes(invoice)
          assert Req.get!(certificate_code, retry: false).body =~ "Weryfikacja prawidłowa"

          [submit] = all_enqueued(worker: SubmissionWorker)
          assert :ok = perform_job(SubmissionWorker, submit.args)
          [verify] = all_enqueued(worker: SubmissionWorker, args: %{action: "verify"})
          poll_until_done(SubmissionWorker, verify.args, 30)
          invoice
        end)

      confirmed = SalesInvoice.by_id!(invoice.id, scope: scope)
      assert confirmed.ksef_number

      assert confirmed.ksef_invoice_checksum ==
               :sha256 |> :crypto.hash(confirmed.ksef_offline_xml) |> Base.encode64()
    end

    @tag timeout: 240_000
    test "KSeF accepts the technical correction of an offline24 invoice it rejected", %{
      scope: scope
    } do
      credential = connect_to_ksef_test!(scope)
      turn_on_offline_mode!(scope.tenant, credential)

      {invoice, broken} =
        Oban.Testing.with_testing_mode(:manual, fn ->
          {:ok, invoice} = Invoicing.issue_sales_invoice(%{input: issue_input()}, scope: scope)

          # A document KSeF's schema refuses, as a fault in Firmowid's rendering would produce.
          broken =
            invoice.ksef_offline_xml
            |> String.replace("<P_15>", "<P_15X>")
            |> String.replace("</P_15>", "</P_15X>")

          Ash.Seed.update!(invoice, %{ksef_offline_xml: broken})

          [submit] = all_enqueued(worker: SubmissionWorker)
          assert :ok = perform_job(SubmissionWorker, submit.args)
          [verify] = all_enqueued(worker: SubmissionWorker, args: %{action: "verify"})
          assert {:cancel, _rejected} = poll_until_done(SubmissionWorker, verify.args, 30)

          rejected = SalesInvoice.by_id!(invoice.id, scope: scope)

          assert rejected.ksef_rejected_offline_hash ==
                   :sha256 |> :crypto.hash(broken) |> Base.encode64()

          # Oban finishes the jobs a manual test performs only in the test process.
          {:ok, _count} = Oban.cancel_all_jobs(Oban.Job)
          {:ok, _resent} = SalesInvoice.resend_to_ksef(rejected, scope: scope)

          [resubmit] =
            all_enqueued(worker: SubmissionWorker, args: %{action: "submit"}) -- [submit]

          assert :ok = perform_job(SubmissionWorker, resubmit.args)

          [reverify] =
            all_enqueued(worker: SubmissionWorker, args: %{action: "verify"}) -- [verify]

          assert :ok = poll_until_done(SubmissionWorker, reverify.args, 30)
          {invoice, broken}
        end)

      corrected = SalesInvoice.by_id!(invoice.id, scope: scope)
      assert corrected.ksef_number

      # The invoice code the buyer got with the rejected document leads to the corrected one.
      %{invoice: rejected_code} = Ksef.offline_codes(%{corrected | ksef_offline_xml: broken})

      page = Req.get!(rejected_code, retry: false).body
      assert page =~ "Faktura znajduje się w KSeF"
      assert page =~ corrected.ksef_number
    end
  end

  defp connect_to_ksef_test!(scope) do
    original_config = Application.fetch_env!(:firmowid, :ksef)
    Application.put_env(:firmowid, :ksef, Keyword.put(original_config, :request_options, []))
    on_exit(fn -> Application.put_env(:firmowid, :ksef, original_config) end)

    # KSeF refuses the leading zero of the fixture organization's NIP.
    nip = random_nip()

    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{nip: nip})

    {seal, seal_key} = company_seal(nip)

    assert {:ok, %{access_token: access_token}} =
             ApiClient.auth_with_ksef_certificate(nip, seal, seal_key, nil)

    Cachex.put(:ksef, {:access_token, scope.tenant}, access_token)

    Ash.Seed.seed!(Credential, %{
      organization_id: scope.tenant,
      status: :working,
      auth_type: :certificate,
      credentials: certificate_credentials(seal, seal_key)
    })
  end

  # Accepts every submission and sends the test process what each sending carried.
  defp capture_submissions!(test_process) do
    Req.Test.stub(:ksef_api, fn conn ->
      case {conn.method, String.replace_prefix(conn.request_path, "/v2", "")} do
        {"POST", "/sessions/online"} ->
          Req.Test.json(Plug.Conn.put_status(conn, 201), %{"referenceNumber" => "SESSION-REF"})

        {"POST", "/sessions/online/SESSION-REF/invoices"} ->
          send(test_process, {:sent, conn.body_params})
          Req.Test.json(Plug.Conn.put_status(conn, 202), %{"referenceNumber" => "INVOICE-REF"})

        {"POST", "/sessions/online/SESSION-REF/close"} ->
          Plug.Conn.send_resp(conn, 204, "")

        {"GET", "/sessions/SESSION-REF/invoices/INVOICE-REF"} ->
          Req.Test.json(conn, %{
            "status" => %{"code" => 200},
            "ksefNumber" => "KSEF-OFFLINE",
            "acquisitionDate" => DateTime.to_iso8601(DateTime.utc_now()),
            "invoiceHash" => "verified-hash"
          })
      end
    end)
  end

  defp poll_until_done(worker, args, attempts_left) do
    case perform_job(worker, args) do
      {:snooze, _seconds} when attempts_left > 0 ->
        Process.sleep(2_000)
        poll_until_done(worker, args, attempts_left - 1)

      result ->
        result
    end
  end

  # An issued Offline certificate turns offline24 mode on; only the issuer code needs its key.
  defp turn_on_offline_mode!(organization_id, credential, certificate \\ nil) do
    Ash.Seed.seed!(OfflineCertificate, %{
      organization_id: organization_id,
      credential_id: credential.id,
      certificate: certificate,
      expires_on: Date.add(LocalDate.today(), 365)
    })
  end

  defp issue_input do
    %{
      invoice_type: :poland,
      invoice_number: "FV/#{System.unique_integer([:positive])}/#{System.os_time(:second)}",
      sale_date: LocalDate.today(),
      due_date: Date.add(LocalDate.today(), 14),
      payment_method: :cash,
      currency: "PLN",
      buyer_type: :company,
      buyer_id: "1234563218",
      buyer_full_name: "Acme Sp. z o.o.",
      buyer_address: "ul. Przykładowa 1, 00-001 Warszawa",
      buyer_country: "PL",
      sales_invoice_items: [
        %{
          index: 0,
          name: "Usługa",
          quantity: Decimal.new(1),
          unit: "szt.",
          unit_price: Decimal.new("100.00"),
          vat_rate: "23"
        }
      ]
    }
  end

  defp ksef_scope(organization_id) do
    %Scope{
      actor: %SystemActor{org_id: organization_id, role: :ksef_session},
      tenant: organization_id
    }
  end
end
