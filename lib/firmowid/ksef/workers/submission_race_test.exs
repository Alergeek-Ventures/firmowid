defmodule Firmowid.Ksef.Workers.SubmissionRaceTest do
  @moduledoc """
  Checks that of two jobs that would send the same invoice to KSeF at once only one does.
  """

  # The races need independent connections; sandboxed async tests can exhaust the pool.
  use Firmowid.DataCase, async: false

  import Ecto.Query, only: [where: 3]
  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures
  import Firmowid.Test.Support.LockRace

  alias Ecto.Adapters.SQL.Sandbox
  alias Firmowid.Core
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Ksef.Workers.SubmissionWorker
  alias Firmowid.Repo
  alias Firmowid.Scope

  @timeout 10_000
  @invoice_read ["SELECT", "FROM \"sales_invoices\""]
  @invoice_locked ["UPDATE \"sales_invoices\""]

  setup do
    owner = independently(&admin_fixture/0)
    organization_id = owner.member.organization_id
    independently(fn -> InvoicingFixtures.connect_ksef!(organization_id) end)
    InvoicingFixtures.accept_ksef_submissions!(organization_id)

    on_exit(fn ->
      Cachex.clear(:ksef)
      remove(owner)
    end)

    Process.put(:oban_testing, :manual)
    %{scope: %Scope{actor: owner, tenant: organization_id}}
  end

  test "two jobs that start at once send the invoice once", %{scope: scope} do
    invoice = issued_invoice!(scope, %{})
    count_sendings()

    first = paused(@invoice_locked, fn -> submit(invoice, 1) end)
    second = blocked(fn -> submit(invoice, 2) end)

    assert {:ok, :ok} = resume(first)
    assert {:cancel, :invoice_already_submitted} = Task.await(second, @timeout)

    assert_received {:sent, _body}
    refute_received {:sent, _body}
    assert [%{"action" => "verify"}] = queued(invoice, "verify")

    assert %{locked_at: %DateTime{}, ksef_invoice_checksum: "pending_ref:INVOICE-REF"} =
             independently(fn -> SalesInvoice.by_id!(invoice.id, scope: scope) end)
  end

  test "a job sends the invoice as it is once the job holds it", %{scope: scope} do
    invoice = issued_invoice!(scope, %{ksef_offline_xml: "<Faktura/>"})
    count_sendings()

    job = paused(@invoice_read, fn -> submit(invoice, 1) end)
    # Another sending ended meanwhile: KSeF rejected the document, which this one has to name.
    independently(fn ->
      Ash.Seed.update!(invoice, %{ksef_rejected_offline_hash: "REJECTED-HASH"})
    end)

    assert {:ok, :ok} = resume(job)
    assert_received {:sent, %{"hashOfCorrectedInvoice" => "REJECTED-HASH"}}
  end

  test "two verifications of an invoice KSeF cancelled on its side queue one sending", %{
    scope: scope
  } do
    invoice = awaiting_invoice!(scope)
    cancel_processing()

    first = paused(@invoice_read, fn -> verify(invoice) end)
    assert :ok = independently(fn -> verify(invoice) end)

    assert {:ok, :ok} = resume(first)

    assert [%{"resends" => 1}] = queued(invoice, "submit")
  end

  test "a verification that lost does not record a retry of an invoice the other one withdrew", %{
    scope: scope
  } do
    invoice = awaiting_invoice!(scope)
    cancel_processing()

    first = paused(@invoice_read, fn -> verify(invoice) end)
    assert {:cancel, :retry} = independently(fn -> verify(invoice, %{"resends" => 3}) end)
    assert {:ok, :ok} = resume(first)

    assert [] = queued(invoice, "submit")

    assert %{invoice_number: nil, ksef_submissions: [%{will_retry: false}]} =
             independently(fn ->
               SalesInvoice.by_id!(invoice.id, scope: scope, load: :ksef_submissions)
             end)
  end

  defp submit(invoice, job_id), do: perform(invoice, %{"action" => "submit"}, job_id)

  defp verify(invoice, args \\ %{}) do
    sending = %{
      "action" => "verify",
      "session_reference" => "SESSION-REF",
      "invoice_reference" => "INVOICE-REF"
    }

    perform(invoice, Map.merge(sending, args), 1)
  end

  defp perform(invoice, args, job_id) do
    job = %Oban.Job{
      id: job_id,
      args:
        Map.merge(args, %{
          "organization_id" => invoice.organization_id,
          "sales_invoice_id" => invoice.id
        }),
      attempt: 1,
      max_attempts: 3,
      attempted_at: DateTime.utc_now(),
      inserted_at: DateTime.utc_now()
    }

    # Oban runs a job inline unless every process that leads to its insert says otherwise.
    Process.put(:oban_testing, :manual)
    SubmissionWorker.perform(job)
  end

  defp queued(invoice, action) do
    independently(fn ->
      Oban.Job
      |> jobs_of(invoice.organization_id)
      |> where([job], job.args["action"] == ^action)
      |> Repo.all(oban_jobs: true)
      |> Enum.map(& &1.args)
    end)
  end

  # Ash names the organization `tenant` in the jobs a change of the invoice queues, such as the tax forecast.
  defp jobs_of(query, organization_id) do
    where(
      query,
      [job],
      job.args["organization_id"] == ^organization_id or job.args["tenant"] == ^organization_id
    )
  end

  # KSeF takes every invoice, and the test is told of each.
  defp count_sendings do
    test = self()

    Req.Test.stub(:ksef_api, fn conn ->
      case String.replace_prefix(conn.request_path, "/v2", "") do
        "/sessions/online" ->
          Req.Test.json(Plug.Conn.put_status(conn, 201), %{"referenceNumber" => "SESSION-REF"})

        "/sessions/online/SESSION-REF/invoices" ->
          send(test, {:sent, conn.body_params})
          Req.Test.json(Plug.Conn.put_status(conn, 202), %{"referenceNumber" => "INVOICE-REF"})

        "/sessions/online/SESSION-REF/close" ->
          Plug.Conn.send_resp(conn, 204, "")
      end
    end)
  end

  # KSeF cancels the processing on its side and asks to send the invoice again.
  defp cancel_processing do
    Req.Test.stub(:ksef_api, fn conn ->
      Req.Test.json(conn, %{"status" => %{"code" => 550, "description" => "Cancelled"}})
    end)
  end

  defp awaiting_invoice!(scope) do
    issued_invoice!(scope, %{
      locked_at: DateTime.utc_now(:second),
      ksef_session_reference_number: "SESSION-REF",
      ksef_invoice_checksum: "pending_ref:INVOICE-REF"
    })
  end

  defp issued_invoice!(scope, attrs) do
    independently(fn ->
      %{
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
        sales_invoice_items: [
          %{name: "Service", quantity: Decimal.new(1), unit: "szt", unit_price: Decimal.new(100)}
        ]
      }
      |> Map.merge(attrs)
      |> InvoicingFixtures.seed_sales_invoice!(scope: scope)
    end)
  end

  defp remove(owner) do
    organization_id = owner.member.organization_id

    Sandbox.unboxed_run(Repo, fn ->
      with_log(fn ->
        Oban.Job |> jobs_of(organization_id) |> Repo.delete_all(oban_jobs: true)
        organization = Core.get_organization!(organization_id, authorize?: false)
        assert :ok = Core.destroy_organization(organization, actor: with_session_claims(owner))
        assert :ok = Core.destroy_user(owner, actor: with_session_claims(owner))
      end)
    end)
  end
end
