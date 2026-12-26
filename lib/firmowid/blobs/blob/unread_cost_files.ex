defmodule Firmowid.Blobs.Blob.UnreadCostFiles do
  @moduledoc """
  Cost invoice files that could not be read. Such a file waits 14 days in the inbox and in the
  assistant's list, until it is read again, replaced by a better one or deleted.

  A file whose invoice is in Firmowid is not one of them: the KSeF invoice it duplicates, or the
  invoice it became before a later step failed.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [AshOban, AshStateMachine]

  actions do
    read :list_unread_cost_files do
      description "Cost invoice files that could not be read, the last failure first."
      filter expr(unread_cost_file?)
      prepare build(sort: [updated_at: :desc, id: :desc])
    end

    update :read_again do
      description "Read a cost invoice file that could not be read once more."
      require_atomic? false
      accept []

      change filter(expr(unread_cost_file?))
      change transition_state(:pending)
      change run_oban_trigger(:process_document_blobs)
    end

    destroy :discard_unread_cost_file do
      description "Delete a cost invoice file that could not be read, once a better one replaces it."
      require_atomic? false

      change filter(expr(unread_cost_file?))
      change Firmowid.Blobs.Changes.DeleteFromS3
    end
  end

  calculations do
    calculate :unread_cost_file?,
              :boolean,
              expr(
                processing_target == :cost_invoice and processing_state == :failed and
                  fragment(
                    "coalesce(?->>'error_code', '') <> 'duplicate_ksef_invoice'",
                    processing_metadata
                  ) and
                  not exists(cost_invoices, true)
              ) do
      description "Whether this is a cost invoice file that could not be read and has no invoice in Firmowid."
    end

    calculate :unread_reason, :string, Firmowid.Blobs.Calculations.UnreadReason do
      public? true
      description "Why the file could not be read, in English; nil for a file that did not fail."
    end
  end
end
