defmodule Firmowid.Blobs.BlobsTest do
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.Test.Support.OpenAIEnrichmentTestHelpers

  alias Ash.Error.Forbidden
  alias Firmowid.Blobs
  alias Firmowid.Blobs.Blob
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.S3Client
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Timetracker.HoursRecord
  alias Firmowid.Timetracker.LeaveRequest

  setup do
    user = admin_fixture()
    scope = %Scope{actor: user, tenant: user.member.organization_id}
    %{user: user, scope: scope}
  end

  describe "create_blob" do
    test "uploads file to S3 and creates a blob record", %{user: user, scope: scope} do
      {:ok, path} = Briefly.create()
      File.write!(path, "hello from blob test")

      assert {:ok, blob} = Blobs.create_blob(path, "text/plain", "test.txt", scope: scope)

      assert blob.original_filename == "test.txt"
      assert blob.blob_path =~ ~r"^#{user.member.organization_id}/.+\.txt$"
      assert blob.blob_checksum
    end

    test "computes correct SHA-256 checksum", %{scope: scope} do
      content = "deterministic\r\ncontent for checksum\r\n"
      {:ok, path} = Briefly.create()
      File.write!(path, content)

      expected_checksum =
        :sha256
        |> :crypto.hash(content)
        |> Base.encode16()
        |> String.downcase()

      assert {:ok, blob} =
               Blobs.create_blob(path, "application/pdf", "invoice.pdf", scope: scope)

      assert blob.blob_checksum == expected_checksum
    end

    test "serves a client's file only as a passive type and never as XML", %{scope: scope} do
      {:ok, path} = Briefly.create()
      File.write!(path, ~s(<html xmlns="http://www.w3.org/1999/xhtml"><script>1</script></html>))

      for {content_type, filename, sent_type, extension} <- [
            {"application/pdf", "skan.pdf", "application/pdf", ".pdf"},
            {"application/pdf", "skan", "application/pdf", ".pdf"},
            # A KSeF invoice keeps its path for the preview and is sent as text.
            {"application/xml", "faktura.xml", "text/plain", ".xml"},
            {"application/xml", "skan.pdf", "application/octet-stream", ".bin"},
            {"image/SVG+xml;x=1", "obraz.png", "application/octet-stream", ".bin"},
            {"image/x-anything", "obraz.png", "application/octet-stream", ".bin"},
            {"text/html", "skan.html", "application/octet-stream", ".bin"}
          ] do
        {:ok, blob} = Blobs.create_or_reuse_blob(path, content_type, filename, scope: scope)
        %{url: url} = Ash.load!(blob, :url, scope: scope)

        assert Req.get!(url, retry: false, decode_body: false).headers["content-type"] ==
                 [sent_type]

        assert Path.extname(blob.blob_path) == extension

        Blobs.destroy_blob(blob, scope: scope)
      end
    end
  end

  describe "get_blob" do
    test "retrieves an uploaded blob", %{scope: scope} do
      {:ok, path} = Briefly.create()
      File.write!(path, "get blob test")

      {:ok, blob} = Blobs.create_blob(path, "text/plain", "get-me.txt", scope: scope)

      fetched = Blobs.get_blob!(blob.id, scope: scope)
      assert fetched.id == blob.id
      assert fetched.original_filename == "get-me.txt"
    end
  end

  describe "destroy_blob" do
    test "deletes blob record and S3 object", %{scope: scope} do
      {:ok, path} = Briefly.create()
      File.write!(path, "delete me")

      {:ok, blob} = Blobs.create_blob(path, "text/plain", "delete-me.txt", scope: scope)

      assert :ok = Blobs.destroy_blob(blob, scope: scope)

      assert_raise Ash.Error.Invalid, fn ->
        Blobs.get_blob!(blob.id, scope: scope)
      end

      assert {:ok, false} = S3Client.object_exists?(blob.blob_path)
    end

    test "keeps the S3 object when the surrounding transaction rolls back", %{scope: scope} do
      {:ok, path} = Briefly.create()
      File.write!(path, "keep me")

      {:ok, blob} = Blobs.create_blob(path, "text/plain", "keep-me.txt", scope: scope)

      Oban.Testing.with_testing_mode(:manual, fn ->
        assert {:error, :later_step_failed} =
                 Repo.transaction(fn ->
                   :ok = Blobs.destroy_blob(blob, scope: scope)
                   Repo.rollback(:later_step_failed)
                 end)

        assert %{success: 0} = Oban.drain_queue(queue: :document_blobs, with_scheduled: true)
        assert Blobs.get_blob!(blob.id, scope: scope)
        assert {:ok, true} = S3Client.object_exists?(blob.blob_path)
      end)
    end
  end

  describe "url calculation" do
    test "returns a presigned URL for the blob", %{scope: scope} do
      {:ok, path} = Briefly.create()
      File.write!(path, "url test")

      {:ok, blob} = Blobs.create_blob(path, "text/plain", "url-test.txt", scope: scope)

      blob_with_url = Blobs.get_blob!(blob.id, load: [:url], scope: scope)
      assert blob_with_url.url =~ "firmowid-uploads"
      assert blob_with_url.url =~ blob.blob_path
      assert blob_with_url.url =~ "X-Amz-Signature"
    end
  end

  describe "get_processing_blobs_count" do
    test "the roles that read cost invoices count their organization's cost invoice files, scoped to a transaction on request",
         %{user: admin} do
      org_id = admin.member.organization_id
      transaction_id = Ash.UUIDv7.generate()

      seed = fn organization_id, target, metadata ->
        unique = System.unique_integer([:positive])

        Ash.Seed.seed!(Blob, %{
          organization_id: organization_id,
          blob_path: "#{organization_id}/count-#{unique}.pdf",
          blob_checksum: "count-#{unique}",
          original_filename: "count.pdf",
          processing_target: target,
          processing_state: :pending,
          processing_metadata: metadata
        })
      end

      seed.(org_id, :cost_invoice, %{"transaction_id" => transaction_id})
      seed.(org_id, :cost_invoice, %{})
      seed.(org_id, :employment_contract, %{})
      seed.(admin_fixture().member.organization_id, :cost_invoice, %{})

      count = fn user, target, transaction_id ->
        Blobs.get_processing_blobs_count(
          target,
          Scope.new!(user, org_id),
          transaction_id
        )
      end

      for role <- [:accountant, :invoicing] do
        user = user_in_org_fixture(org_id, %{role: role})
        assert count.(user, :cost_invoice, nil) == 2
        assert count.(user, :cost_invoice, transaction_id) == 1
        assert count.(user, :employment_contract, nil) == 0
      end

      assert count.(admin, :cost_invoice, nil) == 2
      assert count.(user_in_org_fixture(org_id, %{role: :employee}), :cost_invoice, nil) == 0
    end
  end

  describe "read policy" do
    test "a member reads a file only through a record they may read", %{user: admin} do
      org_id = admin.member.organization_id
      owner = user_in_org_fixture(org_id)
      colleague = user_in_org_fixture(org_id)

      blob =
        Ash.Seed.seed!(Blob, %{
          blob_path: "#{org_id}/hours-record.pdf",
          blob_checksum: "hours-record-checksum",
          original_filename: "hours-record.pdf",
          organization_id: org_id
        })

      Repo.insert!(
        %HoursRecord{
          id: Ash.UUIDv7.generate(),
          member_id: owner.member.id,
          blob_id: blob.id,
          month: 3,
          year: 2025,
          number_of_hours: 160,
          organization_id: org_id
        },
        skip_organization_id: true
      )

      read = fn user ->
        Blobs.get_blob(blob.id, scope: Scope.new!(user, org_id), not_found_error?: false)
      end

      assert {:ok, %Blob{}} = read.(owner)
      assert {:ok, %Blob{}} = read.(admin)
      assert {:ok, nil} = read.(colleague)
    end

    test "the leave notifier reads only files attached to leave requests", %{user: admin} do
      org_id = admin.member.organization_id

      scope = %Scope{
        actor: %SystemActor{org_id: org_id, role: :leave_notifier},
        tenant: org_id
      }

      seed = fn checksum ->
        Ash.Seed.seed!(Blob, %{
          blob_path: "#{org_id}/#{checksum}.pdf",
          blob_checksum: checksum,
          original_filename: "#{checksum}.pdf",
          organization_id: org_id
        })
      end

      attachment = seed.("leave-attachment")
      contract = seed.("another-document")

      Ash.Seed.seed!(LeaveRequest, %{
        id: Ash.UUIDv7.generate(),
        member_id: admin.member.id,
        organization_id: org_id,
        blob_id: attachment.id,
        starts_on: ~D[2026-03-02],
        ends_on: ~D[2026-03-03],
        category: :absence,
        reason: :rest,
        status: :pending
      })

      assert {:ok, %Blob{}} = Blobs.get_blob(attachment.id, scope: scope, not_found_error?: false)
      assert {:ok, nil} = Blobs.get_blob(contract.id, scope: scope, not_found_error?: false)
    end

    test "a file no record holds is readable only while it is fresh", %{user: admin} do
      org_id = admin.member.organization_id
      member_scope = Scope.new!(user_in_org_fixture(org_id), org_id)
      now = DateTime.truncate(DateTime.utc_now(), :second)

      seed = fn checksum, inserted_at ->
        Ash.Seed.seed!(Blob, %{
          blob_path: "#{org_id}/#{checksum}.pdf",
          blob_checksum: checksum,
          original_filename: "#{checksum}.pdf",
          organization_id: org_id,
          inserted_at: inserted_at
        })
      end

      fresh = seed.("fresh-upload", now)
      detached = seed.("detached-long-ago", DateTime.shift(now, hour: -2))

      assert {:ok, %Blob{}} =
               Blobs.get_blob(fresh.id, scope: member_scope, not_found_error?: false)

      assert {:ok, nil} =
               Blobs.get_blob(detached.id, scope: member_scope, not_found_error?: false)
    end

    test "a member uploading a file held by a record they cannot read reuses it", %{user: admin} do
      org_id = admin.member.organization_id
      owner = user_in_org_fixture(org_id)
      colleague_scope = Scope.new!(user_in_org_fixture(org_id), org_id)

      {:ok, path} = Briefly.create()
      File.write!(path, "the same receipt")

      {:ok, blob} =
        Blobs.create_blob(path, "text/plain", "receipt.txt", scope: Scope.new!(owner, org_id))

      Repo.insert!(
        %HoursRecord{
          id: Ash.UUIDv7.generate(),
          member_id: owner.member.id,
          blob_id: blob.id,
          month: 4,
          year: 2025,
          number_of_hours: 160,
          organization_id: org_id
        },
        skip_organization_id: true
      )

      assert {:ok, nil} = Blobs.get_blob(blob.id, scope: colleague_scope, not_found_error?: false)

      assert {:ok, %Blob{id: reused_id}} =
               Blobs.create_or_reuse_blob(path, "text/plain", "receipt.txt", scope: colleague_scope)

      assert reused_id == blob.id
    end
  end

  describe "create_or_retry_cost_invoice_blob" do
    test "requeues processing for a duplicate failed cost invoice blob", %{user: admin} do
      accountant =
        user_fixture(%{role: :accountant, organization_id: admin.member.organization_id})

      scope = Scope.new!(accountant, accountant.member.organization_id)

      stub_openai_document_extraction({:ok, %{"document_type" => "invalid"}})

      {:ok, path} = Briefly.create()
      File.write!(path, "requeue me")

      assert {:ok, %Blob{} = blob} =
               Blobs.create_or_retry_cost_invoice_blob(path, "text/plain", "retry-me.txt", scope: scope)

      failed_blob = Blobs.get_blob!(blob.id, scope: scope)
      assert failed_blob.processing_state == :failed

      assert {:ok, :blob_reprocessing_started} =
               Blobs.create_or_retry_cost_invoice_blob(
                 path,
                 "text/plain",
                 "retry-me-again.txt",
                 scope: scope
               )
    end

    test "recognizes a photo of an invoice uploaded again", %{scope: scope} do
      stub_openai_document_extraction({:ok, %{"document_type" => "invalid"}})

      {:ok, path} = Briefly.create(extname: ".png")
      File.cp!("priv/static/images/favicon.png", path)

      assert {:ok, %Blob{id: id} = blob} =
               Blobs.create_or_retry_cost_invoice_blob(path, "image/png", "photo.png", scope: scope)

      send_again = fn opts ->
        Blobs.create_or_retry_cost_invoice_blob(
          path,
          "image/png",
          "photo-again.png",
          [scope: scope] ++ opts
        )
      end

      assert {:ok, :blob_reprocessing_started} = send_again.([])

      # A newer graphics library would encode the same photo into other bytes.
      reencoded = Ash.Seed.update!(blob, %{blob_checksum: "encoded by an older library"})
      assert {:ok, :blob_reprocessing_started} = send_again.([])
      assert {:ok, :blob_reprocessing_started} = send_again.(replaces: id)

      # A file stored before the checksum of the sent file was kept.
      Ash.Seed.update!(reencoded, %{blob_checksum: blob.blob_checksum, source_checksum: nil})
      assert {:ok, :blob_reprocessing_started} = send_again.([])

      assert [%{id: ^id}] = Blobs.list_unread_cost_files!(scope: scope)
    end

    test "reads a photo stored smaller as a picture, which is not the same file", %{scope: scope} do
      stub_openai_document_extraction({:ok, %{"document_type" => "invalid"}})

      {:ok, path} = Briefly.create(extname: ".png")
      1200 |> Image.new!(600, color: :white) |> Image.write!(path)

      assert {:ok, %Blob{id: picture_id}} =
               Blobs.create_or_reuse_blob(path, "image/png", "picture.png", scope: scope)

      assert {:ok, %Blob{id: id}} =
               Blobs.create_or_retry_cost_invoice_blob(path, "image/png", "photo.png", scope: scope)

      assert id != picture_id
    end

    test "reads a photo that is already stored untouched as an attachment", %{scope: scope} do
      stub_openai_document_extraction({:ok, %{"document_type" => "invalid"}})
      path = "priv/static/images/favicon.png"

      # Leave requests store their document this way.
      assert {:ok, %Blob{id: attachment_id}} =
               Blobs.create_or_reuse_blob(path, "binary/octet-stream", "photo.png", scope: scope)

      assert {:ok, %Blob{id: id}} =
               Blobs.create_or_retry_cost_invoice_blob(path, "image/png", "photo.png", scope: scope)

      assert id != attachment_id
    end

    test "marks a PDF matching an imported KSeF invoice as a duplicate", %{
      user: user,
      scope: scope
    } do
      ksef_number = "1234567890-20260819-ABCDEF123456-01"

      stub_openai_document_extraction({:ok, extracted_cost_invoice(ksef_number)})

      existing_invoice =
        Ash.Seed.seed!(CostInvoice, %{
          seller: "KSeF Supplier Sp. z o.o.",
          seller_display_name: "KSeF Supplier",
          seller_address: "ul. Testowa 1, 00-001 Warszawa",
          sale_date: ~D[2026-08-01],
          issue_date: ~D[2026-08-01],
          due_date: ~D[2026-08-15],
          amount: Money.new!("PLN", Decimal.new("-50.00")),
          description: "Imported KSeF invoice",
          invoice_identifier: "KSEF/2026/001",
          skip_invoicing: false,
          organization_id: user.member.organization_id,
          ksef_number: ksef_number,
          ksef_permanent_storage_date: ~N[2026-08-01 08:00:00],
          ksef_downloaded_at: DateTime.utc_now()
        })

      {:ok, path} = Briefly.create()
      File.write!(path, "matching KSeF invoice")

      assert {:ok, %Blob{} = blob} =
               Blobs.create_or_retry_cost_invoice_blob(path, "application/pdf", "invoice.pdf", scope: scope)

      failed_blob = Blobs.get_blob!(blob.id, scope: scope)
      assert failed_blob.processing_state == :failed
      assert failed_blob.processing_metadata["error_code"] == "duplicate_ksef_invoice"
      assert failed_blob.processing_metadata["cost_invoice_id"] == existing_invoice.id

      assert failed_blob.processing_metadata["error_message"] ==
               "This KSeF invoice is already in the system."
    end
  end

  describe "cost invoice files that could not be read" do
    setup %{user: admin} do
      organization_id = admin.member.organization_id
      accountant = user_in_org_fixture(organization_id, %{role: :accountant})
      %{organization_id: organization_id, accountant: Scope.new!(accountant, organization_id)}
    end

    test "are listed for the roles that read cost invoices, without those whose invoice is in Firmowid",
         %{user: admin, organization_id: organization_id, accountant: accountant} do
      unread = seed_failed(organization_id)

      seed_failed(organization_id, %{
        processing_metadata: %{"error_code" => "duplicate_ksef_invoice"}
      })

      seed_failed(organization_id, %{processing_target: :employment_contract})
      seed_failed(organization_id, %{processing_state: :pending})
      seed_failed(admin_fixture().member.organization_id)
      # Its invoice was saved before a later step failed.
      seed_invoice(seed_failed(organization_id))

      ids = fn scope -> [scope: scope] |> Blobs.list_unread_cost_files!() |> Enum.map(& &1.id) end

      assert ids.(accountant) == [unread.id]
      assert ids.(Scope.new!(admin, organization_id)) == [unread.id]

      assert organization_id
             |> user_in_org_fixture(%{role: :invoicing})
             |> Scope.new!(organization_id)
             |> ids.() ==
               [unread.id]

      assert organization_id
             |> user_in_org_fixture(%{role: :employee})
             |> Scope.new!(organization_id)
             |> ids.() ==
               []
    end

    test "only the roles that add cost invoices read again or delete one, and never one with an invoice",
         %{
           user: admin,
           organization_id: organization_id,
           accountant: accountant
         } do
      stub_openai_document_extraction({:ok, %{"document_type" => "invalid"}})

      invoicing =
        organization_id |> user_in_org_fixture(%{role: :invoicing}) |> Scope.new!(organization_id)

      unread = seed_failed(organization_id)

      assert {:error, %Forbidden{}} =
               Blobs.read_cost_file_again(unread, scope: invoicing)

      assert {:error, %Forbidden{}} =
               Blobs.discard_unread_cost_file(unread, scope: invoicing)

      assert {:ok, %Blob{}} = Blobs.read_cost_file_again(unread, scope: accountant)

      invoice = organization_id |> seed_failed() |> seed_invoice()
      held = Blobs.get_blob!(invoice.blob_id, scope: accountant)
      admin_scope = Scope.new!(admin, organization_id)

      assert {:error, _stale} = Blobs.read_cost_file_again(held, scope: admin_scope)
      assert {:error, _stale} = Blobs.discard_unread_cost_file(held, scope: admin_scope)
      assert Blobs.get_blob!(held.id, scope: accountant).processing_state == :failed
    end

    test "a better file takes the place of the old one and its transaction; the same file stays",
         %{
           organization_id: organization_id,
           accountant: accountant
         } do
      stub_openai_document_extraction({:ok, %{"document_type" => "invalid"}})
      transaction_id = Ash.UUIDv7.generate()

      send = fn content, opts ->
        {:ok, path} = Briefly.create()
        File.write!(path, content)

        Blobs.create_or_retry_cost_invoice_blob(
          path,
          "text/plain",
          "#{content}.txt",
          [scope: accountant] ++ opts
        )
      end

      {:ok, %{id: old_id}} =
        send.("blurred", processing_metadata: %{"transaction_id" => transaction_id})

      assert {:ok, :blob_reprocessing_started} = send.("blurred", [])
      assert {:ok, :blob_reprocessing_started} = send.("blurred", replaces: old_id)
      assert [%{id: ^old_id}] = Blobs.list_unread_cost_files!(scope: accountant)

      # The assistant and AI clients always send the metadata too.
      assert {:ok, %Blob{id: new_id}} = send.("sharp", replaces: old_id, processing_metadata: %{})
      assert [%{id: ^new_id} = failed] = Blobs.list_unread_cost_files!(scope: accountant)
      assert failed.processing_metadata["transaction_id"] == transaction_id

      # A file of another company is neither replaced nor told about.
      foreign = seed_failed(admin_fixture().member.organization_id)
      assert {:ok, %Blob{}} = send.("other", replaces: foreign.id)
      assert Repo.get(Blob, foreign.id, skip_organization_id: true)
      assert organization_id != foreign.organization_id
    end
  end

  test "the cleanup deletes a cost invoice file 14 days after it failed, never one with an invoice",
       %{user: admin} do
    organization_id = admin.member.organization_id
    days_ago = &DateTime.shift(DateTime.utc_now(:second), day: -&1)
    old = %{inserted_at: days_ago.(20), updated_at: days_ago.(15)}

    recent = seed_failed(organization_id, %{old | updated_at: days_ago.(13)})
    expired = seed_failed(organization_id, old)
    held = seed_failed(organization_id, old)
    invoice = seed_invoice(held)

    AshOban.schedule_and_run_triggers({Blob, :cleanup_failed_document_blobs}, drain_queues?: true)

    assert Repo.get(Blob, recent.id, skip_organization_id: true)
    refute Repo.get(Blob, expired.id, skip_organization_id: true)
    assert Repo.get(Blob, held.id, skip_organization_id: true)
    assert Repo.get(CostInvoice, invoice.id, skip_organization_id: true)
  end

  defp seed_failed(organization_id, attrs \\ %{}) do
    unique = System.unique_integer([:positive])

    Ash.Seed.seed!(
      Blob,
      Map.merge(
        %{
          organization_id: organization_id,
          blob_path: "#{organization_id}/failed-#{unique}.pdf",
          blob_checksum: "failed-#{unique}",
          original_filename: "paragon.pdf",
          processing_target: :cost_invoice,
          processing_state: :failed,
          processing_metadata: %{"error_code" => "invalid_document"}
        },
        attrs
      )
    )
  end

  defp seed_invoice(blob) do
    Ash.Seed.seed!(CostInvoice, %{
      seller: "Acme Sp. z o.o.",
      issue_date: ~D[2026-08-01],
      due_date: ~D[2026-08-15],
      amount: Money.new!("PLN", "-50.00"),
      invoice_identifier: "FV/1",
      organization_id: blob.organization_id,
      blob_id: blob.id
    })
  end

  defp extracted_cost_invoice(ksef_number) do
    %{
      "document_type" => "cost_invoice",
      "seller" => "KSeF Supplier Sp. z o.o.",
      "seller_address" => "ul. Testowa 1, 00-001 Warszawa",
      "sale_date" => "2026-08-01",
      "issue_date" => "2026-08-01",
      "due_date" => "2026-08-15",
      "total_amount" => 50.0,
      "currency" => "PLN",
      "invoice_identifier" => "KSEF/2026/001",
      "items_list" => [%{"name" => "Usługa", "quantity" => 1, "price" => 50.0}],
      "ksef_number" => ksef_number
    }
  end
end
