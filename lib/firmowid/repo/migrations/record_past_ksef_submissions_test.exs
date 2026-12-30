defmodule Firmowid.Repo.Migrations.RecordPastKsefSubmissionsTest do
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.InvoicingFixtures

  alias Firmowid.Invoicing.SalesInvoiceKsefSubmission
  alias Firmowid.Ksef.SubmissionInfo
  alias Firmowid.Repo
  alias Firmowid.Repo.Migrations.RecordPastKsefSubmissions
  alias Firmowid.Scope

  @sent_at ~U[2026-03-02 15:27:54.266180Z]
  @ended_at ~U[2026-03-02 15:27:54.394615Z]

  test "keeps what an invoice shows of its KSeF submission after the submission jobs are gone" do
    admin = admin_fixture()

    accepted =
      submitted_invoice!(admin, %{
        ksef_number: "KSEF-1",
        ksef_session_reference_number: "SESSION-1"
      })

    rejected = submitted_invoice!(admin, %{ksef_session_reference_number: "SESSION-2"})
    deleted_id = Ash.UUIDv7.generate()

    verification_job!(accepted, %{state: "completed", completed_at: @ended_at})
    rejected_job!(rejected)

    # KSeF refused the accepted invoice first; it may have been issued again under another number.
    rejected_job!(%{accepted | ksef_session_reference_number: "SESSION-0"}, %{
      inserted_at: DateTime.shift(@sent_at, day: -1),
      cancelled_at: DateTime.shift(@ended_at, day: -1)
    })

    insert_job!(%{
      state: "discarded",
      discarded_at: @ended_at,
      args: %{
        "action" => "submit",
        "organization_id" => admin.member.organization_id,
        "sales_invoice_id" => deleted_id
      },
      errors: [error("** (RuntimeError) Refresh token expired")]
    })

    before = SubmissionInfo.for_invoices([accepted, rejected])

    assert [
             %{status: :submitted, confirmed_at: @ended_at},
             %{status: :failed, failed_at: @ended_at, error: error}
           ] =
             before

    assert error =~ "Invalid NIP; Missing P_12"

    migrate!()
    migrate!()
    Repo.delete_all(Oban.Job, oban_jobs: true)

    assert SubmissionInfo.for_invoices([accepted, rejected]) == before

    recorded = Repo.all(SalesInvoiceKsefSubmission)
    assert length(recorded) == 4

    assert %{outcome: :rejected, invoice_number: nil} =
             Enum.find(recorded, &(&1.session_reference == "SESSION-0"))

    assert %{outcome: :rejected, error_code: 450, error_description: "Invalid invoice"} =
             Enum.find(recorded, &(&1.submitted_invoice_id == rejected.id))

    assert %{outcome: :failed, sales_invoice_id: nil, submitted_at: @sent_at} =
             Enum.find(recorded, &(&1.submitted_invoice_id == deleted_id))
  end

  defp migrate! do
    Ecto.Migration.Runner.run(
      Repo,
      Repo.config(),
      20_261_230_021_500,
      RecordPastKsefSubmissions,
      :forward,
      :up,
      :up,
      log: false
    )
  end

  defp submitted_invoice!(admin, attrs) do
    seed_sales_invoice!(
      Map.merge(
        %{
          invoice_number: "FV/#{System.unique_integer([:positive])}",
          sales_invoice_items: [
            %{
              name: "Service",
              quantity: Decimal.new(1),
              unit: "szt",
              unit_price: Decimal.new(100)
            }
          ]
        },
        attrs
      ),
      scope: %Scope{actor: admin, tenant: admin.member.organization_id}
    )
  end

  defp rejected_job!(invoice, attrs \\ %{}) do
    reason =
      {:invoice_processing_failed, 450,
       %{
         "code" => 450,
         "description" => "Invalid invoice",
         "details" => ["Invalid NIP", "Missing P_12"]
       }}

    verification_job!(
      invoice,
      Map.merge(
        %{
          state: "cancelled",
          cancelled_at: @ended_at,
          errors: [
            error("** (Oban.PerformError) Firmowid.Ksef.SubmissionWorker failed with #{inspect({:cancel, reason})}")
          ]
        },
        attrs
      )
    )
  end

  defp verification_job!(invoice, attrs) do
    insert_job!(
      Map.put(attrs, :args, %{
        "action" => "verify",
        "organization_id" => invoice.organization_id,
        "sales_invoice_id" => invoice.id,
        "session_reference" => invoice.ksef_session_reference_number,
        "invoice_reference" => "INVOICE-REF"
      })
    )
  end

  defp insert_job!(attrs) do
    Oban.Job
    |> struct!(
      Map.merge(
        %{
          worker: "Firmowid.Ksef.Workers.SubmissionWorker",
          queue: "ksef_submissions",
          inserted_at: @sent_at,
          scheduled_at: @sent_at,
          attempted_at: @sent_at,
          attempt: 1,
          max_attempts: 3
        },
        attrs
      )
    )
    |> Repo.insert!(oban_jobs: true, prefix: "oban")
  end

  defp error(text), do: %{"at" => DateTime.to_iso8601(@ended_at), "attempt" => 1, "error" => text}
end
